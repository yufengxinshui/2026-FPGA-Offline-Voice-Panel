`timescale 1ns / 1ps
// PCF8563 RTC 读写（I2C 0x51，寄存器 0x02~0x08，1 字节寄存器指针）
// 依据：PCF8563 手册（秒/分/时/日/星期/月/年 BCD；秒寄存器 bit7=VL）
// 无 INT 引脚：启动 10ms 后先读一次，之后每 1s 轮询一次（interface.md §5）
// 合法性检查：BCD 半字节 <=9，秒/分 <60，时 <24，日 1~31，月 1~12，VL=0
// M9-RTC：每个合法新样本锁存后产生 1 个 clk 的 sample_valid；非法 BCD/VL/NACK 不产生
// M9 校时扩展：set_req 后写控制寄存器 0x00=0x00（清 STOP/TEST），再写 0x02~0x04
//               （秒/分/时，秒 bit7=0 清 VL），随后 10ms 回读刷新；失败置 set_error
module pcf8563_rtc #(
    parameter integer CLK_HZ   = 50_000_000,
    parameter [6:0]   DEV_ADDR = 7'h51
)(
    input  wire        clk,
    input  wire        rst_n,

    output reg  [7:0]  hour_bcd,
    output reg  [7:0]  min_bcd,
    output reg  [7:0]  sec_bcd,
    output reg  [7:0]  day_bcd,
    output reg  [7:0]  month_bcd,
    output reg  [7:0]  year_bcd,
    output reg         valid,
    output reg         sample_valid,
    output reg         read_error,

    // 校时写入（M9 扩展，输入为二进制时分秒）
    input  wire        set_req,
    input  wire [7:0]  set_hour,
    input  wire [7:0]  set_min,
    input  wire [7:0]  set_sec,
    output reg         set_done,
    output reg         set_error,
    output reg         set_busy,

    // I2C 主机客户端接口
    output reg         i2c_req,
    output reg  [6:0]  i2c_dev,
    output reg         i2c_rd,
    output reg  [15:0] i2c_addr,
    output reg  [1:0]  i2c_addr_bytes,
    output reg  [5:0]  i2c_len,
    output reg         i2c_wr_en,
    output reg  [4:0]  i2c_wr_addr,
    output reg  [7:0]  i2c_wr_data,
    output reg  [4:0]  i2c_rd_addr,
    input  wire [7:0]  i2c_rd_data,
    input  wire        i2c_done,
    input  wire        i2c_ack_error
);

    localparam S_PWR          = 5'd0;
    localparam S_IDLE         = 5'd1;
    localparam S_REQ          = 5'd2;
    localparam S_WAIT         = 5'd3;
    localparam S_COPY         = 5'd4;
    localparam S_CHECK        = 5'd5;
    localparam S_SET_CTRL     = 5'd6;
    localparam S_SET_CTRL_REQ = 5'd7;
    localparam S_SET_CTRL_WAIT= 5'd8;
    localparam S_SET_GAP      = 5'd9;
    localparam S_SET_LOAD     = 5'd10;
    localparam S_SET_REQ      = 5'd11;
    localparam S_SET_WAIT     = 5'd12;
    localparam S_SET_POST     = 5'd13;
    localparam S_CLR_VL       = 5'd14;
    localparam S_CLR_VL_REQ   = 5'd15;
    localparam S_CLR_VL_WAIT  = 5'd16;

    wire tick_1s;

    reg [4:0]  state;
    reg [31:0] startup_cnt;
    reg [31:0] wait_cnt;
    reg [2:0]  set_idx;
    reg [4:0]  copy_idx;
    reg [7:0]  regs [0:6];
    reg [2:0]  vl_clear_tries;   // VL 自愈重试计数（防 I2C 异常时死循环）

    reg        set_pending;
    reg [7:0]  set_h_lat, set_m_lat, set_s_lat;

    integer n;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (),
        .tick_1s  (tick_1s)
    );

    function bcd_le;
        input [7:0] v;
        input [7:0] max;
        begin
            bcd_le = (v[7:4] <= 4'd9) && (v[3:0] <= 4'd9) && (v <= max);
        end
    endfunction

    // 二进制 0~59 转 BCD（只用比较/移位，避免除法器）
    function [7:0] bin2bcd;
        input [7:0] b;
        reg [3:0] t;
        reg [7:0] r;
        begin
            if      (b >= 8'd50) begin t = 4'd5; r = b - 8'd50; end
            else if (b >= 8'd40) begin t = 4'd4; r = b - 8'd40; end
            else if (b >= 8'd30) begin t = 4'd3; r = b - 8'd30; end
            else if (b >= 8'd20) begin t = 4'd2; r = b - 8'd20; end
            else if (b >= 8'd10) begin t = 4'd1; r = b - 8'd10; end
            else                 begin t = 4'd0; r = b;         end
            bin2bcd = {t, r[3:0]};
        end
    endfunction

    wire sec_ok   = bcd_le(regs[0] & 8'h7F, 8'h59) && ((regs[0] & 8'h80) == 8'h00);
    wire min_ok   = bcd_le(regs[1] & 8'h7F, 8'h59);
    wire hour_ok  = bcd_le(regs[2] & 8'h3F, 8'h23);
    wire day_ok   = (bcd_le(regs[3] & 8'h3F, 8'h31)) && ((regs[3] & 8'h3F) != 8'h00);
    wire mon_ok   = (bcd_le(regs[5] & 8'h1F, 8'h12)) && ((regs[5] & 8'h1F) != 8'h00);

    // VL（秒 bit7）=1：芯片曾掉电，时间不可信。仅此一项失败时自动清 VL 自愈，
    // 避免 valid 永久为 0 导致调度器冻结（时间仍在走，但定时永不触发）。
    wire vl_only_fail = (regs[0] & 8'h80) != 8'h00
                     && bcd_le(regs[0] & 8'h7F, 8'h59)
                     && min_ok && hour_ok && day_ok && mon_ok;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_PWR;
            startup_cnt    <= 32'd0;
            wait_cnt       <= 32'd0;
            set_idx        <= 3'd0;
            copy_idx       <= 5'd0;
            i2c_req        <= 1'b0;
            i2c_dev        <= DEV_ADDR;
            i2c_rd         <= 1'b1;
            i2c_addr       <= 16'h0002;
            i2c_addr_bytes <= 2'd1;
            i2c_len        <= 6'd7;
            i2c_wr_en      <= 1'b0;
            i2c_wr_addr    <= 5'd0;
            i2c_wr_data    <= 8'd0;
            i2c_rd_addr    <= 5'd0;
            hour_bcd    <= 8'h00;
            min_bcd     <= 8'h00;
            sec_bcd     <= 8'h00;
            day_bcd     <= 8'h01;
            month_bcd   <= 8'h01;
            year_bcd    <= 8'h25;
            valid        <= 1'b0;
            sample_valid <= 1'b0;
            read_error   <= 1'b0;
            set_done     <= 1'b0;
            set_error    <= 1'b0;
            set_busy     <= 1'b0;
            set_pending  <= 1'b0;
            vl_clear_tries <= 3'd0;
            set_h_lat    <= 8'd0;
            set_m_lat    <= 8'd0;
            set_s_lat    <= 8'd0;
            for (n = 0; n < 7; n = n + 1) begin
                regs[n] <= 8'h00;
            end
        end else begin
            i2c_req      <= 1'b0;
            i2c_wr_en    <= 1'b0;
            sample_valid <= 1'b0;
            set_done     <= 1'b0;
            set_error    <= 1'b0;

            // 校时请求锁存：忙时也锁存，当前序列结束后执行
            if (set_req && !set_pending) begin
                set_pending <= 1'b1;
                set_h_lat   <= set_hour;
                set_m_lat   <= set_min;
                set_s_lat   <= set_sec;
            end

            case (state)
                S_PWR: begin
                    if (startup_cnt >= (CLK_HZ / 100)) begin   // 10ms
                        startup_cnt <= 32'd0;
                        state       <= S_REQ;
                    end else begin
                        startup_cnt <= startup_cnt + 32'd1;
                    end
                end

                S_IDLE: begin
                    if (set_pending) begin
                        set_pending <= 1'b0;
                        set_busy    <= 1'b1;
                        state       <= S_SET_CTRL;
                    end else if (tick_1s) begin
                        state <= S_REQ;
                    end
                end

                S_REQ: begin
                    i2c_dev        <= DEV_ADDR;
                    i2c_rd         <= 1'b1;
                    i2c_addr       <= 16'h0002;
                    i2c_addr_bytes <= 2'd1;
                    i2c_len        <= 6'd7;
                    i2c_rd_addr    <= 5'd0;
                    i2c_req        <= 1'b1;
                    state          <= S_WAIT;
                end

                S_WAIT: begin
                    if (i2c_done) begin
                        if (i2c_ack_error) begin
                            valid      <= 1'b0;
                            read_error <= 1'b1;
                            state      <= S_IDLE;
                        end else begin
                            copy_idx <= 5'd0;
                            state    <= S_COPY;
                        end
                    end
                end

                S_COPY: begin
                    i2c_rd_addr    <= (copy_idx >= 5'd6) ? 5'd0 : (copy_idx + 5'd1);
                    regs[copy_idx] <= i2c_rd_data;
                    if (copy_idx >= 5'd6) begin
                        state <= S_CHECK;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_CHECK: begin
                    sec_bcd   <= regs[0] & 8'h7F;
                    min_bcd   <= regs[1] & 8'h7F;
                    hour_bcd  <= regs[2] & 8'h3F;
                    day_bcd   <= regs[3] & 8'h3F;
                    month_bcd <= regs[5] & 8'h1F;
                    year_bcd  <= regs[6];

                    if (sec_ok && min_ok && hour_ok && day_ok && mon_ok) begin
                        valid        <= 1'b1;
                        sample_valid <= 1'b1;
                        read_error   <= 1'b0;
                        vl_clear_tries <= 3'd0;
                        state <= S_IDLE;
                    end else if (vl_only_fail && vl_clear_tries < 3'd3) begin
                        // 仅 VL 位被置位：清 VL 后回读，本次不置 valid、不产生 sample_valid
                        // （时间值本身不可信，不让调度器据此建基线或触发）
                        valid          <= 1'b0;
                        sample_valid   <= 1'b0;
                        read_error     <= 1'b1;
                        vl_clear_tries <= vl_clear_tries + 3'd1;
                        state          <= S_CLR_VL;
                    end else begin
                        valid        <= 1'b0;
                        sample_valid <= 1'b0;
                        read_error   <= 1'b1;
                        state <= S_IDLE;
                    end
                end

                // ---------------- VL 自愈：回写秒寄存器，bit7 写 0 即清 VL ----------------
                // 时间在走说明 STOP 未置位，无需重写控制寄存器 0x00
                S_CLR_VL: begin
                    i2c_wr_en   <= 1'b1;
                    i2c_wr_addr <= 5'd0;
                    i2c_wr_data <= {1'b0, regs[0] & 8'h7F};   // 保留秒值，清 VL
                    state       <= S_CLR_VL_REQ;
                end

                S_CLR_VL_REQ: begin
                    i2c_dev        <= DEV_ADDR;
                    i2c_rd         <= 1'b0;
                    i2c_addr       <= 16'h0002;
                    i2c_addr_bytes <= 2'd1;
                    i2c_len        <= 6'd1;
                    i2c_req        <= 1'b1;
                    state          <= S_CLR_VL_WAIT;
                end

                S_CLR_VL_WAIT: begin
                    if (i2c_done) begin
                        wait_cnt <= 32'd0;
                        state    <= S_SET_POST;   // 复用 10ms 后回读刷新
                    end
                end

                // ---------------- 校时写入 ----------------
                S_SET_CTRL: begin
                    i2c_wr_en   <= 1'b1;
                    i2c_wr_addr <= 5'd0;
                    i2c_wr_data <= 8'h00;      // 清 STOP/TEST，保证走时
                    state       <= S_SET_CTRL_REQ;
                end

                S_SET_CTRL_REQ: begin
                    i2c_dev        <= DEV_ADDR;
                    i2c_rd         <= 1'b0;
                    i2c_addr       <= 16'h0000;
                    i2c_addr_bytes <= 2'd1;
                    i2c_len        <= 6'd1;
                    i2c_req        <= 1'b1;
                    state          <= S_SET_CTRL_WAIT;
                end

                S_SET_CTRL_WAIT: begin
                    if (i2c_done) begin
                        if (i2c_ack_error) begin
                            set_error <= 1'b1;
                            set_done  <= 1'b1;
                            set_busy  <= 1'b0;
                            state     <= S_IDLE;
                        end else begin
                            wait_cnt <= 32'd0;
                            state    <= S_SET_GAP;
                        end
                    end
                end

                S_SET_GAP: begin
                    if (wait_cnt >= (CLK_HZ / 1000)) begin   // 1ms
                        wait_cnt <= 32'd0;
                        set_idx  <= 3'd0;
                        state    <= S_SET_LOAD;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                S_SET_LOAD: begin
                    // 连续写 0x02~0x08（秒/分/时/日/星期/月/年）
                    // 日期寄存器此前从未被写入：电池耗尽后芯片复位为 00/00，
                    // day_ok/mon_ok 永久为假会导致 valid=0、调度器冻结（与 VL 故障同症状）。
                    // 这里写入合法默认日期 2026-01-01（星期寄存器写 0，不参与调度）。
                    i2c_wr_en   <= 1'b1;
                    i2c_wr_addr <= {2'd0, set_idx};
                    case (set_idx)
                        3'd0:    i2c_wr_data <= {1'b0, bin2bcd(set_s_lat)};  // 0x02 秒，bit7=0 清 VL
                        3'd1:    i2c_wr_data <= bin2bcd(set_m_lat);          // 0x03 分
                        3'd2:    i2c_wr_data <= bin2bcd(set_h_lat);          // 0x04 时
                        3'd3:    i2c_wr_data <= 8'h01;                       // 0x05 日 = 01
                        3'd4:    i2c_wr_data <= 8'h00;                       // 0x06 星期 = 0
                        3'd5:    i2c_wr_data <= 8'h01;                       // 0x07 月 = 01
                        default: i2c_wr_data <= 8'h26;                       // 0x08 年 = 26 (2026)
                    endcase
                    if (set_idx >= 3'd6) begin
                        state <= S_SET_REQ;
                    end else begin
                        set_idx <= set_idx + 3'd1;
                    end
                end

                S_SET_REQ: begin
                    i2c_dev        <= DEV_ADDR;
                    i2c_rd         <= 1'b0;
                    i2c_addr       <= 16'h0002;
                    i2c_addr_bytes <= 2'd1;
                    i2c_len        <= 6'd7;      // 0x02~0x08 共 7 字节
                    i2c_req        <= 1'b1;
                    state          <= S_SET_WAIT;
                end

                S_SET_WAIT: begin
                    if (i2c_done) begin
                        if (i2c_ack_error) begin
                            set_error <= 1'b1;
                        end else begin
                            set_done  <= 1'b1;
                        end
                        set_busy <= 1'b0;
                        wait_cnt <= 32'd0;
                        state    <= S_SET_POST;
                    end
                end

                S_SET_POST: begin
                    if (wait_cnt >= (CLK_HZ / 100)) begin    // 10ms 后回读
                        wait_cnt <= 32'd0;
                        state    <= S_REQ;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
