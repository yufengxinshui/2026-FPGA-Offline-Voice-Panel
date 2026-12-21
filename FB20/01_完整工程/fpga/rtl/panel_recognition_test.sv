// ============================================================================
// 答辩导读：识别率自测模块，用固定词条和固定试验次数生成可重复的识别统计。
// 测试过程：选择词条与次数 -> 启动一次监听 -> 收到结果或 5 s 超时记为一次尝试 -> 汇总本轮报告。
// 三类结果：命令码等于预期为命中，其他有效命令为串词，无结果或无效结果为拒识。
// 防漏计：等待窗口超时也计入 attempts，避免只统计芯片有输出的样本而虚高识别率。
// 报告握手：达到 trials 后保持 report_valid，串口准备好才清零并切换下一词条。
// 噪声标记：noisy 仅作为测试条件随报告导出，用于对比安静与噪声环境，不参与命中判决。
// 验证入口：tb_panel_recognition_test 覆盖命中、串词、拒识、超时和报告握手。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"

module panel_recognition_test #(
    parameter integer DEFAULT_TRIALS = 20,
    parameter integer TRIAL_MS = 5_000
) (
    input logic clk, rst, tick_ms, enabled,
    input logic start, more_trials, fewer_trials, noise_toggle,
    input logic event_valid,
    input logic [5:0] event_code,
    input logic report_ready,
    output logic report_valid,
    output logic [5:0] word_index, expected_code,
    output logic [6:0] trials, attempts,
    output logic noisy, listening,
    output logic [6:0] hits, mismatches, rejects
);
    `include "ld3320_vocab.svh"
    localparam integer TIME_W = $clog2(TRIAL_MS + 1);
    logic [TIME_W-1:0] remaining;
    logic [8*WORD_BYTES+7:0] entry;
    assign entry = vocabulary_entry(word_index);
    assign expected_code = entry[8*WORD_BYTES +: 6];

    always_ff @(posedge clk) begin
        if (rst || (!enabled && !report_valid)) begin
            report_valid <= 0;
            word_index <= 1;
            trials <= DEFAULT_TRIALS;
            attempts <= 0;
            noisy <= 0;
            listening <= 0;
            remaining <= 0;
            hits <= 0;
            mismatches <= 0;
            rejects <= 0;
        // 一轮统计结束后保持报告，直到串口侧准备好接收，再清零并切换词条。
        end else if (report_valid) begin
            if (report_ready) begin
                report_valid <= 0;
                word_index <= word_index == LAST_WORD ? 6'd1 : word_index + 1'b1;
                attempts <= 0;
                hits <= 0;
                mismatches <= 0;
                rejects <= 0;
            end
        end else if (enabled) begin
            if (!listening) begin
                if (attempts == 0) begin
                    if (more_trials && trials < 99) trials <= trials + 1'b1;
                    if (fewer_trials && trials > 1) trials <= trials - 1'b1;
                    if (noise_toggle) noisy <= !noisy;
                end
                if (start) begin
                    listening <= 1;
                    remaining <= TRIAL_MS;
                end
            // 收到识别结果或等待窗口结束都计作一次尝试，避免拒识样本从统计中消失。
            end else if (event_valid || (tick_ms && remaining == 1)) begin
                listening <= 0;
                attempts <= attempts + 1'b1;
                if (event_valid && event_code == expected_code) hits <= hits + 1'b1;
                else if (event_valid && `VALID_VOICE_CODE(event_code)) mismatches <= mismatches + 1'b1;
                else rejects <= rejects + 1'b1;
                if (attempts + 1'b1 == trials) report_valid <= 1;
            end else if (tick_ms) remaining <= remaining - 1'b1;
        end
    end
endmodule
