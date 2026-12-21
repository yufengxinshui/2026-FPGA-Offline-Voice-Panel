`timescale 1ns/1ps
`include "panel_defs.svh"
// Dedicated D5 OP XOR frames on the existing ASR UART. No device commands.
module panel_rtc_voice #(parameter integer CLK_HZ=50_000_000,BAUD=115200, parameter bit VERIFIED_INPUT=0)(
 input wire clk,rst,rx,allowed,active,
 input wire verified_valid,input wire [7:0] verified_opcode,
 output reg edit_valid,edit_long,
 output reg [5:0] edit_cmd,
 output wire activity,
 output wire uart_byte_valid,uart_byte_error,
 output wire [7:0] uart_byte
);
 wire valid,error;wire [7:0] data;
 assign uart_byte_valid=valid;
 assign uart_byte_error=error;
 assign uart_byte=data;
 uart_rx_8n1 #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) receiver(
 .clk(clk),.rst(rst),.rx(rx),.data_valid(valid),.data(data),.frame_error(error));
 reg [1:0] parser;reg [7:0] opcode;
 reg [$clog2(CLK_HZ/100+1)-1:0] age;
 assign activity=edit_valid || edit_long;
 task automatic dispatch(input [7:0] op);
 begin
   if(op==1 && !active)edit_long<=1;
   else if((active && op>=2 && op<=13) || (op>=9 && op<=12))begin
    edit_valid<=1;
    case(op)
     2:edit_cmd<=`CMD_CANCEL;
     3:edit_cmd<=`CMD_LIGHT_UP;
     4:edit_cmd<=`CMD_LIGHT_DOWN;
     5:edit_cmd<=`CMD_FAN_UP;
     6:edit_cmd<=`CMD_FAN_DOWN;
     7:edit_cmd<=`CMD_SOCKET_TOGGLE;
     8:edit_cmd<=`CMD_LIGHT_OFF;
     9:edit_cmd<=`CMD_FAN_OFF;
     10:edit_cmd<=`CMD_SOCKET_OFF;
     11:edit_cmd<=`CMD_NORMAL;
     12:edit_cmd<=`CMD_SLEEP;
     13:edit_cmd<=`CMD_AWAY;
     default:edit_cmd<=`CMD_CANCEL;
    endcase
   end
 end
 endtask
 always @(posedge clk)begin
  if(rst)begin parser<=0;opcode<=0;age<=0;edit_valid<=0;edit_long<=0;edit_cmd<=0;end
  else begin
   edit_valid<=0;edit_long<=0;
   if(parser!=0)begin
    if(age==CLK_HZ/100)begin parser<=0;age<=0;end else age<=age+1'b1;
   end
   if(VERIFIED_INPUT)begin
    if(verified_valid && allowed)dispatch(verified_opcode);
   end else if(error)parser<=0;
   else if(valid)begin
    age<=0;
    case(parser)
     0:if(data==8'hD5)parser<=1;
     1:begin opcode<=data;parser<=2;end
     2:begin
      parser<=0;
      if(data==(8'hD5^opcode) && allowed)dispatch(opcode);
     end
     default:parser<=0;
    endcase
   end
  end
 end
endmodule
