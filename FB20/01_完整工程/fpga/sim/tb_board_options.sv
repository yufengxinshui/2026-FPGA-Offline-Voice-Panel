// 自检测试台：tb_board_options，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "board_options.svh"

module tb_board_options;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    logic clk = 0, sys_rst_n = 0, key0_n = 1, ld_irq_n = 1, ld_sdo = 0, fan_tach = 0;
    logic [3:0] keypad_col_n = 4'b1001;
    wire [3:0] keypad_row;
    wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi, lcd_rst_n, lcd_cs, lcd_sck, lcd_sid;
    wire light_pwm, fan_pwm, relay_enable, buzzer_enable, debug_uart_tx;
`ifdef PANEL_CARRIER_STBY_PIN
    wire driver_stby;
`endif
    tri1 iic_scl, iic_sda;
`ifdef PANEL_RTC_SEPARATE_PINS
    tri1 rtc_scl, rtc_sda;
`endif
    wire oled_dc;
`ifdef PANEL_FAN_AUX_PIN
    wire fan_aux;
`endif
`ifdef PANEL_FAN_STBY_PIN
    wire fan_stby;
`endif
    // 正式 ASR-PRO 分支：与 build_davinci.tcl 的 0 2 3 0 0 1 参数一致。
    panel_davinci_top #(.FAN_FEEDBACK_ENABLE(0), .FAN_PULSES_PER_REV(2), .FAN_LEVELS(3),
        .ASRPRO_BACKEND(1), .ASR_TRUE_READBACK(1), .DYNAMIC_WAKE_VOCAB(0), .ENABLE_VOICE_PROMPTS(0)) dut (.*);
    always #10 clk = ~clk;

    task automatic check_outputs(input bit active);
        if (light_pwm !== (active == `PANEL_LIGHT_PWM_ACTIVE_HIGH) ||
            fan_pwm !== (active == `PANEL_LIGHT_PWM_ACTIVE_HIGH) ||
            ld_sck !== active || ld_cs_n !== active ||
            relay_enable !== (active == `PANEL_RELAY_ACTIVE_HIGH) ||
            buzzer_enable !== (active == `PANEL_BUZZER_ACTIVE_HIGH))
            $fatal(1, "Physical output polarity mismatch");
`ifdef PANEL_FAN_STBY_PIN
        if (fan_stby !== (active == `PANEL_RELAY_ACTIVE_HIGH))
            $fatal(1, "R3 relay polarity mismatch");
