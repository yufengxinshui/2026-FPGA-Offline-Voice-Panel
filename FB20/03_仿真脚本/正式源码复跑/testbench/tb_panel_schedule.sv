// 自检测试台：tb_panel_schedule，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_panel_schedule;
    wire voice_link_fault = 1'b0; // W05: normal link; R01-R03 exercise faults.
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    logic clk = 0, rst = 1, rtc_sample = 0, rtc_ok = 0, reseed = 0;
    logic [23:0] time_bcd = 0, rtc_date = 0;
    logic [56:0] timer_table = {3'b000, 16'h1430, 3'b101, 16'h2200, 3'b110, 16'h0000};
    wire scheduled_valid;
    wire [2:0] scheduled_scene,scheduled_devices;
    wire [17:0] scheduled_device_cmds;
    wire [4:0] scheduled_label_action;
    wire [1:0] warning_beep;
    wire [3:0] seconds_left;
    int triggers = 0;
    panel_schedule scheduler (.*);

    logic key_valid = 0, voice_valid = 0;
    logic [5:0] key_cmd; logic [6:0] voice_cmd;
    wire [1:0] light_level, fan_level; wire [2:0] scene;
    wire socket_on, muted, scene_busy, quiet_active;
    wire [3:0] ui_status;
    wire wake_required;
    wire buzzer_enable;
    panel_core #(.CYCLES_PER_MS(1), .ENABLE_SCHEDULE(1)) loads (.key_is_web(1'b0),.voice_wake_notice(1'b0),
        .tick_ms(1'b1), .restore_valid(1'b0), .restore_scene(3'd0), .scene_profiles(88'd0),
        .confirm_mask(), .confirm_pending(), .confirmation_result_valid(), .confirmation_result(), .last_voice(), .beep_request(),
        .save_valid(), .save_scene(), .voice_apply(), .parameter_wait(), .parameter_is_fan(), .*
    );
    wire timer_alert_active;
    panel_timer_alert #(.CLK_HZ(40000)) buzzer (
        .clk(clk),.rst(rst),.tick_ms(1'b1),.beep_request(warning_beep),
        .active(timer_alert_active),.buzzer_enable(buzzer_enable));
    always #5 clk = ~clk;
    always @(posedge clk) if (scheduled_valid) triggers <= triggers + 1;

    task automatic snapshot(input [23:0] stamp, date, input bit valid = 1);
        @(negedge clk);
        {time_bcd, rtc_date} = {stamp, date};
        rtc_ok = valid;
        rtc_sample = 1;
        @(negedge clk);
        rtc_sample = 0;
    endtask

    task automatic key(input [5:0] cmd);
        @(negedge clk);
        key_valid = 1;
        key_cmd = cmd;
        @(negedge clk);
        key_valid = 0;
    endtask

    task automatic no_match;
        @(negedge clk);
        voice_valid = 1;
        voice_cmd = `CMD_UNRECOGNIZED;
        @(negedge clk);
        voice_valid = 0;
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        key(`CMD_LIGHT_ON);
        key(`CMD_MUTE_TOGGLE);
        repeat (3) no_match();
        if (!quiet_active || !muted || light_level != 1) $fatal(1, "Concurrent state setup");
        snapshot(24'h23_59_49, 24'h26_12_31);
        snapshot(24'h23_59_50, 24'h26_12_31);
        if (seconds_left != 10 || warning_beep != 3) $fatal(1, "Missing T-10 long warning");
        @(negedge clk);
        if (!buzzer_enable || !muted || seconds_left != 10) $fatal(1, "Timer warning must sound without changing daily mute");
        snapshot(24'h23_59_53, 24'h26_12_31);
        snapshot(24'h23_59_56, 24'h26_12_31);
        snapshot(24'h23_59_57, 24'h26_12_31);
        if (seconds_left != 3 || warning_beep != 1) $fatal(1, "Missing T-3 warning");
        snapshot(24'h23_59_58, 24'h26_12_31);
        if (seconds_left != 2 || warning_beep != 1) $fatal(1, "Missing T-2 warning");
        snapshot(24'h23_59_58, 24'h26_12_31);
        if (warning_beep != 0) $fatal(1, "Repeated RTC sample must not repeat warning");
        snapshot(24'h00_00_01, 24'h27_01_01);
        if (!scheduled_valid || scheduled_scene != `SCENE_AWAY)
            $fatal(1, "Dropped seconds across midnight lost the event");
        @(negedge clk);
        if (triggers != 1 || !scene_busy || light_level != 0 || ui_status != `UI_SCHEDULED)
            $fatal(1, "Scheduled scene must bypass manual lock and quiet");
        snapshot(24'h00_00_01, 24'h27_01_01);
        if (scheduled_valid) $fatal(1, "Repeated same-time RTC sample");
        repeat (400) @(negedge clk);
        if (scene != `SCENE_AWAY || scene_busy) $fatal(1, "Schedule scene must commit normally");
        snapshot(24'h21_59_59, 24'h27_01_01);
        snapshot(24'h22_00_00, 24'h27_01_01, 0);
        if (scheduled_valid || seconds_left) $fatal(1, "Invalid RTC must inhibit scheduling");
        snapshot(24'h22_00_01, 24'h27_01_01);
        if (scheduled_valid) $fatal(1, "First good RTC sample must establish a baseline");
        snapshot(24'h21_59_59, 24'h27_01_01);
        snapshot(24'h22_00_00, 24'h27_01_01);
        if (!scheduled_valid || scheduled_scene != `SCENE_SLEEP) $fatal(1, "Expected sleep schedule");
        snapshot(24'h21_59_59, 24'h27_01_01);
        snapshot(24'h22_00_00, 24'h27_01_01);
        if (scheduled_valid || triggers != 2) $fatal(1, "One trigger per slot per day");
        snapshot(24'h21_59_59, 24'h27_01_02);
        snapshot(24'h22_00_00, 24'h27_01_02);
        if (!scheduled_valid) $fatal(1, "Rearm on the next calendar date");
        $display("PASS: tb_panel_schedule (midnight, skipped samples, mute, lock/quiet, invalid RTC and daily dedupe)");
        $finish;
    end
    initial #200_000 $fatal(1, "Schedule test timed out");
endmodule
