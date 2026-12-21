`timescale 1ns/1ps
// UART snapshot: 9 legacy + 21 RTC fields and a 7F end frame.
// Atomic RTC request: D6 ID OP SLOT BCD_H BCD_M BCD_S CONFIG XOR.
// A complete immutable snapshot is emitted every 200ms; no optimistic execution ACK.
module home_web_bridge #(parameter integer CLK_HZ=50_000_000, BAUD=115200)(
 input wire clk,rst,rx, output reg tx,
 output reg cmd_valid, output reg [5:0] cmd,
 output reg volume_valid, output reg [2:0] volume_level,
 input wire [2:0] asr_volume_level, input wire asr_volume_busy,
 input wire [3:0] relays, input wire [1:0] bedroom,living,fan,
 input wire [2:0] scene, input wire [3:0] ui_status,
 input wire busy,store_error,
 input wire wake_required,voice_awake, speech_enabled,muted,asr_config_synced,
 input wire [1:0] oled_brightness,
 input wire [23:0] time_bcd,
 input wire time_valid,calendar_valid,
 input wire [23:0] calendar_date,
 input wire [56:0] timer_table,
 input wire timer_ext_ready,
 input wire [3:0] seconds_left,
 input wire rtc_editor_busy,
 input wire [1:0] setup_mode,setup_slot,setup_field,setup_scene,
 input wire setup_enabled,
 input wire [23:0] setup_time,
 input wire [7:0] rtc_result_id,
 input wire [2:0] rtc_result,
 output reg remote_rtc_valid,
 output reg [7:0] remote_id,remote_op,remote_slot,remote_hour,remote_minute,remote_second,remote_config,
 output reg [31:0] remote_date
);
`include "home8_timer_actions.svh"
 wire valid,err; wire [7:0] data;
 uart_rx_8n1 #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) receiver(
 .clk(clk),.rst(rst),.rx(rx),.data_valid(valid),.data(data),.frame_error(err));
 reg [4:0] parser;reg [7:0] received,checksum;
 reg [31:0] age;
 always @(posedge clk) begin
  if(rst) begin
   parser<=0;received<=0;cmd_valid<=0;volume_valid<=0;volume_level<=0;cmd<=0;age<=0;checksum<=0;
   remote_rtc_valid<=0;remote_id<=0;remote_op<=0;remote_slot<=0;
   remote_hour<=0;remote_minute<=0;remote_second<=0;remote_config<=0;remote_date<=0;
  end else begin
   cmd_valid<=0;remote_rtc_valid<=0;volume_valid<=0;
   if(parser!=0)begin
    if(age>=CLK_HZ/100)begin parser<=0;age<=0;end else age<=age+1;
   end
   if(err)parser<=0;
   else if(valid)begin
    age<=0;
    case(parser)
     0:if(data==8'hA5)parser<=1;else if(data==8'hD6)begin parser<=3;checksum<=8'hD6;end else if(data==8'hD7)parser<=11;
       else if(data==8'hD8)begin parser<=13;checksum<=8'hD8;end
     1:if(data!=8'hA5)begin received<=data;parser<=2;end
     2:begin
      parser<=data==8'hA5 ? 1:0;
      if(data==(8'hA5^received) && received>=2 && received<=63 && received!=18 && received!=19)begin
       cmd<=received[5:0];cmd_valid<=1;parser<=0;
      end
     end
     3,4,5,6,7,8,9:begin
      checksum<=checksum^data;parser<=parser+1'b1;
      case(parser)
       3:remote_id<=data;4:remote_op<=data==4 ? 8'hFF : data;5:remote_slot<=data;
       6:remote_hour<=data;7:remote_minute<=data;8:remote_second<=data;9:remote_config<=data;
       default:;
      endcase
     end
     10:begin if(data==checksum)remote_rtc_valid<=1;parser<=0;end
     11:begin received<=data;parser<=12;end
     12:begin
      if(data==(8'hD7^received) && received>=1 && received<=7)begin volume_level<=received[2:0];volume_valid<=1;end
      parser<=0;
     end
     // D8 ID YY MM DD weekday HH MM SS XOR.
     13,14,15,16,17,18,19,20:begin
      checksum<=checksum^data;parser<=parser+1'b1;
      case(parser)
       13:remote_id<=data;14:remote_date[31:24]<=data;15:remote_date[23:16]<=data;
       16:remote_date[15:8]<=data;17:remote_date[7:0]<=data;
       18:remote_hour<=data;19:remote_minute<=data;20:remote_second<=data;
       default:;
      endcase
     end
     21:begin
      if(data==checksum)begin remote_op<=4;remote_slot<=0;remote_config<=0;remote_rtc_valid<=1;end
      parser<=0;
     end
     default:parser<=0;
    endcase
   end
  end
 end
 localparam integer BIT_CYCLES=CLK_HZ/BAUD;
 reg [31:0] refresh,baud_count;
 wire [186:0] live_state={calendar_date,timer_ext_ready,asr_volume_busy,asr_volume_level,setup_mode,setup_slot,setup_field,setup_scene,setup_enabled,setup_time,time_bcd,time_valid,calendar_valid,timer_table,seconds_left,rtc_editor_busy,rtc_result_id,rtc_result,relays,bedroom,living,fan,scene,ui_status,busy,store_error,wake_required,voice_awake,speech_enabled,muted,oled_brightness,asr_config_synced};
 reg [186:0] sent_state;
 reg [5:0] field;reg [3:0] bit_count;
 reg [1:0] octet;
 reg sending,active;
 reg [9:0] shift;
 reg [7:0] values[0:37];
 reg [7:0] seq;
 wire [7:0] field_id=field==37 ? 8'h7F :
                                field>=33 ? 8'h28+{2'd0,field}-8'd33 :
                                field==32 ? 8'h27 :
                                field==30 ? 8'h25 : field==31 ? 8'h26 :
                                field<9 ? {2'd0,field}+1'b1 : 8'h10+{2'd0,field}-8'd9;
 wire [7:0] next_byte=octet==0 ? 8'h5A : octet==1 ? field_id : octet==2 ? values[field] : 8'h5A^field_id^values[field];
 always @(posedge clk) begin
  if(rst) begin tx<=1;refresh<=0;baud_count<=0;field<=0;octet<=0;bit_count<=0;sending<=0;active<=0;shift<=10'h3FF;seq<=0;sent_state<=0;end
  else begin
   if(!active) begin
    if(refresh==0 || live_state!=sent_state) begin
     sent_state<=live_state;
     values[0]<={4'd0,relays};values[1]<={6'd0,bedroom};values[2]<={6'd0,living};
     values[3]<={6'd0,fan};values[4]<={5'd0,scene};values[5]<={4'd0,ui_status};
     values[6]<={7'd0,busy};values[7]<={7'd0,store_error};values[8]<=seq;
     values[30]<={5'd0,asr_volume_level};values[31]<={7'd0,asr_volume_busy};
     values[32]<={7'd0,timer_ext_ready};values[33]<=8'd1;
     values[34]<=calendar_date[23:16];values[35]<={1'b0,calendar_date[14:8]};values[36]<=calendar_date[7:0];
     values[37]<={1'b0,asr_config_synced,oled_brightness,muted,speech_enabled,voice_awake,wake_required};
     values[9]<=time_bcd[23:16];values[10]<=time_bcd[15:8];values[11]<=time_bcd[7:0];
     values[12]<={5'd0,rtc_editor_busy,calendar_valid,time_valid};
     for(integer i=0;i<3;i++)begin
      values[13+3*i]<={2'b0,timer_table[19*i+8 +: 6]};
      values[14+3*i]<={1'b0,timer_table[19*i +: 7]};
      values[15+3*i]<={2'b0,home8_timer_action(timer_table[19*i +:19]),timer_table[19*i+18]};
     end
     values[22]<={4'd0,seconds_left};values[23]<=rtc_result_id;values[24]<={5'd0,rtc_result};
     values[25]<={2'd0,setup_mode,setup_slot,setup_field};
     values[26]<=setup_time[23:16];values[27]<=setup_time[15:8];values[28]<=setup_time[7:0];
     values[29]<={5'd0,setup_scene,setup_enabled};
     seq<=seq+1'b1;active<=1;field<=0;octet<=0;refresh<=CLK_HZ/5;
    end else refresh<=refresh-1;
   end
   if(active && !sending) begin
    shift<={1'b1,next_byte,1'b0};tx<=0;bit_count<=0;baud_count<=BIT_CYCLES-1;sending<=1;
   end else if(sending) begin
    if(baud_count!=0) baud_count<=baud_count-1;
    else begin
     baud_count<=BIT_CYCLES-1;
     if(bit_count==9) begin
      tx<=1;sending<=0;
      if(octet==3) begin octet<=0;if(field==37) active<=0;else field<=field+1'b1;end
      else octet<=octet+1'b1;
     end else begin shift<={1'b1,shift[9:1]};tx<=shift[1];bit_count<=bit_count+1'b1;end
    end
   end
  end
 end
endmodule

