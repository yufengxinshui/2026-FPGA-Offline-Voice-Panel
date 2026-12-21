module voice_action_overlay_gate #(parameter integer ANIMATION_MS=900)(
 input wire clk,rst,tick_ms,action_accepted,confirmation_key_accepted,
 input wire [1:0] speech_phase,
 output wire animation_on
);
 reg deferred_action;
 reg [$clog2(ANIMATION_MS+1)-1:0] remaining;
 always @(posedge clk) begin
  if(rst) begin deferred_action<=0;remaining<=0;end
  else begin
   if(tick_ms && remaining!=0)remaining<=remaining-1'b1;
   if(speech_phase!=0)remaining<=0;
   if((action_accepted && speech_phase==2) ||
      (confirmation_key_accepted && speech_phase!=0))deferred_action<=1;
   if(confirmation_key_accepted && speech_phase==0)remaining<=ANIMATION_MS;
   if(speech_phase==0 && deferred_action)begin
    deferred_action<=0;remaining<=ANIMATION_MS;
   end
  end
 end
 assign animation_on=speech_phase==0 && remaining!=0;
endmodule
