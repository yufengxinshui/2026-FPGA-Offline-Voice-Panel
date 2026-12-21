`timescale 1ns/1ps
// Idempotent C3 FLAGS XOR configuration, periodically refreshed after ASR reset.
module asr_control_tx #(parameter integer CLK_HZ=50000000, BAUD=115200)(
 input wire clk,rst,input wire [4:0] flags, input wire result_valid, input wire [3:0] result_data,
 input wire scene_valid,input wire [2:0] scene_id,
 input wire volume_valid, input wire [7:0] volume_data, output wire volume_ready, output reg tx,
 input wire ext_valid,input wire [63:0] ext_frame,output wire ext_ready
);
 localparam integer BIT_CYCLES=CLK_HZ/BAUD;
 localparam integer BW=$clog2(BIT_CYCLES+1), RW=$clog2(CLK_HZ/10+1);
 reg [BW-1:0] baud;
 reg [RW-1:0] refresh;
 reg [4:0] held;
 reg [2:0] octet;
 reg external_frame;reg [63:0] external_shift;
 reg [3:0] bit_index;
 reg [9:0] shift;
 reg active,sending;
 reg [7:0] header;
 reg [7:0] payload;
 reg [3:0] pending_data;
 reg pending;
 reg scene_pending;reg [2:0] pending_scene;
 wire [7:0] value=external_frame ? external_shift[63:56] : octet==0 ? header : octet==1 ? payload : header^payload;
 assign ext_ready=!active && flags==held && refresh!=0;
 assign volume_ready=ext_ready && !pending && !scene_pending && ext_valid!==1'b1;
 always @(posedge clk) begin
  if(rst)begin tx<=1;baud<=0;refresh<=0;held<=0;octet<=0;bit_index<=0;shift<=0;active<=0;sending<=0;header<=8'hC3;payload<=0;external_frame<=0;external_shift<=0;pending<=0;pending_data<=0;scene_pending<=0;pending_scene<=0;end
  else begin
   if(!active)begin
    external_frame<=0;
    if(flags!=held || refresh==0)begin
      held<=flags;header<=8'hC3;payload<={3'd0,flags};octet<=0;active<=1;refresh<=CLK_HZ/10;
    end else if(ext_valid===1'b1 && ext_ready)begin
      external_frame<=1;external_shift<=ext_frame;octet<=0;active<=1;
    end else if(pending)begin
      header<=8'hC5;payload<={4'd0,pending_data};octet<=0;active<=1;pending<=0;
    end else if(scene_pending)begin
      header<=8'hC8;payload<={5'd0,pending_scene};octet<=0;active<=1;scene_pending<=0;
    end else if(volume_valid===1'b1 && volume_ready)begin
      header<=8'hC6;payload<=volume_data;octet<=0;active<=1;
    end else refresh<=refresh-1'b1;
   end
   // One result can be pending while a configuration frame is in flight.
   if(result_valid===1'b1 && !flags[3])begin pending<=1;pending_data<=result_data;end
   if(flags[3])pending<=0;
   // This event comes from the scene commit (save_valid), never raw recognition.
   if(scene_valid===1'b1 && flags[2] && !flags[3])begin scene_pending<=1;pending_scene<=scene_id;end
   if(flags[3] || !flags[2])scene_pending<=0;
   if(active&&!sending)begin shift<={1'b1,value,1'b0};tx<=0;bit_index<=0;baud<=BIT_CYCLES-1;sending<=1;end
   else if(sending)begin
    if(baud!=0)baud<=baud-1'b1;
    else begin
     baud<=BIT_CYCLES-1;
     if(bit_index==9)begin tx<=1;sending<=0;if(octet==(external_frame?3'd7:3'd2))active<=0;else begin
       octet<=octet+1'b1;if(external_frame)external_shift<={external_shift[55:0],8'd0};end
     end
     else begin shift<={1'b1,shift[9:1]};tx<=shift[1];bit_index<=bit_index+1'b1;end
    end
   end
  end
 end
endmodule
