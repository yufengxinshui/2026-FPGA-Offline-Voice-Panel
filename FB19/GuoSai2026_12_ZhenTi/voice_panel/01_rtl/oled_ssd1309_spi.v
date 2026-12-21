`timescale 1ns / 1ps
// SSD1309 128x64 4 线 SPI 驱动（只写，无 MISO）
// 手册依据：SSD1309 Rev1.1 §8.1.3/§9.3~9.5/§13-4
//   - SDIN 在 SCLK 上升沿移入，MSB first；D/C# 低=命令、高=数据；CS# 低有效
//   - tcycle >= 100ns（SCLK <= 10MHz）；本实现 CLK_DIV=8 -> 6.25MHz
//   - SSD1309 无 0x8D 电荷泵命令；VCC 由 OLED 模块升压电路提供
// 流程：上电复位 -> 24 条初始化命令 -> 空闲；收到 frame_req 后设置水平寻址窗口，
//       连续写入 1024 字节（8 页 x 128 列），完成后 frame_done 单周期脉冲
module oled_ssd1309_spi #(
    parameter integer CLK_HZ   = 50_000_000,
    parameter integer CLK_DIV  = 8,     // SCLK = CLK_HZ / CLK_DIV
    parameter integer RESET_MS = 1
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire        frame_req,
    output reg         frame_busy,
    output reg         frame_done,
    output reg  [9:0]  fb_addr,
    input  wire [7:0]  fb_data,

    output reg         oled_cs_n,
    output reg         oled_sclk,
    output reg         oled_sdin,
    output reg         oled_dc,
    output reg         oled_res_n,
    output reg         init_done
);

    localparam integer PH_HALF = CLK_DIV;
    localparam integer PH_MAX  = 2 * CLK_DIV - 1;

    localparam [4:0] INIT_LEN = 5'd24;

    localparam ST_PWR_LOW  = 4'd0;
    localparam ST_PWR_WAIT = 4'd1;
    localparam ST_INIT     = 4'd2;
    localparam ST_INIT_WAIT= 4'd3;
    localparam ST_READY    = 4'd4;
    localparam ST_FCMD     = 4'd5;
    localparam ST_FCMD_WAIT= 4'd6;
    localparam ST_FETCH    = 4'd7;
    localparam ST_FETCH_WAIT=4'd8;
    localparam ST_FSEND    = 4'd9;
    localparam ST_FSEND_WAIT=4'd10;

    reg [3:0]  state;
    reg [15:0] pwr_ms;
    reg [4:0]  init_idx;
    reg [2:0]  fcmd_idx;
    reg [9:0]  fb_cnt;
    reg        frame_pending;   // 初始化/上传期间到达的帧请求，合并为一次待处理

    reg        spi_start;
    reg  [7:0] spi_data;
    reg        spi_dc_in;
    reg        spi_active;
    reg  [3:0] spi_bit;
    reg  [3:0] spi_ph;
    reg  [7:0] spi_shift;
    reg  [3:0] hold_cnt;
    reg        spi_done;

    wire tick_1ms;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    // 24 条初始化命令（全部 D/C#=0）
    function [7:0] init_byte;
        input [4:0] n;
        begin
            case (n)
                5'd0:  init_byte = 8'hAE;   // 显示关
                5'd1:  init_byte = 8'hD5;   // 时钟分频/振荡频率
                5'd2:  init_byte = 8'h80;
                5'd3:  init_byte = 8'hA8;   // 复用率 64
                5'd4:  init_byte = 8'h3F;
                5'd5:  init_byte = 8'hD3;   // 显示偏移 0
                5'd6:  init_byte = 8'h00;
                5'd7:  init_byte = 8'h40;   // 起始行 0
                5'd8:  init_byte = 8'hA1;   // 段重映射
                5'd9:  init_byte = 8'hC8;   // COM 反向扫描
                5'd10: init_byte = 8'hDA;   // COM 引脚配置
                5'd11: init_byte = 8'h12;
                5'd12: init_byte = 8'h81;   // 对比度
                5'd13: init_byte = 8'hCF;
                5'd14: init_byte = 8'hD9;   // 预充电
                5'd15: init_byte = 8'hF1;
                5'd16: init_byte = 8'hDB;   // VCOMH（RESET 默认 0x34）
                5'd17: init_byte = 8'h34;
                5'd18: init_byte = 8'h20;   // 水平寻址模式
                5'd19: init_byte = 8'h00;
                5'd20: init_byte = 8'h2E;   // 关闭滚动
                5'd21: init_byte = 8'hA4;   // 按 GDDRAM 显示
                5'd22: init_byte = 8'hA6;   // 正常显示
                default: init_byte = 8'hAF; // 显示开
            endcase
        end
    endfunction

    // 帧写前设置寻址窗口：列 0~127，页 0~7
    function [7:0] frame_cmd;
        input [2:0] n;
        begin
            case (n)
                3'd0: frame_cmd = 8'h21;
                3'd1: frame_cmd = 8'h00;
                3'd2: frame_cmd = 8'h7F;
                3'd3: frame_cmd = 8'h22;
                3'd4: frame_cmd = 8'h00;
                default: frame_cmd = 8'h07;
            endcase
        end
    endfunction

    // ---------------- SPI 位引擎 ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            oled_cs_n  <= 1'b1;
            oled_sclk  <= 1'b0;
            oled_sdin  <= 1'b0;
            oled_dc    <= 1'b0;
            spi_active <= 1'b0;
            spi_bit    <= 4'd7;
            spi_ph     <= 4'd0;
            spi_shift  <= 8'd0;
            hold_cnt   <= 4'd0;
            spi_done   <= 1'b0;
        end else begin
            spi_done <= 1'b0;

            if (!spi_active) begin
                oled_sclk <= 1'b0;
                if (hold_cnt != 4'd0) begin
                    hold_cnt <= hold_cnt - 4'd1;
                    if (hold_cnt == 4'd1) begin
                        spi_done <= 1'b1;
                    end
                end else if (spi_start) begin
                    spi_active <= 1'b1;
                    oled_cs_n  <= 1'b0;
                    oled_dc    <= spi_dc_in;
                    oled_sdin  <= spi_data[7];
                    spi_shift  <= spi_data;
                    spi_bit    <= 4'd7;
                    spi_ph     <= 4'd0;
                end
            end else begin
                if (spi_ph < PH_HALF) begin
                    oled_sclk <= 1'b0;
                    spi_ph    <= spi_ph + 4'd1;
                end else begin
                    oled_sclk <= 1'b1;
                    if (spi_ph >= PH_MAX) begin
                        oled_sclk <= 1'b0;
                        if (spi_bit == 4'd0) begin
                            spi_active <= 1'b0;
                            oled_cs_n  <= 1'b1;
                            hold_cnt   <= 4'd4;   // tCSH >= 50ns
                        end else begin
                            spi_bit  <= spi_bit - 4'd1;
                            oled_sdin <= spi_shift[spi_bit - 4'd1];
                            spi_ph   <= 4'd0;
                        end
                    end else begin
                        spi_ph <= spi_ph + 4'd1;
                    end
                end
            end
        end
    end

    // ---------------- 主流程 ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= ST_PWR_LOW;
            pwr_ms      <= 16'd0;
            init_idx    <= 5'd0;
            fcmd_idx    <= 3'd0;
            fb_cnt      <= 10'd0;
            fb_addr     <= 10'd0;
            frame_busy  <= 1'b0;
            frame_done  <= 1'b0;
            frame_pending <= 1'b0;
            init_done   <= 1'b0;
            spi_start   <= 1'b0;
            spi_data    <= 8'd0;
            spi_dc_in   <= 1'b0;
            oled_res_n  <= 1'b0;
        end else begin
            frame_done <= 1'b0;

            // 帧请求锁存：忙/未初始化时先记下，空闲后只补一帧
            if (frame_req && ((state != ST_READY) || frame_busy)) begin
                frame_pending <= 1'b1;
            end

            case (state)
                ST_PWR_LOW: begin
                    oled_res_n <= 1'b0;
                    if (tick_1ms) begin
                        if (pwr_ms >= (RESET_MS - 1)) begin
                            pwr_ms     <= 16'd0;
                            oled_res_n <= 1'b1;
                            state      <= ST_PWR_WAIT;
                        end else begin
                            pwr_ms <= pwr_ms + 16'd1;
                        end
                    end
                end

                ST_PWR_WAIT: begin
                    if (tick_1ms) begin
                        if (pwr_ms >= (RESET_MS - 1)) begin
                            pwr_ms   <= 16'd0;
                            init_idx <= 5'd0;
                            state    <= ST_INIT;
                        end else begin
                            pwr_ms <= pwr_ms + 16'd1;
                        end
                    end
                end

                ST_INIT: begin
                    spi_data  <= init_byte(init_idx);
                    spi_dc_in <= 1'b0;
                    spi_start <= 1'b1;
                    state     <= ST_INIT_WAIT;
                end

                ST_INIT_WAIT: begin
                    spi_start <= 1'b0;
                    if (spi_done) begin
                        if (init_idx >= (INIT_LEN - 5'd1)) begin
                            init_done <= 1'b1;
                            state     <= ST_READY;
                        end else begin
                            init_idx <= init_idx + 5'd1;
                            state    <= ST_INIT;
                        end
                    end
                end

                ST_READY: begin
                    if ((frame_req || frame_pending) && !frame_busy) begin
                        frame_busy    <= 1'b1;
                        frame_pending <= 1'b0;
                        fcmd_idx      <= 3'd0;
                        state         <= ST_FCMD;
                    end
                end

                ST_FCMD: begin
                    spi_data  <= frame_cmd(fcmd_idx);
                    spi_dc_in <= 1'b0;
                    spi_start <= 1'b1;
                    state     <= ST_FCMD_WAIT;
                end

                ST_FCMD_WAIT: begin
                    spi_start <= 1'b0;
                    if (spi_done) begin
                        if (fcmd_idx >= 3'd5) begin
                            fb_cnt  <= 10'd0;
                            fb_addr <= 10'd0;
                            state   <= ST_FETCH;
                        end else begin
                            fcmd_idx <= fcmd_idx + 3'd1;
                            state    <= ST_FCMD;
                        end
                    end
                end

                ST_FETCH: begin
                    fb_addr <= fb_cnt;
                    state   <= ST_FETCH_WAIT;
                end

                ST_FETCH_WAIT: begin
                    state <= ST_FSEND;
                end

                ST_FSEND: begin
                    spi_data  <= fb_data;
                    spi_dc_in <= 1'b1;
                    spi_start <= 1'b1;
                    state     <= ST_FSEND_WAIT;
                end

                ST_FSEND_WAIT: begin
                    spi_start <= 1'b0;
                    if (spi_done) begin
                        if (fb_cnt >= 10'd1023) begin
                            frame_busy <= 1'b0;
                            frame_done <= 1'b1;
                            state      <= ST_READY;
                        end else begin
                            fb_cnt <= fb_cnt + 10'd1;
                            state  <= ST_FETCH;
                        end
                    end
                end

                default: state <= ST_READY;
            endcase
        end
    end

endmodule
