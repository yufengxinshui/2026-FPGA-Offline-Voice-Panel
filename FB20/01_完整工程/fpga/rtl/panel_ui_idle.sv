`timescale 1ns/1ps
// Emits a cancel request at the ten-second idle boundary of an editor page.
// Repeat on later millisecond ticks only if an outstanding save defers cancellation.
module panel_ui_idle(input wire clk,rst,tick_ms,active,activity,output wire cancel);
 reg [13:0] idle_ms;
 assign cancel=active && !activity && tick_ms && idle_ms>=14'd9999;
 always @(posedge clk) begin
  if(rst || !active || activity)idle_ms<=0;
  else if(tick_ms && idle_ms<14'd10000)idle_ms<=idle_ms+1'b1;
 end
endmodule
