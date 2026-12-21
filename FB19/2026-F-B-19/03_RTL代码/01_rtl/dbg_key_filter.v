`timescale 1ns / 1ps
// 板载调试按键消抖（低有效输入）
// 用途：仅 M1 原型的调试激励，不是赛题 4x4 矩阵键盘消抖模块
// 行为：输入稳定 DEBOUNCE_MS 毫秒后更新状态；检测到"稳定按下"时输出一个单周期 press_pulse
module dbg_key_filter #(
    parameter integer DEBOUNCE_MS = 20,
    parameter integer CLK_HZ      = 50_000_000
)(
    input  wire sys_clk,
    input  wire sys_rst_n,
    input  wire key_in,
    output reg  press_pulse
);

    localparam integer CNT_MAX = (CLK_HZ / 1000) * DEBOUNCE_MS;
    localparam integer CNT_W   = (CNT_MAX <= 1) ? 1 : $clog2(CNT_MAX);

    reg [1:0]       key_sync;
    reg             key_stable;
    reg [CNT_W-1:0] dbnc_cnt;

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            key_sync    <= 2'b11;
            key_stable  <= 1'b1;
            dbnc_cnt    <= {CNT_W{1'b0}};
            press_pulse <= 1'b0;
        end else begin
            key_sync    <= {key_sync[0], key_in};
            press_pulse <= 1'b0;

            if (key_sync[1] == key_stable) begin
                dbnc_cnt <= {CNT_W{1'b0}};
            end else if (dbnc_cnt >= (CNT_MAX - 1)) begin
                dbnc_cnt   <= {CNT_W{1'b0}};
                key_stable <= key_sync[1];
                if (key_sync[1] == 1'b0) begin
                    press_pulse <= 1'b1;
                end
            end else begin
                dbnc_cnt <= dbnc_cnt + 1'b1;
            end
        end
    end

endmodule
