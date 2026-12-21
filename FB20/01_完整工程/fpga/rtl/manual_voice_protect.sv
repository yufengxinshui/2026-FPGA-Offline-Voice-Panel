`timescale 1ns/1ps
// Full interval from the last debounced physical-key event, not the next shared ms tick.
module manual_voice_protect #(parameter integer CLK_HZ=50_000_000, HOLD_MS=10000)(
 input wire clk,rst,key_event,
 output wire active,
 output wire badge_hidden
);
 localparam integer CYCLES=(CLK_HZ/1000 < 1) ? 1 : CLK_HZ/1000;
 reg [(CYCLES<=1 ? 1 : $clog2(CYCLES))-1:0] phase;
 reg [$clog2(HOLD_MS+1)-1:0] left_ms;
 assign active = !rst && (key_event || left_ms!=0);
 // Final 3 s: off/on every 500 ms; an incoming key immediately restores
 // solid visibility while restarting the original protection countdown.
 assign badge_hidden = active && !key_event &&
    (((left_ms <= 3000) && (left_ms > 2500)) ||
     ((left_ms <= 2000) && (left_ms > 1500)) ||
     ((left_ms <= 1000) && (left_ms > 500)));
 always @(posedge clk) begin
  if(rst)begin phase<=0;left_ms<=0;end
  else if(key_event)begin phase<=0;left_ms<=HOLD_MS;end
  else if(left_ms!=0)begin
   if(phase==CYCLES-1)begin phase<=0;left_ms<=left_ms-1'b1;end
   else phase<=phase+1'b1;
  end
 end
endmodule
