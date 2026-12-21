// ============================================================================
// 答辩导读：答辩/调试数据汇集器，组织响应时间历史、识别率统计和 UART 导出。
// 两类页面：响应页观察三设备动作延迟，识别率页逐词条统计命中、串词和拒识。
// 历史缓存：最近 HISTORY 条响应记录写入环形 RAM，stored 表示有效条数，读写索引控制顺序而无需整块复位。
// 导出流程：按键启动后按记录序号逐条发送；to_send 防止重复启动，uart_ready 保证不覆盖正在发送的帧。
// 屏幕摘要：latest_mask/latest_ms 提供最近一次测量结果，详细周期数据保留在历史缓存中。
// 设计价值：同一硬件既能完成功能控制，也能形成可复现的量化答辩数据，而非仅凭口头描述性能。
// 验证入口：tb_panel_recognition_test、响应测量与串口解码测试共同覆盖。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"

module panel_review #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer HISTORY = 8
) (
    input logic clk, rst, tick_ms, review_enter,
    input logic key_valid,
    input logic [5:0] key_cmd,
    input logic compare_valid, event_valid,
    input logic [5:0] compare_code, event_code,
    input logic [2:0] voice_apply,
    input logic interrupted,
    input logic [1:0] light_level, fan_level,
    input logic socket_on, light_pwm, fan_pwm, relay_enable,
    output logic [1:0] review_mode, review_device,
    output logic review_number_valid,
    output logic [8:0] review_number,
    output logic [5:0] review_word,
    output logic [6:0] review_trials, review_attempts,
    output logic review_noisy, review_listening,
    output wire debug_uart_tx
);
    localparam integer PTR = $clog2(HISTORY);
    logic result_valid, result_interrupted;
    logic [5:0] result_code;
    logic [2:0] result_mask;
    logic [74:0] result_cycles;
    logic [26:0] result_ms;
    logic [2:0] latest_mask;
    logic [26:0] latest_ms;
    logic [PTR-1:0] write_index, read_index;
    logic [PTR:0] stored, to_send;
    logic [7:0] dump_record;
    // 位宽与串口记录保持一致；数据 RAM 无需整块复位，有效性由索引控制。
    (* ram_style = "distributed" *) logic [84:0] history [0:HISTORY-1];
    wire [84:0] row_data = history[read_index];
    wire [74:0] row_cycles = row_data[74:0];
    wire [2:0] row_mask = row_data[77:75];

    wire latency_page = review_mode == 1;
    wire recognition_page = review_mode == 2;
    wire confirm_key = key_valid && key_cmd == `CMD_AWAY;
    wire report_valid, uart_ready, report_ready;
    wire [5:0] expected_code;
    wire [6:0] hits, mismatches, rejects;
    assign report_ready = uart_ready && report_valid;
    wire send_latency = uart_ready && !report_valid && to_send != 0;

    assign review_number_valid = latest_mask[review_device];
    assign review_number = latest_ms[9*review_device +: 9];

    panel_response_timer #(.CLK_HZ(CLK_HZ)) timer (.*);
    panel_recognition_test recognizer (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .enabled(recognition_page),
        .start(confirm_key), .more_trials(key_valid && key_cmd == `CMD_FAN_UP),
        .fewer_trials(key_valid && key_cmd == `CMD_FAN_DOWN),
        .noise_toggle(key_valid && key_cmd == `CMD_FAN_OFF), .event_valid(event_valid),
        .event_code(event_code), .report_ready(report_ready), .report_valid(report_valid),
        .word_index(review_word), .expected_code(expected_code), .trials(review_trials),
        .attempts(review_attempts), .noisy(review_noisy), .listening(review_listening),
        .hits(hits), .mismatches(mismatches), .rejects(rejects)
    );
    review_csv_tx #(.CLK_HZ(CLK_HZ)) uart (
        .clk(clk), .rst(rst), .valid(report_ready || send_latency), .recognition(report_ready),
        .index(report_ready ? 8'(review_word) : dump_record),
        .code(report_ready ? 8'(expected_code) : {2'd0, row_data[84:79]}),
        .flags(report_ready ? {7'd0, review_noisy} : {4'd0, row_data[78], row_mask}),
        .a(report_ready ? 32'(hits) : row_mask[0] ? 32'(row_cycles[24:0]) : 32'hFFFFFFFF),
        .b(report_ready ? 32'(mismatches) : row_mask[1] ? 32'(row_cycles[49:25]) : 32'hFFFFFFFF),
        .c(report_ready ? 32'(rejects) : row_mask[2] ? 32'(row_cycles[74:50]) : 32'hFFFFFFFF),
        .ready(uart_ready), .tx(debug_uart_tx)
    );

    function automatic [PTR-1:0] next_index(input [PTR-1:0] index);
        next_index = index == HISTORY - 1 ? 0 : index + 1'b1;
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            review_mode <= 0;
            review_device <= 0;
            write_index <= 0;
            read_index <= 0;
            stored <= 0;
            to_send <= 0;
            dump_record <= 1;
            latest_mask <= 0;
            latest_ms <= 0;
        end else begin
            if (review_enter) review_mode <= 1;
            else if (key_valid && review_mode != 0) begin
                case (key_cmd)
                    `CMD_NORMAL: review_mode <= 1;
                    `CMD_SLEEP: review_mode <= 2;
                    `CMD_CANCEL: review_mode <= 0;
                    `CMD_LIGHT_UP: review_device <= review_device == 0 ? 2 : review_device - 1'b1;
                    `CMD_LIGHT_DOWN: review_device <= review_device == 2 ? 0 : review_device + 1'b1;
                    default: ;
                endcase
            end
            if (result_valid) begin
                history[write_index] <= {result_code, result_interrupted, result_mask, result_cycles};
                write_index <= next_index(write_index);
                if (stored < HISTORY) stored <= stored + 1'b1;
                latest_mask <= result_mask;
                latest_ms <= result_ms;
            end
            if (latency_page && confirm_key && to_send == 0) begin
                read_index <= stored == HISTORY ? write_index : 0;
                to_send <= stored;
                dump_record <= 1;
            end else if (send_latency) begin
                read_index <= next_index(read_index);
                to_send <= to_send - 1'b1;
                dump_record <= dump_record + 1'b1;
            end
        end
    end
endmodule
