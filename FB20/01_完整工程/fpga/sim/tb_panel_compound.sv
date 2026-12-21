// 自检测试台：tb_panel_compound，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_panel_compound;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    logic clk = 0, rst = 1, tick_ms = 0, key_valid = 0, voice_valid = 0;
    logic [5:0] key_cmd = 0, voice_cmd = 0;
    wire [1:0] light_level, fan_level, fan_level_three, beep_request;
    wire socket_on, confirm_pending, quiet_active;
    wire [3:0] ui_status;
    wire fan_pwm_three;
    wire wake_required_dut, wake_required_three;
    panel_core #(.CYCLES_PER_MS(1)) dut (.key_is_web(1'b0),.voice_wake_notice(1'b0),
        .restore_valid(1'b0), .restore_scene(3'd0), .scene_profiles(88'd0),
        .scheduled_valid(1'b0), .scheduled_scene(2'd0), .scene(), .muted(), .scene_busy(),
        .last_voice(), .confirm_mask(), .save_valid(), .save_scene(), .voice_apply(), .parameter_wait(), .parameter_is_fan(), .*
    );
    panel_core #(.CYCLES_PER_MS(1), .FAN_LEVELS(3)) three (.key_is_web(1'b0),.voice_wake_notice(1'b0),
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .key_valid(key_valid), .voice_valid(voice_valid),
        .key_cmd(key_cmd), .voice_cmd(voice_cmd), .restore_valid(1'b0), .restore_scene(3'd0),
        .scene_profiles(88'd0), .scheduled_valid(1'b0), .scheduled_scene(2'd0),
        .fan_level(fan_level_three)
    );
    panel_outputs #(.CLK_HZ(100_000_000), .PWM_HZ(1_000_000), .FAN_LEVELS(3)) pwm (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .light_level(2'd0), .fan_level(fan_level_three),
        .socket_on(1'b0), .muted(1'b0), .beep_request(2'd0), .fan_pwm(fan_pwm_three)
    );
    always #5 clk = ~clk;

    task automatic send(input [5:0] command, input bit manual = 0);
        @(negedge clk);
        key_valid = manual;
        voice_valid = !manual;
        key_cmd = command;
        voice_cmd = command;
        @(negedge clk);
        key_valid = 0;
        voice_valid = 0;
    endtask

    task automatic ticks(input int count);
        tick_ms = 1;
        repeat (count) @(negedge clk);
        tick_ms = 0;
    endtask

    task automatic check_fan_pwm(input int expected);
        int active;
        active = 0;
        repeat (100) begin
            @(negedge clk);
            if (fan_pwm_three) active++;
        end
        if (active != expected) $fatal(1, "Three-level build expected %0d%%, got %0d%%", expected, active);
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        send(`CMD_LIGHT_2);
        if (light_level != 2) $fatal(1, "Full phrase lamp");
        send(`CMD_FAN_1);
        check_fan_pwm(45);
        send(`CMD_FAN_2);
        check_fan_pwm(65);
        send(`CMD_FAN_SET);
        if (ui_status != `UI_WAIT_NUMBER || fan_level != 2) $fatal(1, "Prefix must wait for a number");
        send(`CMD_THREE);
        if (ui_status != `UI_BAD_LEVEL || fan_level != 2 || beep_request != 2 || fan_level_three != 3)
            $fatal(1, "Third fan level must be build-specific");
        check_fan_pwm(85);
        send(`CMD_FAN_3);
        if (ui_status != `UI_BAD_LEVEL || fan_level != 2) $fatal(1, "Full phrase validation");

        send(`CMD_LIGHT_SET);
        ticks(4999);
        send(`CMD_THREE);
        if (light_level != 3) $fatal(1, "Digit at 4999 ms should apply");
        send(`CMD_LIGHT_SET);
        ticks(5000);
        if (ui_status != `UI_PARAM_TIMEOUT || beep_request != 2)
            $fatal(1, "Five-second parameter timeout");
        send(`CMD_ONE);
        if (light_level != 3) $fatal(1, "Late standalone digit must not act");

        send(`CMD_LIGHT_SET);
        send(`CMD_CLOSE);
        if (!confirm_pending) $fatal(1, "Ambiguity must replace the parameter window");
        send(`CMD_TWO);
        if (fan_level != 0 || light_level != 3 || confirm_pending)
            $fatal(1, "Numeric choice must close the candidate fan, not set a level");
        send(`CMD_LIGHT_SET);
        send(`CMD_SOCKET_ON);
        send(`CMD_ONE);
        if (!socket_on || light_level != 3) $fatal(1, "Other command must interrupt parameter window");

        send(`CMD_LIGHT_DOWN, 1);
        send(`CMD_LIGHT_SET);
        if (ui_status != `UI_MANUAL || light_level != 2) $fatal(1, "Locked prefix");
        send(`CMD_LIGHT_1);
        if (ui_status != `UI_MANUAL || light_level != 2) $fatal(1, "Locked full phrase");
        send(`CMD_FAN_SET);
        send(`CMD_TWO);
        if (fan_level != 2) $fatal(1, "Lamp lock must not affect fan parameters");

        repeat (3) send(`CMD_UNRECOGNIZED);
        if (!quiet_active) $fatal(1,"Reject backoff must be active before the recovery test");
        send(`CMD_FAN_SET);
        send(`CMD_ONE);
        if (!quiet_active || fan_level != 2) $fatal(1,"Compound speech must not bypass fixed quiet");
        ticks(5000);
        send(`CMD_FAN_SET);send(`CMD_ONE);
        if(quiet_active || fan_level!=1)$fatal(1,"Compound speech must resume after fixed quiet");
        // Failed recognition between prefix and number must preserve the original deadline.
        send(`CMD_FAN_SET);
        send(`CMD_UNRECOGNIZED);
        send(`CMD_TWO);
        if (fan_level != 2 || ui_status != `UI_OK) $fatal(1, "Retry after unknown lost parameter target");
        send(`CMD_FAN_SET);
        ticks(4999);
        send(`CMD_UNRECOGNIZED);
        ticks(1);
        send(`CMD_ONE);
        if (fan_level != 2) $fatal(1, "Unknown must not extend parameter deadline");

        // Reset to isolate brightness memory from the manual-lock tests above.
        @(negedge clk); rst = 1;
        @(negedge clk); rst = 0;
        send(`CMD_LIGHT_ON);
        if (light_level != 1) $fatal(1, "First opening must default to level one");
        send(`CMD_LIGHT_3);
        send(`CMD_LIGHT_OFF);
        send(`CMD_LIGHT_ON);
        if (light_level != 3) $fatal(1, "Opening must restore level three");
        send(`CMD_LIGHT_DOWN);
        send(`CMD_LIGHT_OFF);
        send(`CMD_LIGHT_ON);
        if (light_level != 2) $fatal(1, "Opening must restore adjusted level two");
        send(`CMD_LIGHT_OFF);
        send(`CMD_LIGHT_OFF);
        send(`CMD_LIGHT_ON);
        if (light_level != 2) $fatal(1, "Repeated off must not erase brightness memory");
        send(`CMD_LIGHT_SET);
        send(`CMD_ONE);
        send(`CMD_LIGHT_DOWN);
        send(`CMD_LIGHT_ON);
        if (light_level != 1) $fatal(1, "Dimming to off must retain last nonzero setting");
        $display("PASS: tb_panel_compound (exact levels, timeout, ambiguity, interruption, manual lock and 3-level PWM)");
        $finish;
    end
    initial #1_000_000 $fatal(1, "Compound test timed out");
endmodule
