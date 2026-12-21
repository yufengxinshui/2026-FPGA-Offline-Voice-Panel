// 自检测试台：tb_voice_guard，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_voice_guard;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1, tick_ms = 1;
    logic result_pending = 0, req_ready = 1, rsp_valid = 0, rsp_ok = 0;
    logic [15:0] rsp_result = 0;
    logic [5:0] rsp_cmd = 0;
    wire chip_reset, req_valid, event_valid;
    wire [1:0] req_op;
    wire [5:0] event_code, compare_code;
    wire compare_valid;
    voice_guard #(.RESPONSE_TIMEOUT_MS(16), .RESET_MS(3)) dut (.*);
    always #5 clk = ~clk;

    task automatic answer(input logic [1:0] expected, input logic ok, input logic [15:0] result);
        wait (req_valid);
        if (req_op !== expected) $fatal(1, "Expected op %0d, got %0d", expected, req_op);
        @(posedge clk);
        @(negedge clk);
        rsp_valid = 1;
        rsp_ok = ok;
        rsp_result = result;
        rsp_cmd = result[5:0];
        @(negedge clk);
        rsp_valid = 0;
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
        answer(0, 1, 0);
        result_pending = 1;
        answer(1, 1, 16'd4);
        answer(1, 1, 16'h0104); // 原始快照不同，但归一化命令相同，仍需按原始数据一致性规则校验。
        if (event_valid || chip_reset) $fatal(1, "A single mismatch must retry silently");
        answer(1, 1, 16'd4);
        answer(1, 1, 16'd4);
        if (event_valid) $fatal(1, "Must release chip result before publishing");
        result_pending = 0;
        answer(2, 1, 0);
        if (!event_valid || event_code !== `CMD_LIGHT_UP) $fatal(1, "Missing verified event");
        @(negedge clk);
        if (event_valid) $fatal(1, "Event must be a pulse");

        result_pending = 1;
        repeat (3) begin
            answer(1, 1, 16'd5);
            answer(1, 1, 16'd6);
        end
        if (!chip_reset || !event_valid || event_code !== `CMD_VOICE_FAULT)
            $fatal(1, "Third readback fault must signal error and reset the chip");
        result_pending = 0;
        answer(0, 1, 0);
        result_pending = 1;
        answer(1, 1, 16'hff00);
        answer(1, 1, 16'hff00);
        result_pending = 0;
        answer(2, 1, 0);
        if (!event_valid || event_code !== `CMD_UNRECOGNIZED) $fatal(1, "Invalid code mapping");
        $display("PASS: tb_voice_guard");
        $finish;
    end
    initial #10000 $fatal(1, "Voice test timeout");
endmodule
