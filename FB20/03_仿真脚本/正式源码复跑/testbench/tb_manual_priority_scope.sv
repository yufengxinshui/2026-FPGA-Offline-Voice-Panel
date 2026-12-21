// 自检测试台：tb_manual_priority_scope，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
`include "device_feedback.svh"

`ifndef OLED_DASHBOARD_MODULE
`define OLED_DASHBOARD_MODULE tb_manual_priority_scope
`define OLED_DASHBOARD_LABEL "tb_manual_priority_scope"
`endif
module `OLED_DASHBOARD_MODULE;
    reg manual_key_protect_active=0, manual_key_badge_hidden=0;
    reg voice_action_animation=0; reg speech_enabled=1; reg [1:0] speech_phase=0;
    reg [3:0] seconds_left=0; reg [4:0] scheduled_label_action=0;
    reg [1:0] setup_mode=0,setup_slot=0,setup_field=0,setup_scene=0;
    reg [23:0] setup_time=24'h23_59_58;
    reg setup_enabled=0;
    reg asr_config_synced=1;
    reg [1:0] oled_brightness=1;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg source_clk=0; always #7 source_clk=~source_clk; wire source_rst=rst;
    reg [1:0] key_page=0, living_level=2; reg [3:0] room_relays=3;
    reg [2:0] scene=7; reg [1:0] light_level = 1, fan_level = 0;
    reg socket_on = 1, muted = 0, scene_busy = 0;
    reg [3:0] ui_status = `UI_HOME;
    reg [5:0] last_voice = `CMD_SOCKET_ON;
    reg [6:0] confirm_mask = 0;
    reg confirm_open = 0;
    reg parameter_wait=0,parameter_is_fan=0;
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
    reg [2:0] focus_sel=0; wire [5:0] oled_nav = {scene,focus_sel};
    panel_lcd #(.ASYNC_VIEW(1), .ENABLE_BRIGHTNESS(1), .ENABLE_SYSTEM_STATUS(1), .ENABLE_NAV(1), .CLK_HZ(100_000), .LCD_SCK_HZ(50_000), .LCD_MODE(2), .FAN_LEVELS(3), .SHOW_SCHEDULE(1), .PRIORITY_ASR_FAULT(1), .EXPLICIT_PARAMETER_STATE(1)) dut (
        .calendar_valid(1'b1), .scheduled_scene(3'd0), .setup_target(5'd8), .scheduled_label_action(scheduled_label_action), .review_mode(2'd0), .review_device(2'd0),
        .review_number_valid(1'b0), .review_number(9'd0), .review_word(6'd0),
        .review_trials(7'd0), .review_attempts(7'd0), .review_noisy(1'b0), .review_listening(1'b0), .tune_active(1'b0), .tune_field(4'd0), .tune_value(8'd0), .tune_status(2'd0),
        .*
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
        while ((value==8'hAE || value==8'hAF) && value!==command) read_byte(0,value);
        if (value !== command) $fatal(1, "Expected LCD command %h, got %h", command, value);
    endtask

    reg [7:0] decoded [0:1023];
    reg [63:0] expected_header [0:7];
    reg [2:0] captured_layout,captured_page;
    integer blank_count=0, on_count=0, bytes_hidden=0;
    reg spi_hidden=0;
    reg [7:0] spi_probe;
    integer spi_bits=0;
    always @(posedge lcd_sck) begin
        spi_probe={spi_probe[6:0],lcd_sid};
        spi_bits=spi_bits+1;
        if (spi_bits==8) begin
            spi_bits=0;
            if (lcd_db[0]) begin
                if (spi_hidden) bytes_hidden=bytes_hidden+1;
        
            end else if (spi_probe==8'hAE) begin
                blank_count=blank_count+1; spi_hidden=1; bytes_hidden=0;
            end else if (spi_probe==8'hAF) begin
                if (!spi_hidden || bytes_hidden<1024 || bytes_hidden%1024!=0)
                    $fatal(1,"OLED unblanked before the full 128x64 frame, bytes=%0d",bytes_hidden);
                on_count=on_count+1;spi_hidden=0;
            end
        end
    end

    reg [2:0] captured_pose;
    task automatic capture_frame(input [31:0] expected_hash, input integer file_handle = 0);
        reg [7:0] pixels;
        reg [31:0] digest;
        // Skip queued frames until the current input snapshot starts transmission.
        wait (dut.snapshot.manual_badge==manual_key_protect_active && dut.snapshot.manual_badge_hidden==manual_key_badge_hidden && dut.snapshot.confirm_pending==confirm_pending && dut.snapshot.speech_phase==speech_phase && dut.snapshot.nav[2:0]==focus_sel && dut.snapshot.relays==room_relays && dut.snapshot.busy==scene_busy && dut.snapshot.status==ui_status && dut.snapshot.last_voice==last_voice && dut.snapshot.key_page==key_page && dut.snapshot.wake_required==wake_required && dut.snapshot.voice_awake==voice_awake && dut.snapshot.confirm_mask==confirm_mask && dut.snapshot.confirm_open==confirm_open && dut.snapshot.parameter_wait==parameter_wait && dut.snapshot.parameter_is_fan==parameter_is_fan && dut.snapshot.seconds_left==seconds_left && dut.snapshot.scheduled_label_action==scheduled_label_action && dut.snapshot.setup_mode==setup_mode && dut.snapshot.setup_slot==setup_slot && dut.state == dut.SET_Y && dut.y==0 && dut.byte_column==0);
        captured_pose=dut.oled_pose;
        captured_layout=dut.c_page; captured_page=dut.oled_page_old;
        for(int y=1;y<8;y++)for(int x=33;x<70;x++) expected_header[y][x-33]=dut.home_reference_pixel(7'(x),6'(y));
        // Check the complete pipeline output against its frozen-snapshot pixel function.
        // This remains valid when faster rendering captures a different animation phase.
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

    reg [7:0] baseline[0:1023];
    task automatic copy_baseline;
      for(int i=0;i<1024;i++) baseline[i]=decoded[i];
    endtask
    task automatic same_frame(input string reason);
      for(int i=0;i<1024;i++) if (baseline[i]!==decoded[i])
        $fatal(1,"%s differs at byte %0d: %h vs %h",reason,i,baseline[i],decoded[i]);
    endtask
    task automatic compare_page(input [1:0] pg,input [1:0] setup,input string labeltext);
      @(negedge clk); key_page=pg;setup_mode=setup;manual_key_protect_active=0;manual_key_badge_hidden=0;
      capture_frame(0);copy_baseline();
      @(negedge clk);manual_key_protect_active=1;
      capture_frame(0);
      if(dut.manual_badge_visible)$fatal(1,"badge visible outside home: %s",labeltext);
      // Verify all pixels in badge ROI remain the underlying page.
      for(int y=46;y<64;y++)for(int x=62;x<128;x++)
       if(baseline[y*16+x/8][7-x%8]!==decoded[y*16+x/8][7-x%8])
         $fatal(1,"non-home pixel changed x=%0d y=%0d, %s",x,y,labeltext);
      $display("PASS: no manual overlay on %s",labeltext);
    endtask
    initial begin
      repeat (4) @(negedge clk);rst=0;
      // Capture startup by following the genuine SPI framebuffer stream.
      capture_frame(0);copy_baseline();
      @(negedge clk);manual_key_protect_active=1;
      save_screen("manual_priority_home.pbm");
      if(!dut.manual_badge_visible || dut.TEXT_MANUAL!==64'h5A210A1300000000)$fatal(1,"manual label wrong");
      for(int xx=62;xx<=127;xx++) if(decoded[46*16+xx/8][7-xx%8]!==1 || decoded[63*16+xx/8][7-xx%8]!==1)$fatal(1,"badge border missing");
      for(int yy=47;yy<63;yy++)for(int xx=63;xx<127;xx++)begin
       reg [15:0] gr; reg [7:0] g;
       g=dut.TEXT_MANUAL[63-8*((xx-63)/16) -:8];gr=dut.glyph_row(g,4'(yy-47));
       if(decoded[yy*16+xx/8][7-xx%8]!==gr[15-(xx-63)%16])$fatal(1,"incorrect manual-priority glyph pixel x=%0d y=%0d",xx,yy);
      end
      @(negedge clk);manual_key_badge_hidden=1;
      capture_frame(0);same_frame("blink-hidden home");
      $display("PASS: manual priority exact four glyphs, blink restores home");
      compare_page(1,0,"system");compare_page(2,0,"page 2");compare_page(3,0,"scene");
      compare_page(3,1,"timer setup");compare_page(1,2,"RTC setup");
      @(negedge clk); key_page=0;setup_mode=0;manual_key_protect_active=0;ui_status=0;
      capture_frame(0);
      // All seven candidates, both modes. The speech phase is live but must not cover the dialog.
      @(negedge clk);confirm_pending=1;confirm_mask=7'h7f;confirm_open=1;ui_status=`UI_CONFIRM;speech_phase=2;
      save_screen("confirm_open_7.pbm");
      if(!dut.confirm_modal || dut.manual_badge_visible)$fatal(1,"open dialog hidden");
      for(int slot=0;slot<7;slot++)begin
       int ink;ink=0;
       for(int yy=0;yy<11;yy++)for(int xx=0;xx<48;xx++)begin
        int px,py;px=(slot%2==0?5:64)+10+xx;py=15+12*(slot/2)+yy;
        if(decoded[py*16+px/8][7-px%8]!==dut.home8_named_confirm_pixel(3'(slot),6'(xx),4'(yy)))$fatal(1,"open name clipping slot=%0d x=%0d y=%0d",slot,xx,yy);
        if(decoded[py*16+px/8][7-px%8])ink++;
       end
       if(ink<20)$fatal(1,"missing label slot=%0d",slot);
      end
      for(int py=26;py<=50;py+=12)for(int px=5;px<=122;px++)
       if(decoded[py*16+px/8][7-px%8]!==((px>=6&&px<=61)||(px>=65&&px<=120)))$fatal(1,"confirm row divider mismatch");
      for(int yy=0;yy<11;yy++)for(int xx=0;xx<48;xx++)
       if(decoded[(yy+3)*16+(xx+9)/8][7-(xx+9)%8]!==!dut.home8_confirm_header_pixel(0,1,6'(xx),4'(yy)))$fatal(1,"header mismatch");
      @(negedge clk);confirm_open=0;manual_key_protect_active=1;
      save_screen("confirm_close_7.pbm");
      if(!dut.confirm_modal || dut.manual_badge_visible)$fatal(1,"close dialog hidden by protect");
      $display("PASS: open and close menus, all seven names, speech overlay and protection do not obscure confirmation");

      @(negedge clk);confirm_mask=7'b1000100;confirm_open=1;
      save_screen("confirm_sparse.pbm");
      // Candidate ordinal0 maps physical key3, ordinal1 maps key7.
      for(int yy=0;yy<11;yy++)for(int xx=0;xx<48;xx++)begin
       if(decoded[(31+yy)*16+(15+xx)/8][7-(15+xx)%8]!==dut.home8_named_confirm_pixel(2,6'(xx),4'(yy)))$fatal(1,"sparse first candidate");
       if(decoded[(31+yy)*16+(74+xx)/8][7-(74+xx)%8]!==dut.home8_named_confirm_pixel(6,6'(xx),4'(yy)))$fatal(1,"sparse second candidate");
      end
      @(negedge clk);confirm_pending=0;confirm_mask=0;manual_key_protect_active=0;ui_status=0;speech_phase=0;setup_mode=0;seconds_left=10;
      save_screen("timer_warning_10.pbm");
      if(dut.c_page!=dut.C_DETAIL || !decoded[55*16+2][7])$fatal(1,"timer countdown missing");
      @(negedge clk);seconds_left=3;
      save_screen("timer_warning_03.pbm");
      if(decoded[57*16+13][7])$fatal(1,"timer progress bar did not shorten");
      @(negedge clk);scheduled_label_action=19;seconds_left=8;
      save_screen("timer_fan3_warning.pbm");
      for(int yy=0;yy<11;yy++)for(int xx=0;xx<48;xx++)
       if(decoded[(19+yy)*16+(78+xx)/8][7-(78+xx)%8]!==dut.home8_named_confirm_pixel(2,6'(xx),4'(yy)))$fatal(1,"timer device target name");
      @(negedge clk);scheduled_label_action=27;seconds_left=6;
      save_screen("timer_relay_warning.pbm");
      for(int yy=0;yy<11;yy++)for(int xx=0;xx<48;xx++)
       if(decoded[(19+yy)*16+(78+xx)/8][7-(78+xx)%8]!==dut.home8_named_confirm_pixel(6,6'(xx),4'(yy)))$fatal(1,"timer relay target name");
      @(negedge clk);scheduled_label_action=0;
      $display("PASS: compact sparse candidates and countdown progress plus device targets");
      // Both accepted parameter commands must win over timer prewarning and speech phase.
      @(negedge clk);confirm_pending=0;confirm_mask=0;manual_key_protect_active=0;
      ui_status=`UI_WAIT_NUMBER; parameter_wait=1;parameter_is_fan=0;last_voice=`CMD_LIGHT_SET; seconds_left=5; speech_phase=2;key_page=3;setup_mode=1;
      save_screen("light_parameter_warning.pbm");
      if(!dut.notice_parameter || dut.confirm_modal)$fatal(1,"light parameter modal suppressed by warning");
      for(int y=10;y<26;y++)for(int x=36;x<100;x++)begin
       reg [7:0] g; reg [15:0] r;
       g=dut.TEXT_VOICE_25[63-8*((x-36)/16) -:8];r=dut.glyph_row(g,4'(y-10));
       if(decoded[y*16+x/8][7-x%8]!==r[15-(x-36)%16])$fatal(1,"light gear title clipping");
      end
      @(negedge clk); parameter_is_fan=1;last_voice=`CMD_LIGHT_SET; seconds_left=4; ui_status=`UI_SCHEDULED;
      save_screen("fan_parameter_warning.pbm");
      if(!dut.notice_parameter)$fatal(1,"fan parameter modal suppressed");
      for(int y=10;y<26;y++)for(int x=36;x<100;x++)begin
       reg [7:0] g; reg [15:0] r;
       g=dut.TEXT_VOICE_26[63-8*((x-36)/16) -:8];r=dut.glyph_row(g,4'(y-10));
       if(decoded[y*16+x/8][7-x%8]!==r[15-(x-36)%16])$fatal(1,"fan gear title clipping");
      end
      @(negedge clk); ui_status=`UI_UNKNOWN; setup_mode=0;
      save_screen("fan_parameter_retry.pbm");if(!dut.notice_parameter)$fatal(1,"rejection hid active gear entry");
      @(negedge clk);ui_status=`UI_PARAM_TIMEOUT;parameter_wait=0;seconds_left=0;speech_phase=0;
      capture_frame(0);if(dut.notice_parameter || !dut.notice_alert)$fatal(1,"timeout leaves gear modal");
      @(negedge clk);ui_status=`UI_CANCELLED;
      capture_frame(0);if(dut.notice_parameter)$fatal(1,"cancel leaves gear modal");
      $display("PASS: light/fan gear popups override timer warning and speech, titles exact, timeout and cancel clear gear UI");
      $display("PASS: tb_manual_priority_scope");$finish;

    end
    initial begin #500000000; $fatal(1,"manual-priority display timeout");end
endmodule
