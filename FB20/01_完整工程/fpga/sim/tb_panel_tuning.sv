// 自检测试台：tb_panel_tuning，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module tb_panel_tuning;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1, key0_event = 0, key_valid = 0;
    logic [5:0] key_cmd = 0;
    logic tune_restore_valid = 0, tune_write_done = 0, tune_write_ok = 0;
    logic [71:0] tune_restore_values = 0;
    wire [71:0] tune_values, tune_write_values;
    wire tune_active, tune_write, voice_reconfigure;
    wire [3:0] tune_field;
    wire [1:0] tune_status;
    wire [7:0] tune_value;
    wire light_pwm, buzzer_enable;
    logic [1:0] beep_request = 0;
    panel_tuning #(.FAN_LEVELS(2)) dut (.*);
    panel_outputs #(.CLK_HZ(2_500_000), .PWM_HZ(25_000), .FAN_LEVELS(2),
                    .USE_RUNTIME_TUNING(1), .PASSIVE_BUZZER(1), .TONE_HZ(250_000)) load (
        .tick_ms(1'b1), .light_level(2'd1), .fan_level(2'd1), .socket_on(1'b0),
        .muted(1'b0), .fan_pwm(), .relay_enable(), .*
    );
    always #5 clk = ~clk;

    task automatic press(input [5:0] command);
        key_cmd = command;
        key_valid = 1;
        @(negedge clk);
        key_valid = 0;
    endtask

    task automatic check_duty(input integer expected);
        integer count;
        count = 0;
        repeat (100) @(negedge clk);
        repeat (100) begin
            @(negedge clk);
            if (light_pwm) count++;
        end
        if (count != expected) $fatal(1, "PWM updated to %0d rather than %0d", count, expected);
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        tune_restore_values = `PANEL_TUNE_DEFAULT(2);
        tune_restore_values[7:0] = 8'd34;
        tune_restore_valid = 1;
        @(negedge clk);
        tune_restore_valid = 0;
        check_duty(34);
        key0_event = 1;
        @(negedge clk);
        key0_event = 0;
        if (!tune_active || tune_value != 34) $fatal(1, "KEY0 must open at restored lamp setting");
        press(`CMD_FAN_UP);
        check_duty(35);
        repeat (5) press(`CMD_LIGHT_DOWN);
        if (tune_field != 6) $fatal(1, "2-stage fan must skip third stage");
        press(`CMD_FAN_UP);
        if (!voice_reconfigure || tune_value != `PANEL_LD_SENSITIVITY + 1)
            $fatal(1, "VAD edit must reconfigure the voice adapter");
        press(`CMD_AWAY);
        if (!tune_write || tune_status != 1 || tune_write_values != tune_values)
            $fatal(1, "Confirm must capture the live settings for EEPROM");
        tune_write_done = 1;
        tune_write_ok = 1;
        @(negedge clk);
        tune_write_done = 0;
        if (tune_status != 2) $fatal(1, "Display must indicate verified save");
        press(`CMD_SLEEP);
        if (!voice_reconfigure || tune_values !== `PANEL_TUNE_DEFAULT(2))
            $fatal(1, "Factory action must apply defaults");
        press(`CMD_CANCEL);
        if (tune_active || tune_values[7:0] != 35)
            $fatal(1, "Cancel must restore last verified settings");

        beep_request = 1;
        @(negedge clk);
        beep_request = 0;
        @(posedge buzzer_enable);
        begin
            time start_edge;
            start_edge = $time;
            @(negedge buzzer_enable);
            if ($time - start_edge != 50) $fatal(1, "Passive buzzer half-period");
        end
        $display("PASS: tb_panel_tuning (live PWM, VAD/gain configuration event, save, cancel, factory and passive buzzer)");
        $finish;
    end
    initial #100000 $fatal(1, "Tuning path timed out");
endmodule
