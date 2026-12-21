// 自检测试台：tb_panel_lcd，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
`include "device_feedback.svh"

module tb_panel_lcd;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg [1:0] scene = `SCENE_NORMAL, light_level = 1, fan_level = 2;
    reg socket_on = 1, muted = 0, scene_busy = 0;
    reg [3:0] ui_status = `UI_OK;
    reg [5:0] last_voice = `CMD_SOCKET_ON;
    reg [2:0] confirm_mask = 0;
    reg confirm_open = 0;
    reg wake_required = 1;
    reg confirm_pending = 0, quiet_active = 0, store_error = 0, time_valid = 1;
    reg voice_awake = 0;
    reg [23:0] time_bcd = 24'h12_34_56;
    reg [2:0] fan_feedback_status = `FB_UNAVAILABLE;
    reg [3:0] fan_feedback_reason = `FB_REASON_NONE;
    reg fan_rpm_valid = 0;
    reg [15:0] fan_rpm = 0;
    wire lcd_cs, lcd_sck, lcd_sid, lcd_rst_n;
    wire [7:0] lcd_db;
    time earliest_start = 0;

    // Independent pin monitor: do not gate observation on the decoder's CS.
    // ST7920 serial RS/CS must be HIGH on every clock edge, including falling edges.
    always @(lcd_sck) begin
        if (!rst && `PANEL_LCD_MODE != 1 && lcd_cs !== 1'b1)
            $fatal(1, "Independent CS polarity check: SCK changed while CS not HIGH");
    end
    always @(posedge clk) begin
        if (rst && `PANEL_LCD_MODE != 1) begin
            #1;
            if (lcd_cs !== 1'b0) $fatal(1, "Independent CS reset check: CS must be LOW");
        end
    end

    // 保留 ST7920 回归；OLED 使用独立的引脚解码测试检查。
    wire [5:0] oled_nav = {scene,3'd0};
    wire [1:0] speech_phase=0;
    panel_lcd #(.CLK_HZ(100_000), .LCD_SCK_HZ(50_000), .LCD_MODE(`PANEL_LCD_MODE == 1 ? 1 : 0), .FAN_LEVELS(2)) dut (
        .store_reason(3'd0), .source_clk(clk), .source_rst(rst), .room_relays({3'd0,socket_on}), .key_page(2'd0), .living_level(light_level),
        .calendar_valid(1'b0), .setup_mode(2'd0), .setup_slot(2'd0), .setup_field(2'd0),
        .setup_scene(2'd0), .scheduled_scene(2'd0), .setup_time(24'd0),
        .setup_enabled(1'b0), .seconds_left(4'd0), .review_mode(2'd0), .review_device(2'd0),
        .review_number_valid(1'b0), .review_number(9'd0), .review_word(6'd0),
        .review_trials(7'd0), .review_attempts(7'd0), .review_noisy(1'b0), .review_listening(1'b0), .tune_active(1'b0), .tune_field(4'd0), .tune_value(8'd0), .tune_status(2'd0),
        .parameter_wait(1'b0), .parameter_is_fan(1'b0), .*
    );

    task automatic read_byte(input bit expect_data, output [7:0] value);
        reg [23:0] packet;
        time rise;
        if (`PANEL_LCD_MODE == 1) begin
            @(posedge lcd_sck);
            if (!lcd_rst_n || lcd_sid || lcd_cs !== expect_data || $time < earliest_start)
                $fatal(1, "Invalid ST7920 parallel transaction");
            value = lcd_db;
            rise = $time;
            @(negedge lcd_sck);
            if ($time - rise < 20 || lcd_db !== value || lcd_cs !== expect_data)
                $fatal(1, "ST7920 parallel hold time");
        end else begin
        @(posedge lcd_cs);
        if (!lcd_rst_n || lcd_sck !== 1'b0 || $time < earliest_start)
            $fatal(1, "LCD reset, select polarity or instruction hold time violation");
        for (integer i = 23; i >= 0; i--) begin
            @(posedge lcd_sck);
            if (!lcd_cs) $fatal(1, "LCD select ended during a transfer");
            packet[i] = lcd_sid;
        end
        @(negedge lcd_cs);
        if (lcd_sck !== 1'b0 || packet[23:16] !== (expect_data ? 8'hFA : 8'hF8) ||
            packet[11:8] !== 4'd0 || packet[3:0] !== 4'd0)
            $fatal(1, "Bad ST7920 packet %h", packet);
        value = {packet[15:12], packet[7:4]};
        end
        // 受测模块用 10 周期模拟 100 微秒，用 250 周期模拟 2.5 毫秒清屏等待。
        earliest_start = $time + (!expect_data && value == 8'h01 ? 5000 : 200);
    endtask

    task automatic expect_command(input [7:0] command);
        reg [7:0] value;
        read_byte(0, value);
        if (value !== command) $fatal(1, "Expected LCD command %h, got %h", command, value);
    endtask

    task automatic capture_frame(input [31:0] expected_hash, input integer file_handle = 0);
        reg [7:0] pixels;
        reg [31:0] digest;
        // Skip queued frames until the current input snapshot starts transmission.
        wait (dut.snapshot == dut.now_view && dut.state == dut.SET_Y && dut.y==0 && dut.byte_column==0);
        digest = 32'h811C9DC5;
        for (integer y = 0; y < 64; y++) begin
            expect_command(8'h80 | 8'(y & 31));
            expect_command(y < 32 ? 8'h80 : 8'h88);
            for (integer col = 0; col < 16; col++) begin
                read_byte(1, pixels);
                digest = (digest ^ {24'd0, pixels}) * 32'h01000193;
                if (file_handle) $fwrite(file_handle, "%c", pixels);
            end
        end
        if (digest !== expected_hash)
            $fatal(1, "Graphics frame differs from expected %h (got %h)", expected_hash, digest);
    endtask

    integer image;
    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        expect_command(8'h30);
        expect_command(8'h30);
        expect_command(8'h08);
        expect_command(8'h01);
        expect_command(8'h06);
        expect_command(8'h0C);
        expect_command(8'h34);
        // 测试画面为普通场景、灯低档、风扇高档、插座开启、时间 12:34:56、执行成功。
        image = $fopen("lcd_home.pbm", "wb");
        if (!image) $fatal(1, "Could not save the decoded LCD home image");
        $fwrite(image, "P4\n128 64\n");
        capture_frame(32'h5c9b8d45, image);
        $fclose(image);
        expect_command(8'h36);

        repeat (4) @(negedge clk);
        ui_status = `UI_CONFIRM;
        last_voice = `CMD_CLOSE;
        confirm_pending = 1;
        confirm_mask = 3'b101;
        image = $fopen("lcd_confirm.pbm", "wb");
        if (!image) $fatal(1, "Could not save the decoded LCD image");
        $fwrite(image, "P4\n128 64\n");
        capture_frame(32'hd4b04854, image);
        $fclose(image);

        repeat (4) @(negedge clk);
        confirm_pending = 0;
        ui_status = `UI_VOICE_FAULT;
        time_valid = 0;
        image = $fopen("lcd_error.pbm", "wb");
        if (!image) $fatal(1, "Could not save the decoded LCD error image");
        $fwrite(image, "P4\n128 64\n");
        capture_frame(32'ha445fb93, image);
        $fclose(image);

        repeat (4) @(negedge clk);
        time_valid = 1;
        last_voice = `CMD_FAN_ON;
        ui_status = `UI_OK;
        fan_feedback_status = `FB_RUNNING;
        fan_rpm_valid = 1;
        fan_rpm = 16'd1234;
        capture_frame(32'h5c9b8d45);

        repeat (4) @(negedge clk);
        fan_feedback_status = `FB_FAULT;
        fan_feedback_reason = `FB_NO_START;
        fan_rpm_valid = 0;
        capture_frame(32'hd79cd759);

        repeat (4) @(negedge clk);
        fan_feedback_reason = `FB_LOST_MOTION;
        capture_frame(32'h1fe49687);

        repeat (4) @(negedge clk);
        fan_feedback_status = `FB_UNAVAILABLE;
        fan_feedback_reason = `FB_REASON_NONE;
        fan_rpm_valid = 0;
        ui_status = `UI_HOME;
        last_voice = 6'd0;
        voice_awake = 1;
        image = $fopen("lcd_wake.pbm", "wb");
        if (!image) $fatal(1, "Could not save the decoded LCD wake image");
        $fwrite(image, "P4\n128 64\n");
        capture_frame(32'h82cab01a, image);
        $fclose(image);
        $display("PASS: tb_panel_lcd (ST7920 frames, confirmation, RTC validity, fan RPM, faults and wake prompt)");
        $finish;
    end

    initial begin
        #25_000_000;
        $fatal(1, "LCD test timed out");
    end
endmodule
