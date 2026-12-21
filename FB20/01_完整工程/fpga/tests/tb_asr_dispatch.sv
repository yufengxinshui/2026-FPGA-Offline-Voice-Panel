`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_asr_dispatch;
 localparam integer HZ=1152000;
 reg clk=0,rst=1,rtc_rx=1,healthy=1,inhibit=0;
 always #5 clk=~clk;
 reg wire_valid=0;reg [7:0] wire_byte=0;reg verified=0,verified_rtc=0;
 reg [6:0] cmd=6;reg [7:0] op=9;
 wire pending,rq_ready,rsp_valid,rsp_ok,config_valid,volume_valid;
 wire [3:0] flags;wire [7:0] vol;wire [15:0] rsp;wire [6:0] rsp_cmd;
 reg rq=0;reg [1:0] operation=0;
 wire e_valid,e_long;wire [5:0] e_cmd;
 uart_voice_adapter #(.CLK_HZ(HZ),.INIT_MS(1),.VERIFIED_INPUT(1)) regular(
  .clk(clk),.chip_reset(rst),.tick_ms(1'b1),.uart_rx(1'b1),
  .voice_inhibit(inhibit),.module_rst_n(),.wire_valid(wire_valid),.wire_error(1'b0),.wire_byte(wire_byte),
  .asr_link_healthy(healthy),.asr_verified_valid(verified),.asr_verified_cmd(cmd),
  .req_valid(rq),.req_ready(rq_ready),.req_op(operation),.rsp_valid(rsp_valid),.rsp_ok(rsp_ok),
  .rsp_result(rsp),.rsp_cmd(rsp_cmd),.result_pending(pending),.config_valid(config_valid),.config_flags(flags),
  .volume_reply_valid(volume_valid),.volume_reply_data(vol),.voice_diag());
 panel_rtc_voice #(.CLK_HZ(HZ),.VERIFIED_INPUT(1)) rtc(
  .clk(clk),.rst(rst),.rx(rtc_rx),.allowed(healthy&&!inhibit),.active(1'b0),
  .verified_valid(verified_rtc),.verified_opcode(op),.edit_valid(e_valid),.edit_long(e_long),.edit_cmd(e_cmd),
  .activity(),.uart_byte_valid(),.uart_byte_error(),.uart_byte());
 integer voices=0,rtc_actions=0,config_count=0,volume_count=0;
 always @(posedge clk)begin
  if(e_valid||e_long)rtc_actions<=rtc_actions+1;
  if(config_valid)config_count<=config_count+1;
  if(volume_valid)volume_count<=volume_count+1;
  if(rsp_valid && rsp_ok && operation==2)voices<=voices+1;
 end
 task legacy(input [7:0] h,d);
  @(negedge clk);wire_valid=1;wire_byte=h;
  @(negedge clk);wire_byte=d;@(negedge clk);wire_byte=h^d;@(negedge clk);wire_valid=0;
  repeat(5)@(negedge clk);
 endtask
 task rtc_byte(input [7:0] d);
  @(negedge clk);rtc_rx=0;repeat(10)@(negedge clk);
  for(integer i=0;i<8;i++)begin rtc_rx=d[i];repeat(10)@(negedge clk);end
  rtc_rx=1;repeat(10)@(negedge clk);
 endtask
 task direct_rtc;@(negedge clk);verified_rtc=1;@(negedge clk);verified_rtc=0;repeat(3)@(negedge clk);endtask
 task direct_voice;@(negedge clk);verified=1;@(negedge clk);verified=0;repeat(3)@(negedge clk);endtask
 task release_voice;
  @(negedge clk);operation=2;rq=1;
  @(negedge clk);rq=0;repeat(3)@(negedge clk);
 endtask
 initial begin
  repeat(8)@(negedge clk);rst=0;
  legacy(8'hA5,6);legacy(8'hA5,71);legacy(8'hA5,64);
  if(pending)$fatal(1,"unverified device/volume/confirm command accepted");
  rtc_byte(8'hD5);rtc_byte(9);rtc_byte(8'hDC);repeat(40)@(negedge clk);
  if(rtc_actions!=0)$fatal(1,"raw D5 bypassed verifier");
  direct_voice();if(!pending)$fatal(1,"verified regular command discarded");release_voice();
  direct_rtc();if(rtc_actions!=1 || e_cmd!=`CMD_FAN_OFF)$fatal(1,"verified D5 dispatch failed");
  legacy(8'hA5,1);legacy(8'hA5,18);
  if(pending)$fatal(1,"A5 wake/reject bypassed verified path");
  cmd=1;direct_voice();if(!pending)$fatal(1,"verified wake not delivered");release_voice();
  cmd=18;direct_voice();if(!pending)$fatal(1,"verified reject not delivered");release_voice();
  cmd=6;
  if(voices!=3)$fatal(1,"duplicate voice release");
  healthy=0;
  direct_voice();direct_rtc();legacy(8'hA5,1);legacy(8'hA5,18);
  if(pending || rtc_actions!=1)$fatal(1,"fault gate accepted voice");
  legacy(8'hC4,3);legacy(8'hC7,8'h45);
  if(config_count!=1||volume_count!=1||flags!=3||vol!=8'h45)$fatal(1,"fault gate blocked link config/volume health");
  healthy=1;inhibit=1;direct_voice();direct_rtc();
  if(pending||rtc_actions!=1)$fatal(1,"manual guard bypass");
  inhibit=0;direct_voice();if(!pending)$fatal(1,"pre-inhibit committed transaction missing");
  inhibit=1;repeat(3)@(negedge clk);
  if(!pending || !rq_ready)$fatal(1,"manual guard would stall release and spuriously reset chip");
  release_voice();if(pending)$fatal(1,"inhibited local transaction failed to drain");
  $display("PASS secure dispatch A5/D5 bypass closed, C4/C7 alive, verified-only wake/reject, verified routes and manual/quiet gates");
  $finish;
 end
 initial begin #500000;$fatal(1,"watchdog");end
endmodule
