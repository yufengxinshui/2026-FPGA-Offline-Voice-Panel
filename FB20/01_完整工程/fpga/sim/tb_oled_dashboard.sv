// 自检测试台：tb_oled_dashboard，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
`include "device_feedback.svh"

`ifndef OLED_DASHBOARD_MODULE
`define OLED_DASHBOARD_MODULE tb_oled_dashboard
`define OLED_DASHBOARD_LABEL "tb_oled_dashboard"
`endif
module `OLED_DASHBOARD_MODULE;
    reg speech_enabled=1;
    reg asr_config_synced=1;
    reg [1:0] oled_brightness=1;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg source_clk=0; always #7 source_clk=~source_clk; wire source_rst=rst;
    reg [1:0] key_page=0, living_level=2; reg [3:0] room_relays=3;
    reg [2:0] scene=7; reg [1:0] light_level = 1, fan_level = 2;
    reg socket_on = 1, muted = 0, scene_busy = 0;
    reg [3:0] ui_status = `UI_HOME;
    reg [5:0] last_voice = `CMD_SOCKET_ON;
    reg [2:0] confirm_mask = 0;
    reg confirm_open = 0;
    reg confirm_pending = 0, quiet_active = 0, store_error = 0, time_valid = 1;
    reg voice_awake = 0; reg [2:0] store_reason=0;
    reg wake_required = 1;
    reg [23:0] time_bcd = 24'h12_34_56;
    reg [2:0] fan_feedback_status = `FB_UNAVAILABLE;
    reg [3:0] fan_feedback_reason = `FB_REASON_NONE;
    reg fan_rpm_valid = 0;
    reg [15:0] fan_rpm = 0;
    wire lcd_cs, lcd_sck, lcd_sid, lcd_rst_n;
    wire [7:0] lcd_db;
    reg [7:0] brightness_byte;
    time earliest_start = 0;

    // 保留 ST7920 回归；OLED 使用独立的引脚解码测试检查。
    wire [5:0] oled_nav = {scene,3'd0};
    wire [1:0] speech_phase=0;
    panel_lcd #(.ASYNC_VIEW(1), .ENABLE_BRIGHTNESS(1), .ENABLE_SYSTEM_STATUS(1), .CLK_HZ(100_000), .LCD_SCK_HZ(50_000), .LCD_MODE(2), .FAN_LEVELS(2)) dut (
        .calendar_valid(1'b0), .setup_mode(2'd0), .setup_slot(2'd0), .setup_field(2'd0),
        .setup_scene(2'd0), .scheduled_scene(2'd0), .setup_time(24'd0),
        .setup_enabled(1'b0), .seconds_left(4'd0), .review_mode(2'd0), .review_device(2'd0),
        .review_number_valid(1'b0), .review_number(9'd0), .review_word(6'd0),
        .review_trials(7'd0), .review_attempts(7'd0), .review_noisy(1'b0), .review_listening(1'b0), .tune_active(1'b0), .tune_field(4'd0), .tune_value(8'd0), .tune_status(2'd0),
        .parameter_wait(1'b0), .parameter_is_fan(1'b0), .*
    );

    task automatic read_byte(input bit expect_data, output [7:0] value);
        @(negedge lcd_cs);
        if (!lcd_rst_n || lcd_sck !== 0 || lcd_db[0] !== expect_data)
            $fatal(1, "OLED reset, DC or clock idle violation");
        for (integer i=7; i>=0; i--) begin
            @(posedge lcd_sck);
            if (lcd_cs || lcd_db[0] !== expect_data)
                $fatal(1, "OLED CS/DC changed during byte");
            value[i] = lcd_sid;
        end
        @(posedge lcd_cs);
        if (lcd_sck !== 0) $fatal(1, "OLED CS hold violation");
    endtask

    task automatic expect_command(input [7:0] command);
        reg [7:0] value;
        read_byte(0, value);
        if (value !== command) $fatal(1, "Expected LCD command %h, got %h", command, value);
    endtask

    reg [7:0] decoded [0:1023];
    task automatic capture_frame(input [31:0] expected_hash, input integer file_handle = 0);
        reg [7:0] pixels;
        reg [31:0] digest;
        // Skip queued frames until the current input snapshot starts transmission.
        wait (dut.snapshot.status==ui_status && dut.snapshot.last_voice==last_voice && dut.snapshot.key_page==key_page && dut.snapshot.wake_required==wake_required && dut.snapshot.voice_awake==voice_awake && dut.snapshot.confirm_mask==confirm_mask && dut.state == dut.SET_Y && dut.y==0 && dut.byte_column==0);
        // Check the complete pipeline output against its frozen-snapshot pixel function.
        // This remains valid when faster rendering captures a different animation phase.
        for (integer yy=0; yy<64; yy++)
            for (integer xx=0; xx<128; xx++)
                if (dut.ui_fb[yy*16+xx/8][7-xx%8] !== dut.c_pixel(7'(xx),6'(yy)))
                    $fatal(1,"Framebuffer pipeline mismatch x=%0d y=%0d",xx,yy);
        for (integer i=0; i<1024; i++) decoded[i]=0;
        for (integer page=0; page<8; page++) begin
            expect_command(8'hB0 | 8'(page));
            expect_command(8'h00);
            expect_command(8'h10);
            for (integer x=0; x<128; x++) begin
                read_byte(1, pixels);
                for (integer bit_id=0; bit_id<8; bit_id++)
                    decoded[(page*8+bit_id)*16+x/8][7-x%8]=pixels[bit_id];
            end
        end
        digest = 32'h811C9DC5;
        for (integer i=0; i<1024; i++) begin
            digest = (digest ^ {24'd0, decoded[i]}) * 32'h01000193;
            if (file_handle) $fwrite(file_handle, "%c", decoded[i]);
        end
        if (expected_hash!=0 && digest !== expected_hash)
            $fatal(1, "OLED decoded pixels differ: expected %h got %h", expected_hash, digest);
    endtask

    // Verify text using pixels decoded from the external SSD1309 SPI pins.
    task automatic check_line(input integer y0,input [63:0] chars,input integer cells,input integer first_cell = 0);
        reg [7:0] glyph; reg [15:0] expected,actual;
        for(integer cellno=first_cell;cellno<first_cell+cells;cellno++) begin
            glyph=chars[63-cellno*8 -:8];
            for(integer row=0;row<16;row++) begin
                expected=dut.glyph_row(glyph[7:0],row[3:0]);
                actual={decoded[(y0+row)*16+cellno*2],decoded[(y0+row)*16+cellno*2+1]};
                if(actual !== expected) $fatal(1,"OLED mismatch y=%0d cell=%0d row=%0d",y0,cellno,row);
            end
        end
    endtask
    task save_screen(input string filename);
        integer f;
        $display("CAPTURE %s time=%t",filename,$time);f=$fopen(filename,"wb");$fwrite(f,"P4\n128 64\n");capture_frame(0,f);$fclose(f);
    endtask
    integer image;
    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        expect_command(8'hAE);
        expect_command(8'hD5);
        expect_command(8'h80);
        expect_command(8'hA8);
        expect_command(8'h3F);
        expect_command(8'hD3);
        expect_command(8'h00);
        expect_command(8'h40);
        expect_command(8'h20);
        expect_command(8'h02);
        expect_command(8'hA1);
        expect_command(8'hC8);
        expect_command(8'hDA);
        expect_command(8'h12);
        expect_command(8'h81);
        expect_command(8'h7F);
        expect_command(8'hD9);
        expect_command(8'h22);
        expect_command(8'hDB);
        expect_command(8'h34);
        expect_command(8'hA4);
        expect_command(8'hA6);
        save_screen("dashboard_home.pbm");
        check_line(48,dut.last_command,8);
        for(integer c=0;c<8;c=c+1)
            for(integer yy=0;yy<7;yy=yy+1)
                for(integer xx=0;xx<5;xx=xx+1)
                    if(decoded[(yy+2)*16+(80+c*6+xx)/8][7-(80+c*6+xx)%8] !==
                       dut.tiny_pixel(8'("12:34:56" >> (8*(7-c))),3'(xx),3'(yy)))
                        $fatal(1,"HH:MM:SS cell %0d pixel mismatch",c);
        if(decoded[14*16+10][7]!==1'b1) $fatal(1,"relay tile border missing");
        expect_command(8'hAF);
        @(negedge clk);wake_required=0;voice_awake=1;
        save_screen("dashboard_always.pbm");
        @(negedge clk);wake_required=1;voice_awake=1;
        save_screen("dashboard_listen.pbm");
        @(negedge clk);key_page=1;
        save_screen("dashboard_controls.pbm");
        @(negedge clk);key_page=3;
        save_screen("dashboard_scenes.pbm");
        @(negedge clk);key_page=0;ui_status=`UI_OK;last_voice=6'd48;
        save_screen("dashboard_result.pbm");
        @(negedge clk);ui_status=`UI_WAIT_NUMBER;last_voice=`CMD_FAN_SET;
        save_screen("dashboard_parameter.pbm");check_line(48,dut.TEXT_WAIT_NUMBER,8);
        @(negedge clk);ui_status=`UI_OK;last_voice=`CMD_MUTE_TOGGLE;
        save_screen("dashboard_beeper.pbm");check_line(48,dut.last_command,8);
        @(negedge clk);ui_status=`UI_UNKNOWN;
        save_screen("dashboard_error.pbm");
        @(negedge clk);ui_status=`UI_CONFIRM;confirm_pending=1;confirm_mask=7;
        save_screen("dashboard_confirm.pbm");
        @(negedge clk);oled_brightness=3;
        wait(dut.state==dut.OLED_CONTRAST);
        read_byte(0,brightness_byte);if(brightness_byte!==8'h81)$fatal(1,"contrast command");
        read_byte(0,brightness_byte);if(brightness_byte!==8'hFF)$fatal(1,"contrast value");
        $display("PASS: %s (eight decoded SPI frames and contrast command)",`OLED_DASHBOARD_LABEL);$finish;
    end
    initial begin #120000000;$display("state=%d snapshot=%h now=%h",dut.state,dut.snapshot,dut.now_view);$fatal(1,"watchdog");end
endmodule

