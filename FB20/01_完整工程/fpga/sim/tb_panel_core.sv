// 自检测试台：tb_panel_core，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_panel_core;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    logic clk = 0, rst = 1, tick_ms = 0;
    logic key_valid = 0, voice_valid = 0, restore_valid = 0;
    logic [5:0] key_cmd = 0, voice_cmd = 0;
    logic [2:0] restore_scene = 0;
    wire [1:0] light_level, fan_level, beep_request; wire [2:0] scene, save_scene;
    wire socket_on, muted, scene_busy, confirm_pending, quiet_active, save_valid;
    wire [3:0] ui_status;
    wire wake_required;
    wire [5:0] last_voice;
    wire [2:0] confirm_mask;
    panel_core #(.CYCLES_PER_MS(1)) dut (.key_is_web(1'b0),.voice_wake_notice(1'b0),.scene_profiles(88'd0), .scheduled_valid(1'b0), .scheduled_scene(2'd0), .voice_apply(), .parameter_wait(), .parameter_is_fan(), .*);
    always #5 clk = ~clk;

    task automatic send(input logic [5:0] command, input logic manual = 0);
        @(negedge clk);
        voice_valid = !manual;
        key_valid = manual;
        voice_cmd = command;
        key_cmd = command;
        @(negedge clk);
        voice_valid = 0;
        key_valid = 0;
    endtask

    task automatic ticks(input int count);
        tick_ms = 1;
        repeat (count) @(negedge clk);
        tick_ms = 0;
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
        send(`CMD_LIGHT_UP);
        send(`CMD_LIGHT_UP);
        send(`CMD_LIGHT_UP);
        send(`CMD_LIGHT_UP);
        if (light_level !== 3 || beep_request !== 1) $fatal(1, "Lamp must saturate");
        send(`CMD_FAN_ON);
        send(`CMD_FAN_UP);
        send(`CMD_SOCKET_ON);
        send(`CMD_SLEEP);
        if (light_level !== 0 || fan_level !== 2 || socket_on !== 1 || !scene_busy || beep_request !== 1)
            $fatal(1, "Scene first step must affect only light");
        ticks(199);
        if (fan_level !== 2 || socket_on !== 1) $fatal(1, "Fan changed too early");
        ticks(1);
        if (fan_level !== 1 || socket_on !== 1) $fatal(1, "Missing fan step at 200 ms");
        ticks(199);
        if (socket_on !== 1 || !scene_busy || save_valid) $fatal(1, "Relay changed too early");
        ticks(1);
        if (socket_on !== 0 || scene !== `SCENE_SLEEP || !muted || !save_valid ||
            save_scene !== `SCENE_SLEEP || scene_busy || beep_request !== 0)
            $fatal(1, "Sleep commit must persist and be silent");

        send(`CMD_NORMAL);
        ticks(400);
        if (muted || fan_level !== 0 || light_level !== 1 || !socket_on || scene !== `SCENE_NORMAL) $fatal(1, "Normal restore");
        send(`CMD_SOCKET_OFF);
        send(`CMD_LIGHT_ON, 1);
        ticks(9999);
        send(`CMD_LIGHT_OFF);
        if (light_level !== 1 || ui_status !== `UI_MANUAL) $fatal(1, "Manual lock before 10 s");
        send(`CMD_FAN_ON);
        if (fan_level !== 1) $fatal(1, "Manual lamp lock must not block fan");
        ticks(1);
        send(`CMD_CLOSE);
        if (!confirm_pending || confirm_mask !== 3'b011 || light_level !== 1 || ui_status !== `UI_CONFIRM)
            $fatal(1, "Ambiguous close must not actuate anything");
        send(`CMD_SOCKET_ON);
        if (socket_on || !confirm_pending) $fatal(1, "Unrelated speech cannot confirm");
        send(`CMD_LIGHT_OFF);
        if (light_level !== 0 || confirm_pending) $fatal(1, "Explicit confirmation must apply");
        ticks(10000);
        if (ui_status !== `UI_HOME) $fatal(1, "UI must return home after inactivity");

        send(`CMD_UNRECOGNIZED);
        send(`CMD_UNRECOGNIZED);
        send(`CMD_CANCEL);
        if (beep_request !== 1) $fatal(1, "Accepted cancel must single beep");
        send(`CMD_UNRECOGNIZED);
        if (quiet_active) $fatal(1, "Recognized speech must break the no-match streak");
        send(`CMD_UNRECOGNIZED);
        send(`CMD_UNRECOGNIZED);
        if (!quiet_active || beep_request !== 2) $fatal(1, "Three failures must enter quiet period");
        send(`CMD_SOCKET_ON);
        if (socket_on || !quiet_active) $fatal(1, "Speech must not end the fixed five-second quiet period");
        send(`CMD_FAN_OFF, 1);
        if (fan_level !== 0 || !quiet_active) $fatal(1,"Manual control must work during quiet");
        ticks(4999);
        if (!quiet_active) $fatal(1,"Quiet ended before five seconds");
        send(`CMD_NORMAL);if(scene_busy || !quiet_active)$fatal(1,"Scene bypassed quiet period");
        ticks(1);if(quiet_active)$fatal(1,"Quiet did not end after five seconds");
        send(`CMD_SOCKET_ON);if(!socket_on)$fatal(1,"Speech did not resume after quiet period");
        ticks(1);
        send(`CMD_SOCKET_ON);
        if (!socket_on || quiet_active) $fatal(1, "Quiet period must expire at 5 s");

        @(negedge clk);
        key_valid = 1;
        voice_valid = 1;
        key_cmd = `CMD_LIGHT_UP;
        voice_cmd = `CMD_LIGHT_OFF;
        @(negedge clk);
        key_valid = 0;
        voice_valid = 0;
        if (light_level !== 1) $fatal(1, "Key must win simultaneous arbitration");
        send(`CMD_VOICE_FAULT);
        if (ui_status !== `UI_VOICE_FAULT || beep_request !== 2) $fatal(1, "Voice fault UI");

        @(negedge clk);
        restore_scene = `SCENE_AWAY;
        restore_valid = 1;
        @(negedge clk);
        restore_valid = 0;
        ticks(400);
        if (scene !== `SCENE_AWAY || light_level !== 0 || fan_level !== 0 || socket_on || save_valid)
            $fatal(1, "EEPROM restore event must apply scene without rewriting EEPROM");
        ticks(10000);
        send(`CMD_LIGHT_ON);
        send(`CMD_FAN_ON);
        send(`CMD_SOCKET_ON);
        send(`CMD_AWAY);
        if (light_level !== 0 || fan_level !== 1 || !socket_on || !scene_busy)
            $fatal(1, "Away command must start at the lamp");
        ticks(200);
        if (fan_level !== 0 || !socket_on) $fatal(1, "Away fan step");
        ticks(200);
        if (socket_on || muted || !save_valid || save_scene !== `SCENE_AWAY || beep_request !== 1)
            $fatal(1, "Away command must turn off the final load, persist and single beep");
        send(`CMD_CLOSE);
        if (confirm_pending || ui_status != `UI_NO_ACTION || beep_request != 2)
            $fatal(1, "No eligible close candidate must double beep");
        send(`CMD_OPEN);
        send(`CMD_CONFIRM);
        if (!confirm_pending || confirm_mask !== 3'b111 || light_level || fan_level || socket_on)
            $fatal(1, "Confirm must not guess among multiple candidates");
        send(`CMD_TWO);
        if (confirm_pending || fan_level != 1 || light_level || socket_on)
            $fatal(1, "Numeric choice must resolve the displayed candidate");
        send(`CMD_CLOSE);
        send(`CMD_CONFIRM);
        if (confirm_pending || fan_level) $fatal(1, "Single voice confirm failed");
        send(`CMD_OPEN);
        send(`CMD_FAN_ON, 1);
        if (confirm_pending || fan_level != 1) $fatal(1, "Keyboard candidate selection failed");
        send(`CMD_CLOSE);
        send(`CMD_MUTE_TOGGLE, 1);
        if (confirm_pending || fan_level || muted) $fatal(1, "Keyboard confirm failed");
        send(`CMD_OPEN);
        send(`CMD_CANCEL, 1);
        if (confirm_pending || ui_status != `UI_CANCELLED) $fatal(1, "Keyboard cancel failed");
        send(`CMD_OPEN);
        ticks(9999);
        send(`CMD_CONFIRM);
        if (!confirm_pending) $fatal(1, "Invalid confirm altered deadline");
        ticks(1);
        if (confirm_pending || ui_status != `UI_HOME) $fatal(1, "Confirmation did not expire");
        send(`CMD_LIGHT_ON, 1);
        send(`CMD_SLEEP);
        if (!scene_busy || light_level) $fatal(1, "Voice scene must bypass manual lock");
        send(`CMD_SOCKET_ON, 1);
        if (ui_status != `UI_BUSY || socket_on) $fatal(1, "Device request during scene");
        ticks(200);
        send(`CMD_NORMAL);
        if (light_level != 1 || !scene_busy) $fatal(1, "Replacement scene must restart at lamp");
        ticks(199);
        if (fan_level != 1 || socket_on) $fatal(1, "Replacement scene retained old deadline");
        ticks(1);
        if (fan_level || socket_on) $fatal(1, "Replacement fan step");
        ticks(200);
        if (!save_valid || save_scene != `SCENE_NORMAL || !socket_on)
            $fatal(1, "Only replacement scene may commit");
        send(`CMD_LIGHT_OFF);
        if (light_level || ui_status != `UI_OK) $fatal(1, "Scene must clear manual locks");
        send(`CMD_AWAY, 1);
        ticks(400);
        send(`CMD_LIGHT_ON);
        send(`CMD_FAN_ON);
        send(`CMD_SOCKET_ON);
        if (light_level != 1 || fan_level != 1 || !socket_on)
            $fatal(1, "Keyboard scene must not set device locks");
        send(`CMD_OPEN);
        if (confirm_pending || ui_status != `UI_NO_ACTION || beep_request != 2)
            $fatal(1, "No eligible open candidate must double beep");
        $display("PASS: tb_panel_core");
        $finish;
    end
endmodule

