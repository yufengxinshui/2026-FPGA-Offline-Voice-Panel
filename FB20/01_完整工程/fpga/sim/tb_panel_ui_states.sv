// 自检测试台：tb_panel_ui_states，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
`include "device_feedback.svh"

module tb_panel_ui_states;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    integer frame_index=0;
    reg [31:0] expected_frames[0:34];
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg [1:0] setup_mode=0,review_mode=0;
    reg tune_active=0, calendar_ok=1, test_enabled=0;
    reg [3:0] seconds_left=0;

    reg [1:0] scene = `SCENE_NORMAL, light_level = 1, fan_level = 2;
    reg socket_on = 1, muted = 0, scene_busy = 0;
    reg [3:0] ui_status = `UI_OK;
    reg [5:0] last_voice = `CMD_SOCKET_ON;
    reg [2:0] confirm_mask = 0;
    reg confirm_open = 0;
    reg confirm_pending = 0, quiet_active = 0, store_error = 0, time_valid = 1;
    reg voice_awake = 0;
    reg wake_required = 1;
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
    panel_lcd #(.CLK_HZ(100_000), .LCD_SCK_HZ(50_000), .LCD_MODE(`PANEL_LCD_MODE == 1 ? 1 : 0), .FAN_LEVELS(2), .SHOW_SCHEDULE(1), .SHOW_REVIEW(1), .SHOW_TUNING(1)) dut (
        .store_reason(3'd0), .source_clk(clk), .source_rst(rst), .room_relays({3'd0,socket_on}), .key_page(2'd0), .living_level(light_level),
        .calendar_valid(calendar_ok), .setup_mode(setup_mode), .setup_slot(2'd0), .setup_field(2'd0),
        .setup_scene(2'd0), .scheduled_scene(2'd0), .setup_time(24'h23_59_40),
        .setup_enabled(1'b0), .seconds_left(seconds_left), .review_mode(review_mode), .review_device(2'd0),
        .review_number_valid(1'b1), .review_number(9'd123), .review_word(6'd0),
        .review_trials(7'd20), .review_attempts(7'd17), .review_noisy(1'b0), .review_listening(1'b0), .tune_active(tune_active), .tune_field(4'd6), .tune_value(8'd18), .tune_status(2'd0),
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

    task automatic capture_frame(input integer file_handle = 0);
        reg [7:0] pixels;
        reg [31:0] digest;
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
        $display("FRAME_HASH %h", digest);
        if (digest !== expected_frames[frame_index])
            $fatal(1, "Graphics frame differs from expected %h (got %h)", expected_frames[frame_index], digest);
        frame_index=frame_index+1;
    endtask

    initial begin
        expected_frames[0]=32'h5c9b8d45;
        expected_frames[1]=32'hd4b04854;
        expected_frames[2]=32'ha445fb93;
        expected_frames[3]=32'h5c9b8d45;
        expected_frames[4]=32'hd79cd759;
        expected_frames[5]=32'h1fe49687;
        expected_frames[6]=32'h82cab01a;
        expected_frames[7]=32'h5c9b8d45;
        expected_frames[8]=32'h5c9b8d45;
        expected_frames[9]=32'hafaf09b1;
        expected_frames[10]=32'hb32eb410;
        expected_frames[11]=32'h399d05a5;
        expected_frames[12]=32'h6af50027;
        expected_frames[13]=32'hef206714;
        expected_frames[14]=32'hdc71ad8c;
        expected_frames[15]=32'h3def3839;
        expected_frames[16]=32'hb4164602;
        expected_frames[17]=32'he3972a78;
        expected_frames[18]=32'h691e704a;
        expected_frames[19]=32'h31dcff58;
        expected_frames[20]=32'h5e363ac8;
        expected_frames[21]=32'h54dc5682;
        expected_frames[22]=32'hdf341ea5;
        expected_frames[23]=32'h9a7f1fc6;
        expected_frames[24]=32'hef18c3b7;
        expected_frames[25]=32'hd2ae0ba0;
        expected_frames[26]=32'h411a46fc;
        expected_frames[27]=32'h5969871d;
        expected_frames[28]=32'h9a2f4029;
        expected_frames[29]=32'h4120995e;
        expected_frames[30]=32'h531a4cac;
        expected_frames[31]=32'hd79cd759;
        expected_frames[32]=32'h4120995e;
        expected_frames[33]=32'h872a86a9;
        expected_frames[34]=32'h5c9b8d45;
    end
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
        capture_frame(image);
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
        capture_frame(image);
        $fclose(image);

        repeat (4) @(negedge clk);
        confirm_pending = 0;
        ui_status = `UI_VOICE_FAULT;
        time_valid = 0;
        image = $fopen("lcd_error.pbm", "wb");
        if (!image) $fatal(1, "Could not save the decoded LCD error image");
        $fwrite(image, "P4\n128 64\n");
        capture_frame(image);
        $fclose(image);

        repeat (4) @(negedge clk);
        time_valid = 1;
        last_voice = `CMD_FAN_ON;
        ui_status = `UI_OK;
        fan_feedback_status = `FB_RUNNING;
        fan_rpm_valid = 1;
        fan_rpm = 16'd1234;
        capture_frame();

        repeat (4) @(negedge clk);
        fan_feedback_status = `FB_FAULT;
        fan_feedback_reason = `FB_NO_START;
        fan_rpm_valid = 0;
        capture_frame();

        repeat (4) @(negedge clk);
        fan_feedback_reason = `FB_LOST_MOTION;
        capture_frame();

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
        capture_frame(image);
        $fclose(image);
        voice_awake=0; fan_feedback_status=`FB_UNAVAILABLE;
        for (integer st=0; st<14; st++) begin
            repeat(4) @(negedge clk); ui_status=4'(st); quiet_active=(st==5); confirm_mask=7;
            image=$fopen($sformatf("state_%02d.pbm",st),"wb");
            $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        end
        quiet_active=0; ui_status=`UI_HOME;
        for(integer pg=1;pg<=3;pg++) begin
            repeat(4) @(negedge clk); setup_mode=2'(pg);
            image=$fopen($sformatf("setup_%0d.pbm",pg),"wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        end
        setup_mode=0;
        for(integer pg=1;pg<=2;pg++) begin
            repeat(4) @(negedge clk); review_mode=2'(pg);
            image=$fopen($sformatf("review_%0d.pbm",pg),"wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        end
        review_mode=0; repeat(4) @(negedge clk); tune_active=1;
        image=$fopen("tuning.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        tune_active=0;
        repeat(4) @(negedge clk); seconds_left=10;
        image=$fopen("countdown.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        seconds_left=0; repeat(4) @(negedge clk); calendar_ok=0;
        image=$fopen("calendar_error.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        calendar_ok=1; repeat(4) @(negedge clk); store_error=1;
        image=$fopen("storage_error.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        store_error=0; repeat(4) @(negedge clk); ui_status=`UI_CONFIRM; confirm_mask=2; confirm_open=1;
        image=$fopen("confirm_single_open.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        // Calendar warnings must not hide motor or storage failure reasons.
        repeat(4) @(negedge clk); ui_status=`UI_HOME; calendar_ok=0;
        fan_feedback_status=`FB_FAULT; fan_feedback_reason=`FB_NO_START;
        image=$fopen("fan_calendar_error.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        repeat(4) @(negedge clk); fan_feedback_status=`FB_UNAVAILABLE; store_error=1;
        image=$fopen("storage_calendar_error.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        store_error=0; calendar_ok=1; fan_feedback_status=`FB_UNAVAILABLE;
        repeat(4) @(negedge clk); ui_status=`UI_OK; last_voice=`CMD_LIGHT_ON; voice_awake=1;
        image=$fopen("awake_after_success.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        repeat(4) @(negedge clk); voice_awake=0;
        image=$fopen("standby_after_success.pbm","wb"); $fwrite(image,"P4\n128 64\n"); capture_frame(image); $fclose(image);
        if(frame_index != 35) $fatal(1,"Expected 35 reviewed frames");
        $display("PASS: tb_panel_ui_states (ST7920 frames, confirmation, RTC validity, fan RPM, faults and wake prompt)");
        $finish;
    end

    initial begin
        #120_000_000;
        $fatal(1, "LCD test timed out");
    end
endmodule
