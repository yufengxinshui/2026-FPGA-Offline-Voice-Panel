// 自检测试台：tb_panel_outputs，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps

module tb_panel_outputs;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1, tick_ms = 0, socket_on = 0, muted = 0;
    logic [1:0] light_level = 0, fan_level = 0, beep_request = 0;
    wire light_pwm, fan_pwm, relay_enable, buzzer_enable;
    panel_outputs dut (.tune_values(72'd0), .*);
    always #10 clk = ~clk;

    task automatic check_pwm(input int lamp_total, fan_total);
        int lamp_count = 0, fan_count = 0;
        repeat (2000) begin
            @(negedge clk);
            if (light_pwm) lamp_count++;
            if (fan_pwm) fan_count++;
        end
        if (lamp_count != lamp_total || fan_count != fan_total)
            $fatal(1, "PWM duty mismatch %d/%d", lamp_count, fan_count);
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
        check_pwm(0, 0);
        light_level = 1; fan_level = 1;
        check_pwm(500, 900);
        light_level = 2; fan_level = 2;
        check_pwm(1200, 1600);
        light_level = 3; fan_level = 0;
        check_pwm(2000, 0);
        socket_on = 1;
        beep_request = 2;
        @(negedge clk);
        beep_request = 0;
        tick_ms = 1;
        if (!buzzer_enable || !relay_enable) $fatal(1, "Relay or first beep missing");
        repeat (80) @(negedge clk);
        if (buzzer_enable) $fatal(1, "Gap missing");
        repeat (80) @(negedge clk);
        if (!buzzer_enable) $fatal(1, "Second beep missing");
        muted = 1;
        @(negedge clk);
        if (buzzer_enable) $fatal(1, "Mute must stop the buzzer");
        $display("PASS: tb_panel_outputs");
        $finish;
    end
endmodule
