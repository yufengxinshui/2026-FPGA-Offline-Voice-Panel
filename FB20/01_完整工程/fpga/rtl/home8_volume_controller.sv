`timescale 1ns/1ps
// Absolute gain transactions. A lost response can only repeat the same target,
// never apply a relative step twice. All public state is read back from ASR.
module home8_volume_controller(
 input wire clk,rst,tick_ms,
 input wire web_valid, input wire [2:0] web_level,
 input wire voice_valid, voice_up, voice_inhibit,
 input wire reply_valid, input wire [7:0] reply_data,
 output wire tx_valid, input wire tx_ready, output wire [7:0] tx_data,
 output wire [2:0] reported_level, output wire volume_busy
);
 localparam [10:0] STALE=11'd1600;
 localparam [8:0] POLL=9'd500, RETRY=9'd120;
 reg [10:0] freshness;
 reg [8:0] poll_ms,retry_ms;
 reg [3:0] nonce;
 reg [2:0] level, target, queued_level;
 reg [1:0] attempts;
 reg pending, queued_web, queued_voice, queued_up, from_voice;
 wire fresh=freshness!=0;
 wire good_reply=reply_valid && pending && reply_data[7:4]==nonce &&
                 reply_data[3]==0 && reply_data[2:0]!=0;
 wire [2:0] step_up=level==7 ? 3'd7 : level+3'd1;
 wire [2:0] step_down=level==1 ? 3'd1 : level-3'd1;
 assign reported_level=fresh ? level : 0;
 assign volume_busy=(pending && target!=0) || queued_web;
 assign tx_valid=pending && retry_ms==0 && attempts<3 && !good_reply && !(from_voice && voice_inhibit);
 assign tx_data={nonce,from_voice,target};
 always @(posedge clk) begin
  if(rst)begin
   freshness<=0;poll_ms<=0;retry_ms<=0;nonce<=0;level<=0;target<=0;
   queued_level<=0;attempts<=0;pending<=0;queued_web<=0;queued_voice<=0;queued_up<=0;from_voice<=0;
  end else begin
   if(tick_ms)begin
    if(freshness!=0)freshness<=freshness-1'b1;
    if(poll_ms!=0)poll_ms<=poll_ms-1'b1;
    if(retry_ms!=0)retry_ms<=retry_ms-1'b1;
   end
   if(good_reply)begin
    level<=reply_data[2:0];freshness<=STALE;poll_ms<=POLL;pending<=0;
   end else if(pending && from_voice && voice_inhibit)begin
    pending<=0;
   end else if(tx_valid && tx_ready)begin
    attempts<=attempts+1'b1;retry_ms<=RETRY;
   end else if(pending && retry_ms==0 && attempts==3)begin
    pending<=0;poll_ms<=POLL;freshness<=0;queued_web<=0;
   end
   if(!pending)begin
    if(queued_web)begin
     queued_web<=0;
     if(fresh && queued_level!=level)begin
      nonce<=nonce+1'b1;target<=queued_level;attempts<=0;retry_ms<=0;pending<=1;from_voice<=0;
     end
    end else if(queued_voice && !web_valid && !voice_inhibit)begin
     queued_voice<=0;
     if(fresh && ((queued_up ? step_up : step_down)!=level))begin
      nonce<=nonce+1'b1;target<=queued_up ? step_up : step_down;
      attempts<=0;retry_ms<=0;pending<=1;from_voice<=1;
     end
    end else if(poll_ms==0)begin
     nonce<=nonce+1'b1;target<=0;attempts<=0;retry_ms<=0;pending<=1;from_voice<=0;
    end
   end
   // Queue an absolute request once while a query/adjustment is in flight.
   // A repeated POST with the same target cannot add another volume step.
   if(web_valid===1'b1 && fresh && web_level!=0)begin
     queued_web<=1;queued_level<=web_level;
   end
   if(voice_inhibit || web_valid===1'b1)queued_voice<=0;
   else if(voice_valid && fresh && !queued_web && !web_valid)begin
     queued_voice<=1;queued_up<=voice_up;
   end
  end
 end
endmodule