`endif
`ifdef PANEL_FAN_AUX_PIN
        if (fan_aux !== (active == `PANEL_RELAY_ACTIVE_HIGH))
            $fatal(1, "R2 relay polarity mismatch");
`endif
    endtask

    initial begin
        repeat (7) @(negedge clk);
        check_outputs(0);
`ifdef PANEL_CARRIER_STBY_PIN
        if (driver_stby !== 0) $fatal(1, "Shared driver must be off during reset");
`endif
        if (ld_rst_n !== 1'(!`PANEL_LD_RST_ACTIVE_LOW)) $fatal(1, "Active LD reset polarity");
        sys_rst_n = 1;
        repeat (7) @(negedge clk);
        force dut.light_active = 1;
        force dut.living_pwm = 1;
        force dut.living_level = 2'd1;
        force dut.room_relays = 4'b1111;
        force dut.fan_pwm_request = 1;
        force dut.relay_active = 1;
        force dut.buzzer_active = 1;
        force dut.fan_level = 2'd1;
        force dut.voice_reset_n = 1;
        force dut.keypad_row_drive_low = 4'b0010;
        #1;
        check_outputs(1);
        // R2、R3、R4 逐路拉高，防止因引脚互换而误过。
        force dut.room_relays = 4'b0010; #1;
        if ({ld_cs_n,fan_stby,fan_aux} !== 3'b001) $fatal(1,"R2 isolation");
        force dut.room_relays = 4'b0100; #1;
        if ({ld_cs_n,fan_stby,fan_aux} !== 3'b010) $fatal(1,"R3 isolation");
        force dut.room_relays = 4'b1000; #1;
        if ({ld_cs_n,fan_stby,fan_aux} !== 3'b100) $fatal(1,"R4 isolation");
        force dut.room_relays = 4'b0000; #1;
        if ({ld_cs_n,fan_stby,fan_aux} !== 3'b000) $fatal(1,"R2/R3/R4 idle");
        if (ld_sck !== 1 || fan_pwm !== 1) $fatal(1,"PWM should not depend on relays");
        force dut.living_pwm = 0; #1;
        if (fan_pwm !== 0 || ld_sck !== 1 || light_pwm !== 1) $fatal(1,"Living PWM isolation");
        force dut.fan_pwm_request = 0; #1;
        if (ld_sck !== 0 || light_pwm !== 1) $fatal(1,"Motor PWM isolation");
        force dut.fan_pwm_request = 1;
        force dut.living_level = 2'd0;
        if (ld_rst_n !== 1'(`PANEL_LD_RST_ACTIVE_LOW)) $fatal(1, "Inactive LD reset polarity");
        if (dut.controller.ld_irq_n !== 1'(`PANEL_LD_IRQ_ACTIVE_LOW)) $fatal(1, "IRQ normalizer");
        ld_irq_n = 0;
        #1;
        if (dut.controller.ld_irq_n !== 1'(!`PANEL_LD_IRQ_ACTIVE_LOW)) $fatal(1, "IRQ inverse");
        for (integer index = 0; index < 4; index++) begin
            if (keypad_row[(`PANEL_KEY_ROWS >> (2 * index)) & 3] !==
                (index == 1 ? 1'(!`PANEL_KEY_ACTIVE_LOW) : 1'bz))
                $fatal(1, "Row permutation/open output mismatch at %0d", index);
            if (dut.keypad_col_logic_n[index] !==
                (keypad_col_n[(`PANEL_KEY_COLS >> (2 * index)) & 3] == `PANEL_KEY_ACTIVE_LOW))
                $fatal(1, "Column permutation/polarity mismatch at %0d", index);
        end
`ifdef PANEL_CARRIER_STBY_PIN
        force dut.light_level = 2'd1;
        force dut.fan_level = 2'd0;
        force dut.light_active = 0;
        #1;
        if (driver_stby !== 1) $fatal(1, "Lamp-only operation or PWM low interval disabled shared bridge");
        force dut.light_level = 2'd0;
        force dut.fan_level = 2'd1;
        #1;
        if (driver_stby !== 0 || ld_sck !== 1) $fatal(1, "Motor-only must not enable lamp bridge");
        force dut.living_level = 2'd1;
        #1;
        if (driver_stby !== 1) $fatal(1,"Living light must enable shared bridge");
        force dut.living_level = 2'd0;
        force dut.fan_level = 2'd0;
        #1;
        if (driver_stby !== 0 || ld_sck !== 0) $fatal(1, "Inactive lamps and fan must disable outputs");
        force dut.light_level = 2'd1;
        sys_rst_n = 0;
        // 两个边沿均通过 reset_sync 的三拍同步，不能按旧设计假定异步拉低。
        repeat(2) @(posedge clk); #1;
        if(driver_stby !== 1) $fatal(1, "Unexpected early synchronous reset");
        @(posedge clk); #1;
        if (driver_stby !== 0) $fatal(1, "Third sampled reset must disable bridge");
        sys_rst_n = 1;
        repeat (2) @(posedge clk); #1;
        if (driver_stby !== 0) $fatal(1, "Unexpected early synchronous release");
        @(posedge clk); #1;
        if (driver_stby !== 1) $fatal(1, "Synchronized reset release did not restore bridge");
`endif
        $display("PASS: tb_board_options (ASR-PRO pins, independent PWM and relays, STBY, reset and keypad)");
        $finish;
    end
endmodule
