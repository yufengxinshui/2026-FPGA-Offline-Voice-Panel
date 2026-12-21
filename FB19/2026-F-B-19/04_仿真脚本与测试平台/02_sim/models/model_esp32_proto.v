`timescale 1ns / 1ps
// ============================================================================
// model_esp32_proto：ESP32 语音协议行为模型（WP4 异常注入用）
//   支持：READY、ACK、ADD 词表事务、POLL/READ 结果下发、RESULT_ACK 释放
//   注入：drop_notify（只靠 POLL 发现）、bad_reads（前 N 次 READ 返回篡改 cmd）
//   注意：仅用于仿真，不综合
// ============================================================================
module model_esp32_proto #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200,
    parameter [31:0]  BOOT_ID = 32'h1234ABCD
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        esp_en,      // DUT EN 输出
    input  wire        dut_tx,      // DUT UART TX
    output wire        dut_rx,      // 到 DUT UART RX
    output wire        busy,

    input  wire        inject,      // 单周期：产生一条结果
    input  wire [7:0]  inj_cmd,
    input  wire [7:0]  inj_status,
    input  wire        drop_notify,
    input  wire [3:0]  bad_reads,   // 本次结果前 N 次 READ 返回篡改值
    input  wire [3:0]  drop_acks    // 初始化阶段丢弃前 N 个 ACK（验证同 SEQ 重传）
);

    localparam [7:0]  T_READY         = 8'h01;
    localparam [7:0]  T_RESULT_NOTIFY = 8'h10;
    localparam [7:0]  T_POLL_RESULT   = 8'h08;
    localparam [7:0]  T_READ_RESULT   = 8'h11;
    localparam [7:0]  T_RESULT_DATA   = 8'h12;
    localparam [7:0]  T_RESULT_ACK    = 8'h13;
    localparam [7:0]  T_ACK           = 8'h7F;

    localparam integer READY_DLY = 25_000;   // 0.5 ms @50MHz

    // ---------------- UART ----------------
    wire       rx_valid;
    wire [7:0] rx_byte;

    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (
        .clk(clk), .rst_n(rst_n), .rx(dut_tx),
        .rx_valid(rx_valid), .rx_data(rx_byte)
    );

    reg  [7:0] tx_data;
    reg        tx_start;
    wire       tx_line;
    wire       tx_busy;

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (
        .clk(clk), .rst_n(rst_n),
        .tx_data(tx_data), .tx_start(tx_start),
        .tx(tx_line), .tx_busy(tx_busy)
    );
    assign dut_rx = tx_line;

    // ---------------- 帧解析 ----------------
    reg [7:0]  fbuf [0:79];
    reg [7:0]  fidx;
    reg [2:0]  fstate;
    reg [7:0]  flen_l, flen_h;
    reg [7:0]  ftot;
    reg        resp_pend;
    reg [7:0]  rp_type, rp_seq, rp_len;
    reg [7:0]  rp [0:11];

    // ---------------- 结果与发送 ----------------
    reg        res_valid;
    reg [31:0] res_boot;
    reg [15:0] res_ev;
    reg [7:0]  res_status, res_cmd;
    reg [15:0] res_crc;
    reg [3:0]  bad_left;
    reg [3:0]  drop_left;

    reg        notify_pend;
    reg        ready_pend;
    reg        ready_sent;
    reg        en_d;
    reg [15:0] ready_timer;
    reg [7:0]  notify_seq;

    reg [7:0]  txbuf [0:79];
    reg [7:0]  tx_len;
    reg [7:0]  tx_idx;
    reg [1:0]  tstate;
    reg [7:0]  pl [0:15];

    integer i, j;
    reg [15:0] c;
    reg [7:0]  b;

    assign busy = (tstate != 2'd0) || notify_pend || resp_pend || ready_pend;

    // CRC16-CCITT，覆盖 VER..PAYLOAD
    task calc_crc;
        input [7:0] n;
        begin
            c = 16'hFFFF;
            for (i = 2; i < 7 + n; i = i + 1) begin
                b = txbuf[i];
                c = c ^ {b, 8'h00};
                for (j = 0; j < 8; j = j + 1) begin
                    c = c[15] ? ((c << 1) ^ 16'h1021) : (c << 1);
                end
            end
        end
    endtask

    task fmt_frame;
        input [7:0] ft;
        input [7:0] fs;
        input [7:0] fn;
        begin
            txbuf[0] = 8'hAA;
            txbuf[1] = 8'h55;
            txbuf[2] = 8'h01;
            txbuf[3] = ft;
            txbuf[4] = fs;
            txbuf[5] = fn;
            txbuf[6] = 8'h00;
            for (i = 0; i < fn; i = i + 1) txbuf[7 + i] = pl[i];
            calc_crc(fn);
            txbuf[7 + fn] = c[7:0];
            txbuf[8 + fn] = c[15:8];
            tx_len = fn + 9;
        end
    endtask

    task build_result;   // 结果 12 字节 -> pl
        input [7:0] status;
        input [7:0] cmd;
        input [7:0] cmd_xor;   // 0=正常，非 0=篡改 cmd
        begin
            pl[0] = res_boot[7:0];
            pl[1] = res_boot[15:8];
            pl[2] = res_boot[23:16];
            pl[3] = res_boot[31:24];
            pl[4] = res_ev[7:0];
            pl[5] = res_ev[15:8];
            pl[6] = 8'd0;          // wgen
            pl[7] = status;
            pl[8] = cmd ^ cmd_xor;
            pl[9] = 8'd0;
            pl[10] = res_crc[7:0];
            pl[11] = res_crc[15:8];
        end
    endtask

    // ---------------- 单一状态机（解析 + 响应 + 发送） ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fidx <= 8'd0; fstate <= 3'd0; flen_l <= 8'd0; flen_h <= 8'd0;
            ftot <= 8'd0; resp_pend <= 1'b0; rp_type <= 8'd0; rp_seq <= 8'd0;
            rp_len <= 8'd0; res_valid <= 1'b0; res_boot <= 32'd0;
            res_ev <= 16'd0; res_status <= 8'd0; res_cmd <= 8'd0;
            res_crc <= 16'hF4DA; bad_left <= 4'd0; drop_left <= 4'd0;
            notify_pend <= 1'b0;
            ready_pend <= 1'b0; ready_sent <= 1'b0; en_d <= 1'b0;
            ready_timer <= 16'd0; notify_seq <= 8'd0; tx_len <= 8'd0;
            tx_idx <= 8'd0; tstate <= 2'd0; tx_start <= 1'b0; tx_data <= 8'd0;
            for (i = 0; i < 16; i = i + 1) begin pl[i] <= 8'd0; end
            for (i = 0; i < 12; i = i + 1) begin rp[i] <= 8'd0; end
        end else begin
            tx_start <= 1'b0;
            en_d <= esp_en;

            if (!esp_en) begin
                // ESP 处于复位：清空结果与事务
                res_valid <= 1'b0;
                notify_pend <= 1'b0;
                ready_pend <= 1'b0;
                ready_sent <= 1'b0;
                ready_timer <= 16'd0;
                resp_pend <= 1'b0;
                bad_left <= 4'd0;
                fstate <= 3'd0;
                fidx <= 8'd0;
                tstate <= 2'd0;
            end else begin
                // EN 上升沿：延时后发 READY
                if (esp_en && !en_d) begin
                    ready_timer <= READY_DLY;
                    ready_sent <= 1'b0;
                    drop_left <= drop_acks;
                end
                if (ready_timer != 16'd0) begin
                    ready_timer <= ready_timer - 16'd1;
                end else if (!ready_sent) begin
                    ready_pend <= 1'b1;
                end

                // 结果注入
                if (inject) begin
                    res_valid  <= 1'b1;
                    res_boot   <= BOOT_ID;
                    res_ev     <= res_ev + 16'd1;
                    res_status <= inj_status;
                    res_cmd    <= inj_cmd;
                    res_crc    <= 16'hF4DA;
                    bad_left   <= bad_reads;
                    notify_pend <= !drop_notify;
                end

                // ---------------- 帧解析 ----------------
                if (rx_valid) begin
                    case (fstate)
                        3'd0: if (rx_byte == 8'hAA) begin
                            fbuf[0] <= rx_byte; fidx <= 8'd1; fstate <= 3'd1;
                        end
                        3'd1: if (rx_byte == 8'h55) begin
                            fbuf[1] <= rx_byte; fidx <= 8'd2; fstate <= 3'd2;
                        end else fstate <= 3'd0;
                        3'd2, 3'd3, 3'd4: begin
                            fbuf[fidx] <= rx_byte; fidx <= fidx + 8'd1;
                            fstate <= fstate + 3'd1;
                        end
                        3'd5: begin
                            fbuf[5] <= rx_byte; flen_l <= rx_byte;
                            fidx <= 8'd6; fstate <= 3'd6;
                        end
                        3'd6: begin
                            fbuf[6] <= rx_byte; flen_h <= rx_byte;
                            ftot <= flen_l + 8'd9;
                            fidx <= 8'd7; fstate <= 3'd7;
                        end
                        3'd7: begin
                            fbuf[fidx] <= rx_byte;
                            fidx <= fidx + 8'd1;
                            if ((fidx + 8'd1) >= ftot) begin
                                rp_type <= fbuf[3];
                                rp_seq  <= fbuf[4];
                                rp_len  <= flen_l;
                                for (i = 0; i < 12; i = i + 1)
                                    rp[i] <= (i < flen_l) ? fbuf[7 + i] : 8'd0;
                                // RESULT_ACK：释放结果，不回帧
                                if ((fbuf[3] == T_RESULT_ACK) && res_valid &&
                                    ({fbuf[10], fbuf[9], fbuf[8], fbuf[7]} == res_boot) &&
                                    ({fbuf[12], fbuf[11]} == res_ev)) begin
                                    res_valid <= 1'b0;
                                end else if (fbuf[3] != T_RESULT_ACK) begin
                                    resp_pend <= 1'b1;
                                end
                                fstate <= 3'd0;
                                fidx   <= 8'd0;
                            end
                        end
                        default: fstate <= 3'd0;
                    endcase
                end

                // ---------------- 发送状态机 ----------------
                case (tstate)
                    2'd0: begin
                        if (ready_pend) begin
                            ready_pend <= 1'b0;
                            ready_sent <= 1'b1;
                            pl[0] = BOOT_ID[7:0];
                            pl[1] = BOOT_ID[15:8];
                            pl[2] = BOOT_ID[23:16];
                            pl[3] = BOOT_ID[31:24];
                            pl[4] = 8'h01; pl[5] = 8'd0;
                            pl[6] = 8'h02; pl[7] = 8'd0;
                            pl[8] = 8'h07; pl[9] = 8'd0;
                            pl[10] = 8'd0; pl[11] = 8'd0;
                            for (i = 12; i < 15; i = i + 1) pl[i] = 8'd0;
                            fmt_frame(T_READY, 8'd0, 8'd15);
                            tx_idx <= 8'd0;
                            tstate <= 2'd1;
                        end else if (notify_pend) begin
                            notify_pend <= 1'b0;
                            build_result(res_status, res_cmd, 8'd0);
                            fmt_frame(T_RESULT_NOTIFY, notify_seq, 8'd12);
                            notify_seq <= notify_seq + 8'd1;
                            tx_idx <= 8'd0;
                            tstate <= 2'd1;
                        end else if (resp_pend) begin
                            resp_pend <= 1'b0;
                            if ((rp_type == T_READ_RESULT) &&
                                res_valid &&
                                ({rp[3], rp[2], rp[1], rp[0]} == res_boot) &&
                                ({rp[5], rp[4]} == res_ev)) begin
                                // READ 命中：正常或按 bad_left 篡改 cmd
                                build_result(res_status, res_cmd,
                                             (bad_left != 4'd0) ? 8'h01 : 8'h00);
                                if (bad_left != 4'd0) bad_left <= bad_left - 4'd1;
                                fmt_frame(T_RESULT_DATA, rp_seq, 8'd12);
                            end else if ((rp_type == T_POLL_RESULT) && res_valid) begin
                                build_result(res_status, res_cmd, 8'd0);
                                fmt_frame(T_RESULT_DATA, rp_seq, 8'd12);
                            end else if (drop_left != 4'd0) begin
                                // 注入 ACK 丢失：不回复，等待 DUT 同 SEQ 重传
                                drop_left <= drop_left - 4'd1;
                            end else begin
                                // 通用 ACK：type/seq/status，POLL 带 pending=0
                                pl[0] = rp_type;
                                pl[1] = rp_seq;
                                pl[2] = 8'd0;
                                pl[3] = 8'd0;
                                fmt_frame(T_ACK, notify_seq, (rp_type == T_POLL_RESULT) ? 8'd4 : 8'd3);
                                notify_seq <= notify_seq + 8'd1;
                            end
                            tx_idx <= 8'd0;
                            tstate <= 2'd1;
                        end
                    end
                    2'd1: begin
                        tx_data  <= txbuf[tx_idx];
                        tx_start <= 1'b1;
                        tstate   <= 2'd2;
                    end
                    2'd2: begin
                        if (tx_busy) tstate <= 2'd3;
                    end
                    2'd3: begin
                        if (!tx_busy) begin
                            if ((tx_idx + 8'd1) >= tx_len) begin
                                tstate <= 2'd0;
                            end else begin
                                tx_idx <= tx_idx + 8'd1;
                                tstate <= 2'd1;
                            end
                        end
                    end
                    default: tstate <= 2'd0;
                endcase
            end
        end
    end

endmodule
