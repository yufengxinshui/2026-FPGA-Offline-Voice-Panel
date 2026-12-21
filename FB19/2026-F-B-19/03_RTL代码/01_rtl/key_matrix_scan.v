`timescale 1ns / 1ps
// 4x4 矩阵键盘扫描 + 0.5ms 采样消抖 + 单次按键事件
// 依据：command_dictionary.md §4（低有效、0.5ms 采样、连续 9 次稳定判定、长按不重复）
// 扫描：每次仅一行拉低，20us 后采样 4 条列线（FPGA 内部上拉，按下拉低）
// 消抖：每 0.5ms 形成一次原始矩阵，连续 9 次相同（含首个变化样本）才更新稳定矩阵
//       判稳窗口 4ms，最坏按下→事件延迟 ≈ 扫描 80us + 采样相位 0.5ms + 4ms ≈ 4.6ms（≤5ms）
// 多键：同时按下时按 key_id 最小者上报一次；其余键需释放后重新按下才产生事件
module key_matrix_scan #(
    parameter integer CLK_HZ           = 50_000_000,
    parameter integer SETTLE_US        = 20,
    parameter integer DEBOUNCE_SAMPLES = 9
)(
    input  wire        clk,
    input  wire        rst_n,

    output reg  [3:0]  row,
    input  wire [3:0]  col,

    output reg         key_valid,
    output reg  [3:0]  key_id,
    output reg  [15:0] matrix_stable,
    output reg  [15:0] matrix_raw
);

    localparam integer SETTLE_CYC    = (CLK_HZ / 1_000_000) * SETTLE_US;
    localparam integer DBNC_TICK_CYC = (CLK_HZ / 1_000_000) * 500;   // 0.5ms 判稳采样节拍
    localparam [3:0]   DBNC_MAX      = DEBOUNCE_SAMPLES;

    reg [1:0]  scan_row;
    reg [31:0] settle_cnt;
    reg [3:0]  col_sync0;
    reg [3:0]  col_sync1;

    reg [15:0] dbnc_tick_cnt;
    reg        tick_dbnc;

    reg [15:0] cand_m;
    reg [3:0]  dbnc_cnt;
    reg [15:0] rise;
    reg [3:0]  pick_id;
    reg        pick_valid;

    integer k;

    // 0.5ms 判稳采样节拍（单周期使能，不产生分频时钟）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dbnc_tick_cnt <= 16'd0;
            tick_dbnc     <= 1'b0;
        end else if (dbnc_tick_cnt >= (DBNC_TICK_CYC - 1)) begin
            dbnc_tick_cnt <= 16'd0;
            tick_dbnc     <= 1'b1;
        end else begin
            dbnc_tick_cnt <= dbnc_tick_cnt + 16'd1;
            tick_dbnc     <= 1'b0;
        end
    end

    // 列线两级同步
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            col_sync0 <= 4'b1111;
            col_sync1 <= 4'b1111;
        end else begin
            col_sync0 <= col;
            col_sync1 <= col_sync0;
        end
    end

    // 行扫描与列采样
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scan_row   <= 2'd0;
            settle_cnt <= 32'd0;
            row        <= 4'b1110;
            matrix_raw <= 16'd0;
        end else begin
            if (settle_cnt >= (SETTLE_CYC - 1)) begin
                settle_cnt <= 32'd0;

                // 记录当前行 4 列（低有效 -> 1 表示按下）
                case (scan_row)
                    2'd0:    matrix_raw[3:0]   <= ~col_sync1;
                    2'd1:    matrix_raw[7:4]   <= ~col_sync1;
                    2'd2:    matrix_raw[11:8]  <= ~col_sync1;
                    default: matrix_raw[15:12] <= ~col_sync1;
                endcase

                if (scan_row >= 2'd3) begin
                    scan_row <= 2'd0;
                    row      <= 4'b1110;
                end else begin
                    scan_row <= scan_row + 2'd1;
                    row      <= ~(4'b0001 << (scan_row + 2'd1));
                end
            end else begin
                settle_cnt <= settle_cnt + 32'd1;
            end
        end
    end

    // 优先编码：取 rise 中编号最小的位
    always @(*) begin
        pick_valid = 1'b0;
        pick_id    = 4'd0;
        for (k = 0; k < 16; k = k + 1) begin
            if (!pick_valid && rise[k]) begin
                pick_id    = k[3:0];
                pick_valid = 1'b1;
            end
        end
    end

    // 0.5ms 判稳与按键事件：首个变化样本计为第 1 次，连续 9 次（4ms）相同才判定稳定
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cand_m        <= 16'd0;
            dbnc_cnt      <= 4'd0;
            matrix_stable <= 16'd0;
            key_valid     <= 1'b0;
            key_id        <= 4'd0;
            rise          <= 16'd0;
        end else begin
            key_valid <= 1'b0;

            if (tick_dbnc) begin
                if (matrix_raw == cand_m) begin
                    if (dbnc_cnt < DBNC_MAX) begin
                        dbnc_cnt <= dbnc_cnt + 4'd1;
                    end
                    if (dbnc_cnt >= (DBNC_MAX - 4'd1)) begin
                        // 连续 9 次稳定：更新稳定矩阵并锁存按下沿
                        rise          <= cand_m & ~matrix_stable;
                        matrix_stable <= cand_m;
                        dbnc_cnt      <= DBNC_MAX;
                    end
                end else begin
                    cand_m   <= matrix_raw;
                    dbnc_cnt <= 4'd1;
                end
            end

            if (pick_valid) begin
                key_valid <= 1'b1;
                key_id    <= pick_id;
                rise      <= 16'd0;
            end
        end
    end

endmodule
