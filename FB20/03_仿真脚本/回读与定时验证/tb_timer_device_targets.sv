`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_timer_device_targets;
 `include "home8_timer_actions.svh"
 reg clk=0,rst=1,rtc_sample=0,rtc_ok=1,reseed=0,tick_ms=1;
 reg [23:0] time_bcd=0,rtc_date=24'h261211;
 reg [56:0] timer_table=0;
 wire scheduled_valid;
 wire [2:0] scheduled_scene,scheduled_devices;
 wire [17:0] scheduled_device_cmds;
 wire [4:0] scheduled_label_action;
 wire [3:0] seconds_left;
 wire [1:0] warning_beep;
 always #5 clk=!clk;
 panel_schedule schedule(.*);
 reg key_valid=0,voice_valid=0,link_fault=0,key_is_web=0;
 reg [5:0] key_cmd=0;
 reg [6:0] voice_cmd=0;
 wire [1:0] light_level,living_level,fan_level;
 wire [3:0] room_relays;
 wire [2:0] scene;
 wire save_valid,scene_busy,muted;
 panel_core #(.CYCLES_PER_MS(1),.ENABLE_SCHEDULE(1)) core(
  .clk(clk),.rst(rst),.tick_ms(tick_ms),.key_valid(key_valid),.voice_valid(voice_valid),.voice_link_fault(link_fault),.key_is_web(key_is_web),.voice_wake_notice(1'b0),
  .key_cmd(key_cmd),.voice_cmd(voice_cmd),.restore_valid(1'b0),.restore_scene(3'd0),.scene_profiles(`PANEL_FACTORY_PROFILES),
  .scheduled_valid(scheduled_valid),.scheduled_scene(scheduled_scene),.scheduled_devices(scheduled_devices),.scheduled_device_cmds(scheduled_device_cmds),
  .light_level(light_level),.living_level(living_level),.fan_level(fan_level),.room_relays(room_relays),.scene(scene),
  .save_valid(save_valid),.scene_busy(scene_busy),.muted(muted));
 task sample(input [23:0] t,input [23:0] d=24'h261211);
  @(negedge clk);time_bcd=t;rtc_date=d;rtc_sample=1;
  @(negedge clk);rtc_sample=0;
 endtask
 task issue(input [6:0] cmd,input bit physical=0);
  @(negedge clk);voice_cmd=cmd;key_cmd=cmd[5:0];voice_valid=!physical;key_valid=physical;
  @(negedge clk);voice_valid=0;key_valid=0;
 endtask
 task load(input [18:0] t1,t2,t3);
  @(negedge clk);timer_table={t3,t2,t1};reseed=1;
  @(negedge clk);reseed=0;
 endtask
 initial begin
  repeat(4) @(negedge clk);rst=0;
  issue(7'd47);issue(7'd40); // preserve unrelated living lamp + kitchen relay
  load(home8_timer_pack(1,9,16'h2200),home8_timer_pack(1,18,16'h2200),home8_timer_pack(1,11,16'h2200));
  sample(24'h215949);sample(24'h215950);
  if(seconds_left!=10 || warning_beep!=3 || scheduled_label_action!=9) $fatal(1,"T-10 or warning target");
  sample(24'h215953);sample(24'h215956);sample(24'h215959);
  if(seconds_left!=1||warning_beep!=1)$fatal(1,"last prealert");
  link_fault=1;
  sample(24'h220000);
  if(scheduled_valid || scheduled_devices!=3'b111)$fatal(1,"mixed device batch lost a slot");
  @(negedge clk);
  if(light_level!=1 || fan_level!=2 || living_level!=1 || room_relays!=8 || save_valid || scene!=0 || muted)
    $fatal(1,"multi-device/tie or unrelated state changed");
  link_fault=0;
  // New distinct time: a physical change blocks only its own target.
  issue(7'd44,1);
  load(home8_timer_pack(1,11,16'h2201),home8_timer_pack(1,23,16'h2201),home8_timer_pack(1,25,16'h2201));
  sample(24'h220059);sample(24'h220100);@(negedge clk);
  if(light_level!=2 || fan_level!=2 || living_level!=1 || room_relays!=14 || save_valid)
   $fatal(1,"manual lock or distinct relays affected incorrectly");
  // Confirm any same-minute repeated pass is not retriggered on same date.
  issue(7'd37); load(home8_timer_pack(1,11,16'h2201),home8_timer_pack(1,23,16'h2201),home8_timer_pack(1,25,16'h2201));
  sample(24'h220059);sample(24'h220100);@(negedge clk);
  if(room_relays!=12 || scheduled_devices) $fatal(1,"dedup repeated on same date");
  load(home8_timer_pack(1,21,16'h0000),home8_timer_pack(1,17,16'h0000),19'd0);
  sample(24'h235959,24'h261211);sample(24'h000000,24'h261212);@(negedge clk);
  if(!room_relays[0] || fan_level!=1) $fatal(1,"midnight RTC action missing");
  // Slot 1 promotes a scene exclusively over its mixed device batch.
  load(home8_timer_pack(1,7,16'h0001),home8_timer_pack(1,8,16'h0001),home8_timer_pack(1,2,16'h0001));
  sample(24'h000059,24'h261212);sample(24'h000100,24'h261212);
  if(!scheduled_valid || scheduled_devices || scheduled_scene!=7) $fatal(1,"8-scene/tie priority");
  repeat(405) @(negedge clk);
  if(scene!=7) $fatal(1,"high scene ID truncated");
  // Slot 1 device overrides competing scene, and other independent device executes too.
  load(home8_timer_pack(1,15,16'h0002),home8_timer_pack(1,1,16'h0002),home8_timer_pack(1,26,16'h0002));
  sample(24'h000159,24'h261212);sample(24'h000200,24'h261212);
  if(scheduled_valid || scheduled_devices!=3'b101)$fatal(1,"lowest device batch did not win");
  @(negedge clk);
  if(living_level!=3 || room_relays[3] || scene!=7 || save_valid)$fatal(1,"device batch changed scene/persistence");
  @(negedge clk);link_fault=1;
  issue(7'd45,1);
  if(light_level!=3)$fatal(1,"manual keyboard unavailable while ASR fault latched");
  key_is_web=1;issue(7'd38,1);key_is_web=0;
  if(!room_relays[2])$fatal(1,"web control unavailable while ASR fault latched");
  $display("PASS RTC device action table/test: simultaneous distinct devices, same target first, manual lock, legacy and 8 scenes, midnight, dedup, prealert");
  $finish;
 end
 initial #1000000 $fatal(1,"timeout");
endmodule
