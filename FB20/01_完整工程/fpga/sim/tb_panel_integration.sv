// 自检测试台：tb_panel_integration，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_panel_integration;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    logic clk = 0, rst = 1;
    logic [3:0] keypad_col_n;
    logic held_light_key = 0;
    logic voice_pending = 0, voice_req_ready = 1, voice_rsp_valid = 0, voice_rsp_ok = 1;
    logic [15:0] voice_rsp_result = 0;
    logic [5:0] voice_rsp_cmd = 0;
    logic restore_valid = 0;
    logic actuator_fault_valid = 0;
    logic [1:0] restore_scene = 0;
    logic mp3_busy = 0, mp3_done = 0, mp3_error = 0, mp3_auto_done = 1;
    wire mp3_start, voice_awake, wake_required, tick_ms;
    wire [1:0] key_page;
    wire [1:0] mp3_clip;
    wire [3:0] keypad_row_drive_low;
    wire voice_reset, voice_req_valid, save_valid;
    wire [1:0] voice_req_op, save_scene, light_level, fan_level, scene;
    wire socket_on, muted, scene_busy, confirm_pending, quiet_active;
    wire light_pwm, fan_pwm, relay_enable, buzzer_enable;
    wire [3:0] ui_status;
    wire [5:0] last_voice;
    wire [2:0] confirm_mask;
    // Keep this scene/fault integration test bounded; the real 30000-ms default
    // and rolling expiry are independently checked by tb_voice_dialogue.
    panel_logic_top #(.CLK_HZ(40_000), .PWM_HZ(20_000), .WAKE_WINDOW_MS(2000), .ENABLE_VOICE_PROMPTS(1)) dut (.oled_key_valid(1'b0),.oled_key_command(6'd0),.storage_ready(1'b1), .scene_profiles(18'd0), .scheduled_valid(1'b0),
        .setup_active(1'b0), .scheduled_scene(2'd0), .warning_beep(2'd0),
        .key_valid(), .key_long(), .key_cmd(), .review_mode(2'd0), .voice_reconfigure(1'b0), .tune_values(72'd0), .tick_ms(),
        .compare_valid(), .compare_code(), .event_valid(), .event_code(), .voice_apply(), .parameter_wait(), .parameter_is_fan(), .*
    );
    always #5 clk = ~clk;
    always @(posedge clk) begin
        mp3_done <= 0;
        if (mp3_start && mp3_auto_done) mp3_done <= 1;
    end

    // 第零行第零列为灯档增加键；只有当前选中的行才能通过触点拉低列输入。
    always_comb keypad_col_n = held_light_key && keypad_row_drive_low[0] ? 4'b1110 : 4'b1111;

    task automatic answer(input logic [1:0] op, input logic [15:0] result);
        wait (voice_req_valid);
        if (voice_req_op !== op) $fatal(1, "Unexpected transaction op=%0d", voice_req_op);
        @(posedge clk);
        @(negedge clk);
        voice_rsp_result = result;
        voice_rsp_cmd = result[5:0];
        voice_rsp_valid = 1;
        @(negedge clk);
        voice_rsp_valid = 0;
    endtask

    task automatic say(input logic [5:0] command);
        voice_pending = 1;
        answer(1, {11'd0, command});
        answer(1, {11'd0, command});
        voice_pending = 0;
        answer(2, 0);
        repeat (2) @(posedge clk);
        #1;
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;
        answer(0, 0);
        actuator_fault_valid = 1;
        @(negedge clk);
        actuator_fault_valid = 0;
        if (!buzzer_enable) $fatal(1, "Actuator fault must sound the first warning");
        @(negedge buzzer_enable);
        @(posedge buzzer_enable);
        @(negedge buzzer_enable);
        @(negedge clk);
        say(`CMD_WAKE);
        wait (voice_awake);
        if (relay_enable || light_level != 0 || fan_level != 0)
            $fatal(1, "Wake word must not execute a device command");
        say(`CMD_SOCKET_ON);
        if (!relay_enable || last_voice !== `CMD_SOCKET_ON || ui_status !== `UI_OK)
            $fatal(1, "Verified speech should drive relay at first core edge");
        say(`CMD_SLEEP);
        if (!scene_busy || fan_level !== 0 || !relay_enable) $fatal(1, "Scene start");
        repeat (7999) @(posedge clk);
        #1;
        if (fan_level !== 0 || !relay_enable) $fatal(1, "Fan step is early");
        @(posedge clk); #1;
        if (fan_level !== 1 || !relay_enable) $fatal(1, "Missing fan step at exact cycle");
        repeat (7999) @(posedge clk);
        #1;
        if (!relay_enable) $fatal(1, "Socket step is early");
        @(posedge clk); #1;
        if (relay_enable || scene_busy || scene !== `SCENE_SLEEP)
            $fatal(1, "Missing socket step at exact cycle");
        held_light_key = 1;
        repeat (200) @(negedge clk);
        if (light_level !== 1) $fatal(1, "Matrix key must reach the control core");
        held_light_key = 0;
        say(`CMD_LIGHT_OFF);
        if (light_level !== 1 || ui_status !== `UI_MANUAL || last_voice !== `CMD_LIGHT_OFF)
            $fatal(1, "Manual light setting must survive a later verified voice command");
        say(`CMD_SOCKET_ON);
        if (!relay_enable) $fatal(1, "The lamp lock must not block the socket");
        // 首次提示音失败也必须打开命令窗口，不能因实板 MP3 异常锁死语音。
        mp3_auto_done = 0;
        wait (!voice_awake);
        #1;
        say(`CMD_WAKE);
        @(negedge clk); mp3_error = 1;
        @(negedge clk); mp3_error = 0;
        wait (voice_awake);
        say(`CMD_LIGHT_ON);
        if (last_voice !== `CMD_LIGHT_ON)
            $fatal(1, "Core did not accept command after initial MP3 failure");
        $display("PASS: tb_panel_integration (including fail-open initial MP3 error)");
        $finish;
    end
    initial #5000000 $fatal(1, "Integration timeout");
endmodule
