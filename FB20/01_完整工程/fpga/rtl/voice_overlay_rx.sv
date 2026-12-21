
module voice_overlay_rx #(parameter integer STALE_MS=900)(
 input wire clk,rst,tick_ms,valid,err,
 input wire [7:0] octet,
 output reg [1:0] speech_phase
);
 reg [1:0] state,data;
 reg [2:0] gap;
 reg [$clog2(STALE_MS+1)-1:0] lease;
 always @(posedge clk) begin
  if(rst)begin state<=0;data<=0;gap<=0;lease<=0;speech_phase<=0;end
  else begin
   if(tick_ms)begin
    if(lease>0)lease<=lease-1'b1;
    if(lease==1)speech_phase<=0;
    if(gap>0)gap<=gap-1'b1;
    if(gap==1)state<=0;
   end
   if(err)state<=0;
   else if(valid)begin
     gap<=4;
     case((tick_ms && gap==1) ? 2'd0:state)
      0:if(octet==8'hE8)state<=1;
      1:if(octet<=2)begin data<=octet[1:0];state<=2;end
        else state<=octet==8'hE8 ? 1:0;
      2:if(octet==(8'hE8 ^ {6'd0,data}))begin speech_phase<=data;lease<=data==0?0:STALE_MS;state<=0;end
        else state<=octet==8'hE8 ? 1:0;
      default:state<=0;
     endcase
   end
  end
 end
endmodule
