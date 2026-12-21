`timescale 1ns/1ps
`include "panel_config.svh"
// Dedicated timer reminder. It does not change the user's daily mute state.
module panel_timer_alert #(
 parameter integer CLK_HZ=`PANEL_CLK_HZ,
 parameter integer SHORT_MS=`PANEL_BEEP_SHORT_MS,LONG_MS=`PANEL_BEEP_LONG_MS,
 parameter bit PASSIVE=`PANEL_BUZZER_PASSIVE,
 parameter integer TONE_HZ=`PANEL_TONE_HZ
)(input wire clk,rst,tick_ms,input wire [1:0] beep_request,
 output wire active,output wire buzzer_enable);
 localparam integer MW=$clog2((LONG_MS>SHORT_MS?LONG_MS:SHORT_MS)+1);
 localparam integer HALF=(CLK_HZ/(2*TONE_HZ)<1)?1:CLK_HZ/(2*TONE_HZ);
 localparam integer TW=HALF<2?1:$clog2(HALF);
 reg [MW-1:0] remaining;reg [TW-1:0] phase;reg tone;
 assign active=remaining!=0 && !rst;
 assign buzzer_enable=active && (PASSIVE?tone:1'b1);
 always @(posedge clk)begin
  if(rst)begin remaining<=0;phase<=0;tone<=0;end
  else begin
   if(beep_request!=0)remaining<=MW'(beep_request==3?LONG_MS:SHORT_MS);
   else if(tick_ms && remaining!=0)remaining<=remaining-1'b1;
   if(!active)begin phase<=0;tone<=0;end
   else if(phase==HALF-1)begin phase<=0;tone<=!tone;end
   else phase<=phase+1'b1;
  end
 end
endmodule
