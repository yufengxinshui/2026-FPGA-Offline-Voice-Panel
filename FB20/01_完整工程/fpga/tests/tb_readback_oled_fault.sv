`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_readback_oled_fault;
 reg clk=0,rst=1;
 always #5 clk=~clk;
 reg [3:0] status=`UI_HOME;
 reg [1:0] setup=2'd1;
 reg [3:0] seconds_left=4'd8;
 reg confirm=1,store_error=1;
 wire sck,cs;
 panel_lcd #(.ASYNC_VIEW(0),.LCD_MODE(2),.CLK_HZ(50000),.LCD_SCK_HZ(25000),
             .SHOW_SCHEDULE(1),.PRIORITY_ASR_FAULT(1)) dut(
   .clk(clk),.rst(rst),.source_clk(clk),.source_rst(rst),.ui_status(status),.setup_mode(setup),
   .seconds_left(seconds_left),.confirm_pending(confirm),.confirm_mask(7'd1),.store_error(store_error),.store_reason(3'd1),
   .tune_active(1'b0),.review_mode(2'd0),.speech_phase(2'd0),
   .wake_required(1'b1),.voice_awake(1'b0),.manual_key_protect_active(1'b0),.manual_key_badge_hidden(1'b0),
   .lcd_sck(sck),.lcd_cs(cs));
 initial begin
   repeat(8) @(negedge clk);rst=0;status=`UI_VOICE_FAULT;
   wait(dut.snapshot.status==`UI_VOICE_FAULT && dut.snapshot.setup_mode==1);#2;
   if(!dut.notice_modal || dut.confirm_modal)$fatal(1,"fault hidden by RTC setup / countdown / prior dialog");
   if(dut.oled_notice_reason(dut.snapshot)!==64'hA81D4E4800000000)$fatal(1,"wrong Chinese glyphs for fault");
   @(negedge clk);status=`UI_HOME;confirm=0;store_error=0;
   wait(dut.snapshot.status==`UI_HOME);#2;if(dut.asr_fault_notice)$fatal(1,"stale fault");
   $display("PASS confirmed priority OLED popup displays exact 识别异常 over RTC editor, countdown and stale confirmation");
   $finish;
 end
 initial begin #1000000000;$fatal(1,"watchdog");end
endmodule
