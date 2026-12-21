// 自检测试台：tb_panel_recognition_test，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_panel_recognition_test;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1, tick_ms = 1, enabled = 0;
    logic start = 0, more_trials = 0, fewer_trials = 0, noise_toggle = 0;
    logic result_pending = 0;
    logic rsp_valid = 0;
    logic [5:0] chip_code = 0, rsp_cmd = 0;
    logic [15:0] rsp_result = 0;
    wire req_valid, event_valid, chip_reset, compare_valid;
    wire [1:0] req_op;
    wire [5:0] event_code, compare_code, word_index, expected_code;
    wire [6:0] trials, attempts, hits, mismatches, rejects;
    wire report_valid, report_ready, noisy, listening, tx;
    wire ready;
    assign report_ready = ready && report_valid;
    always #5 clk = ~clk;

    voice_guard #(.RESET_MS(2)) guard (.req_ready(1'b1), .rsp_ok(1'b1), .*);
    // LD3320 事务模型响应初始化、两次状态与 C5 快照读取以及结果释放。
    // 引脚级 LD3320 仿真另行核对原生 SPI 事务顺序。
    always @(posedge clk) begin
        rsp_valid <= !rst && req_valid;
        rsp_cmd <= chip_code;
        rsp_result <= {10'h3A1, chip_code};
    end
    panel_recognition_test #(.DEFAULT_TRIALS(4), .TRIAL_MS(15)) dut (.*);
    review_csv_tx #(.CLK_HZ(1_152_000)) uart (
        .clk(clk), .rst(rst), .valid(report_ready), .recognition(1'b1),
        .index(8'(word_index)), .code(8'(expected_code)), .flags({7'd0, noisy}),
        .a(32'(hits)), .b(32'(mismatches)), .c(32'(rejects)), .*
    );

    task automatic trial(input [5:0] id, input bit answer);
        @(negedge clk);
        start = 1;
        @(negedge clk);
        start = 0;
        if (!listening) $fatal(1, "Trial did not open");
        if (answer) begin
            chip_code = id;
            result_pending = 1;
            wait(event_valid);
            @(negedge clk);
            result_pending = 0;
        end
        wait(!listening);
        @(negedge clk);
    endtask

    task automatic receive_byte(output [7:0] data);
        @(negedge tx);
        repeat (5) @(negedge clk);
        if (tx) $fatal(1, "UART start bit");
        for (integer bit_id = 0; bit_id < 8; bit_id++) begin
            repeat (10) @(negedge clk);
            data[bit_id] = tx;
        end
        repeat (10) @(negedge clk);
        if (!tx) $fatal(1, "UART stop bit");
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        repeat (10) @(negedge clk);
        enabled = 1;
        noise_toggle = 1;
        @(negedge clk);
        noise_toggle = 0;
        fork
            begin
                trial(`CMD_WAKE, 1);
                if (attempts != 1 || hits != 1) $fatal(1, "Expected hit");
                trial(`CMD_LIGHT_ON, 1);
                if (attempts != 2 || mismatches != 1) $fatal(1, "Expected substitute");
                trial(0, 1);
                if (attempts != 3 || rejects != 1) $fatal(1, "Expected no-candidate reject");
                trial(0, 0);
                wait(word_index == 2);
                if (attempts || hits || mismatches || rejects) $fatal(1, "Per-word counters must reset");
            end
            begin
                string expected;
                reg [7:0] data;
                expected = "R,01,01,01,00000001,00000001,00000002";
                for (integer i = 0; i < expected.len(); i++) begin
                    receive_byte(data);
                    if (data !== expected.getc(i))
                        $fatal(1, "CSV byte %0d expected %h, got %h", i, expected.getc(i), data);
                end
                receive_byte(data);
                if (data !== 8'h0D) $fatal(1, "CSV must end in CR LF, first got %h", data);
                receive_byte(data);
                if (data !== 8'h0A) $fatal(1, "CSV must end in CR LF, second got %h", data);
            end
        join
        $display("PASS: tb_panel_recognition_test (adapter model, hit/substitution/reject/timeout and 115200 8N1 CSV)");
        $finish;
    end
    initial #250_000 $fatal(1, "Recognition test timed out");
endmodule
