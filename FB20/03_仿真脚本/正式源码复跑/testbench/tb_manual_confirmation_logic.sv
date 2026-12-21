`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_manual_confirmation_logic;
 reg clk=0; always #5 clk=!clk;
 reg rst=1,key_valid=0,key_is_web=0,voice_valid=0;
 reg [5:0] key_cmd=0;reg [6:0] voice_cmd=0;
 wire [1:0] light_level,fan_level;
 wire [3:0] ui_status;
 wire socket_on,scene_busy,quiet_active,confirm_pending;
 wire [6:0] confirm_mask;
 wire parameter_wait,parameter_is_fan;
 reg [2:0] scheduled_devices=0;
 panel_core #(.CYCLES_PER_MS(1),.FAN_LEVELS(3),.ALLOW_NUMBER_SELECTION(0),.ENABLE_SCHEDULE(1)) dut (
 .clk(clk),.rst(rst),.tick_ms(1'b1),.key_valid(key_valid),.key_is_web(key_is_web),.voice_valid(voice_valid),
 .key_cmd(key_cmd),.voice_cmd(voice_cmd),.voice_wake_notice(1'b0),
 .restore_valid(1'b0),.restore_scene(3'd0),.scene_profiles(88'd0),.scheduled_valid(1'b0),.scheduled_scene(2'd0),
 .light_level(light_level),.fan_level(fan_level),.socket_on(socket_on),.scene_busy(scene_busy),.quiet_active(quiet_active),.ui_status(ui_status),
 .confirm_pending(confirm_pending),.confirm_mask(confirm_mask),.parameter_wait(parameter_wait),.parameter_is_fan(parameter_is_fan),.scheduled_devices(scheduled_devices),.scheduled_device_cmds(18'd35));
 task send(input int src,input [6:0] c);begin
  @(negedge clk);key_valid=src!=0;key_is_web=src==1;voice_valid=src==0;key_cmd=c;voice_cmd=c;
  @(negedge clk);key_valid=0;key_is_web=0;voice_valid=0;
 end endtask
 task reset;begin @(negedge clk);rst=1;repeat(2)@(negedge clk);rst=0;end endtask
 initial begin
   reset();
   send(2,`CMD_LIGHT_2);send(1,`CMD_LIGHT_OFF);
   if(light_level!=2 || ui_status!=`UI_MANUAL)$fatal(1,"web overwrote keyboard");
   send(0,`CMD_LIGHT_OFF);if(light_level!=2 || ui_status!=`UI_MANUAL)$fatal(1,"voice overwrote keyboard");
   send(1,`CMD_FAN_2);if(fan_level!=2)$fatal(1,"different device locked");
   send(0,`CMD_FAN_OFF);if(fan_level!=2 || ui_status!=`UI_MANUAL)$fatal(1,"voice overwrote web");
   send(2,`CMD_FAN_1);if(fan_level!=1)$fatal(1,"physical key did not override web");
   send(0,`CMD_AWAY);if(scene_busy || ui_status!=`UI_MANUAL)$fatal(1,"scene overwrote locked device");
   repeat(9985)@(negedge clk);
   if(dut.lock_ms[1]==0)$fatal(1,"keyboard lock released early");
   repeat(20)@(negedge clk);
   send(1,`CMD_FAN_OFF);if(fan_level!=0)$fatal(1,"keyboard lock did not expire");
   reset();send(0,`CMD_AWAY);if(!scene_busy)$fatal(1,"scene didn't start");
   send(2,`CMD_LIGHT_2);if(scene_busy || light_level!=2)$fatal(1,"keyboard couldn't interrupt pending lower priority scene");
   repeat(405)@(negedge clk);if(light_level!=2 || scene_busy)$fatal(1,"preempted scene returned");
   reset();send(0,`CMD_LIGHT_ON);send(0,`CMD_CLOSE);
   if(!confirm_pending || light_level==0)$fatal(1,"ambiguous command acted without selection");
   send(0,7'd64);if(confirm_pending || light_level!=0)$fatal(1,"named confirmation regression");
   reset();send(0,`CMD_UNRECOGNIZED);send(0,`CMD_UNRECOGNIZED);
   if(quiet_active)$fatal(1,"quiet started early");
   send(0,`CMD_UNRECOGNIZED);
   if(!quiet_active)$fatal(1,"third no-match did not enter quiet");
   send(0,`CMD_SOCKET_ON);if(socket_on)$fatal(1,"quiet allowed voice");
   send(1,`CMD_SOCKET_ON);if(!socket_on)$fatal(1,"quiet blocked web");
   send(2,`CMD_FAN_2);if(fan_level!=2 || !quiet_active)$fatal(1,"quiet blocked keyboard");
   repeat(4989)@(negedge clk);if(!quiet_active)$fatal(1,"quiet ended early");
   repeat(15)@(negedge clk);if(quiet_active)$fatal(1,"quiet never ended");

   reset();send(0,`CMD_OPEN);
   if(!confirm_pending || confirm_mask!==7'h7f || !dut.confirm_open || ui_status!=`UI_CONFIRM)
      $fatal(1,"open all-off did not show all 7 candidates");
   send(0,7'd64);
   if(confirm_pending || light_level!=1 || dut.living_level!=0 || fan_level!=0)$fatal(1,"open selector wrong");
   send(0,`CMD_CLOSE);
   if(!confirm_pending || confirm_mask!==7'b1 || dut.confirm_open)$fatal(1,"close mask wrong");
   send(0,7'd64);
   if(confirm_pending || light_level!=0)$fatal(1,"close selector wrong");
   send(0,`CMD_CLOSE);if(confirm_pending || ui_status!=`UI_NO_ACTION)$fatal(1,"empty close should show no action");
   send(0,`CMD_LIGHT_SET);if(ui_status!=`UI_WAIT_NUMBER || light_level!=0)$fatal(1,"light gear prompt not admitted");
   send(0,`CMD_TWO);if(light_level!=2 || dut.living_level!=2)$fatal(1,"light compound wrong");
   send(0,`CMD_FAN_SET);if(ui_status!=`UI_WAIT_NUMBER || fan_level!=0)$fatal(1,"fan gear prompt not admitted");
   send(0,`CMD_THREE);if(fan_level!=3)$fatal(1,"fan compound wrong");
   send(0,`CMD_FAN_SET);repeat(5001)@(negedge clk);
   if(ui_status!=`UI_PARAM_TIMEOUT)$fatal(1,"parameter timeout not reported");
   send(0,`CMD_ONE);if(fan_level!=3)$fatal(1,"expired number changed fan");
   send(0,`CMD_LIGHT_SET);send(0,`CMD_CANCEL);send(0,`CMD_THREE);
   if(light_level!=2)$fatal(1,"cancelled number changed lamp");
   reset();send(0,`CMD_FAN_SET);
   if(!parameter_wait || !parameter_is_fan)$fatal(1,"fan target not latched");
   send(0,`CMD_UNRECOGNIZED);
   if(!parameter_wait || !parameter_is_fan || ui_status!=`UI_UNKNOWN)$fatal(1,"reject lost parameter context");
   @(negedge clk);scheduled_devices=1;@(negedge clk);scheduled_devices=0;
   if(!parameter_wait || !parameter_is_fan || ui_status!=`UI_SCHEDULED)$fatal(1,"timer erased parameter context");
   send(0,`CMD_TWO);if(parameter_wait || fan_level!=2)$fatal(1,"fan number not applied");
   send(0,`CMD_LIGHT_SET);if(!parameter_wait || parameter_is_fan)$fatal(1,"light target not latched");
   send(0,`CMD_UNRECOGNIZED);send(0,`CMD_UNRECOGNIZED);send(0,`CMD_UNRECOGNIZED);
   if(parameter_wait || !quiet_active)$fatal(1,"third reject did not close parameter entry");
   $display("PASS: parameter wait and target independent of rejection and scheduled device status; quiet clears pending");
   $display("PASS: open/close candidate masks, named selection, light/fan prompts and 5s timeout/cancel, priority and quiet");$finish;

 end
endmodule

