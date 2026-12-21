// 自检测试台：tb_panel_response_timer，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps

module tb_panel_response_timer;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1, tick_ms = 1, compare_valid = 0, interrupted = 0;
    logic [5:0] compare_code = 0;
    logic [2:0] voice_apply = 0;
    logic [1:0] light_level = 0, fan_level = 0;
    logic socket_on = 0, light_pwm = 0, fan_pwm = 0, relay_enable = 0;
    wire result_valid, result_interrupted;
    wire [5:0] result_code;
    wire [2:0] result_mask;
    wire [74:0] result_cycles;
    wire [26:0] result_ms;
    always #5 clk = ~clk;
    panel_response_timer #(.WINDOW_CYCLES(20)) dut (.*);

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;
        compare_code = 12;
        compare_valid = 1;
        @(negedge clk);
        compare_valid = 0;
        for (int step = 1; step <= 20; step++) begin
            voice_apply = 0;
            case (step)
                1: light_pwm = 1; // 原有环境中的 PWM 翻转；此时新目标档位尚未生效，不应开始计量响应。
                2: light_pwm = 0;
                3: begin light_level = 1; voice_apply = 3'b111; end
                5: light_pwm = 1;
                7: begin fan_level = 2; fan_pwm = 1; end
                11: begin socket_on = 1; relay_enable = 1; end
                default: ;
            endcase
            if (step > 5) light_pwm = step[0];
            @(negedge clk);
            if (step < 20 && result_valid) $fatal(1, "Premature history record");
        end
        if (!result_valid || result_interrupted || result_code != 12 || result_mask != 7 ||
            result_cycles !== {25'd11, 25'd7, 25'd5} || result_ms !== {9'd11, 9'd7, 9'd5})
            $fatal(1, "Latency ticks must start at compare and omit prior PWM edges");
        compare_code = 10;
        compare_valid = 1;
        @(negedge clk);
        compare_valid = 0;
        repeat (2) @(negedge clk);
        interrupted = 1;
        @(negedge clk);
        if (!result_valid || !result_interrupted || result_code != 10 || result_mask != 0)
            $fatal(1, "Interrupted records must identify no captured edge");
        $display("PASS: tb_panel_response_timer (verified origin, 3 real edges, ambient PWM and interruption)");
        $finish;
    end
    initial #100_000 $fatal(1, "Response timer timed out");
endmodule
