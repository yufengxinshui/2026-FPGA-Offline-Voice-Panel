`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_rtc_three_end;
 localparam integer HZ=1152000,BIT=10;
 reg clk=0,rst=1,rx=1,asr_rx=1,allowed=1,ready=1;
 always #5 clk=~clk;
 reg key_valid=0,key_long=0;reg [5:0] key_cmd=0;
 wire remote_valid;wire [7:0] remote_id,remote_op,remote_slot,remote_hour,remote_minute,remote_second,remote_config;
 wire voice_valid,voice_long,activity;wire [5:0] voice_cmd;
 wire [1:0] setup_mode,setup_slot,setup_field,setup_scene;
 wire [23:0] setup_time,local_clock_edit;wire setup_enabled,local_table_save,local_clock_save;
 wire [56:0] local_table_edit;
 reg [56:0] timer_table=0;
 reg [23:0] time_bcd=24'h215949;
 reg timer_done=0,timer_ok=1,clock_done=0,clock_ok=1;
 wire table_save,clock_save,write_busy;wire [56:0] table_edit;wire [23:0] clock_edit;
 wire [7:0] result_id;wire [2:0] result;
 wire tx;wire [3:0] seconds_left;wire [1:0] warning_beep,scheduled_scene;wire scheduled_valid;
 reg rtc_sample=0;
 home_web_bridge #(.CLK_HZ(HZ)) bridge(
 .clk(clk),.rst(rst),.rx(rx),.tx(tx),.cmd_valid(),.cmd(),
 .relays(4'd0),.bedroom(2'd0),.living(2'd0),.fan(2'd0),.scene(3'd0),.ui_status(4'd0),
 .busy(1'b0),.store_error(1'b0),.wake_required(1'b0),.voice_awake(1'b1),.speech_enabled(1'b1),
 .muted(1'b1),.asr_config_synced(1'b1),.oled_brightness(2'd1),
 .time_bcd(time_bcd),.time_valid(1'b1),.calendar_valid(1'b1),.timer_table(timer_table),
 .seconds_left(seconds_left),.rtc_editor_busy(setup_mode!=0 || write_busy),
 .setup_mode(setup_mode),.setup_slot(setup_slot),.setup_field(setup_field),.setup_scene(setup_scene),
 .setup_enabled(setup_enabled),.setup_time(setup_time),.rtc_result_id(result_id),.rtc_result(result),
 .remote_rtc_valid(remote_valid),.remote_id(remote_id),.remote_op(remote_op),.remote_slot(remote_slot),
 .remote_hour(remote_hour),.remote_minute(remote_minute),.remote_second(remote_second),.remote_config(remote_config));
 panel_rtc_voice #(.CLK_HZ(HZ)) voice(
 .clk(clk),.rst(rst),.rx(asr_rx),.allowed(allowed && !write_busy),.active(setup_mode!=0),
 .edit_valid(voice_valid),.edit_long(voice_long),.edit_cmd(voice_cmd),.activity(activity));
 panel_setup setup(.clk(clk),.rst(rst),
 .key_valid(!write_busy && (key_valid||voice_valid)),.key_long(!write_busy && (key_long||(!key_valid&&voice_long))),
 .key_cmd(key_valid?key_cmd:voice_cmd),.time_valid(1'b1),.clock_done(clock_done),.clock_ok(clock_ok),
 .time_bcd(time_bcd),.timer_table(timer_table),.setup_mode(setup_mode),.setup_slot(setup_slot),.setup_field(setup_field),
 .setup_time(setup_time),.clock_edit(local_clock_edit),.setup_scene(setup_scene),.setup_enabled(setup_enabled),
 .table_save(local_table_save),.clock_save(local_clock_save),.review_enter(),.table_edit(local_table_edit));
 panel_rtc_control control(.clk(clk),.rst(rst),.ready(ready),.blocked(setup_mode!=0),
 .local_table_save(local_table_save),.local_clock_save(local_clock_save),.local_table_edit(local_table_edit),
 .local_clock_edit(local_clock_edit),.timer_table(timer_table),.remote_valid(remote_valid),
 .remote_id(remote_id),.remote_op(remote_op),.remote_slot(remote_slot),.remote_hour(remote_hour),
 .remote_minute(remote_minute),.remote_second(remote_second),.remote_config(remote_config),
 .timer_done(timer_done),.timer_ok(timer_ok),.storage_timer_busy(1'b0),.clock_done(clock_done),.clock_ok(clock_ok),
 .table_save(table_save),.clock_save(clock_save),.table_edit(table_edit),.clock_edit(clock_edit),
 .write_busy(write_busy),.result_id(result_id),.result(result));
 panel_schedule schedule(.clk(clk),.rst(rst),.rtc_sample(rtc_sample),.rtc_ok(1'b1),
 .reseed(table_save||clock_save),.time_bcd(time_bcd),.rtc_date(24'h261207),.timer_table(timer_table),
 .scheduled_valid(scheduled_valid),.scheduled_scene(scheduled_scene),.seconds_left(seconds_left),.warning_beep(warning_beep));
 wire byte_valid,byte_error;wire [7:0] byte_data;
 uart_rx_8n1 #(.CLK_HZ(HZ)) observer(.clk(clk),.rst(rst),.rx(tx),.data_valid(byte_valid),.data(byte_data),.frame_error(byte_error));
 always @(posedge clk)begin
  if(byte_error)$fatal(1,"snapshot UART framing");
  if(byte_valid)$display("WIREBYTE:%02x",byte_data);
 end
 integer requests=0;
 always @(posedge clk)if(table_save||clock_save)requests<=requests+1;
 task octet(input bit speech,input [7:0] value);
  @(negedge clk);if(speech)asr_rx=0;else rx=0;
  repeat(BIT)@(negedge clk);
  for(integer b=0;b<8;b++)begin if(speech)asr_rx=value[b];else rx=value[b];repeat(BIT)@(negedge clk);end
  if(speech)asr_rx=1;else rx=1;repeat(BIT)@(negedge clk);
 endtask
 task web(input [7:0] id,op,slot,h,m,sec,conf,input bit bad=0);
  octet(0,8'hD6);octet(0,id);octet(0,op);octet(0,slot);octet(0,h);octet(0,m);octet(0,sec);octet(0,conf);
  octet(0,8'hD6^id^op^slot^h^m^sec^conf^bad);repeat(12)@(negedge clk);
 endtask
 task say(input [7:0] op,input bit bad=0);
  octet(1,8'hD5);octet(1,op);octet(1,8'hD5^op^bad);repeat(12)@(negedge clk);
 endtask
 task commit_table(input bit success=1);
  @(negedge clk);if(success)timer_table=table_edit;timer_ok=success;timer_done=1;
  @(negedge clk);timer_done=0;repeat(5)@(negedge clk);
 endtask
 task sample(input [23:0] value);
  @(negedge clk);time_bcd=value;rtc_sample=1;@(negedge clk);rtc_sample=0;
 endtask
 initial begin
  repeat(10)@(negedge clk);rst=0;
  web(1,1,0,8'h22,0,0,3,1);if(requests!=0)$fatal(1,"bad checksum wrote timer");
  web(1,1,0,8'h2A,0,0,3);if(result!=3||requests!=0)$fatal(1,"invalid BCD accepted");
  web(2,1,0,8'h22,0,0,3);if(result!=1||requests!=1||!write_busy)$fatal(1,"web timer not pending");
  if(timer_table!=0)$fatal(1,"unverified timer published");
  commit_table();if(result!=2||result_id!=2||timer_table[18:0]!={1'b1,2'd1,16'h2200})$fatal(1,"verified timer missing");
  web(2,1,0,8'h23,0,0,3);if(requests!=1)$fatal(1,"duplicate transaction wrote twice");
  sample(24'h215949);sample(24'h215950);if(seconds_left!=10||warning_beep!=3)$fatal(1,"T-10 reminder missing");
  sample(24'h215953);sample(24'h215956);sample(24'h215959);sample(24'h220000);
  if(!scheduled_valid||scheduled_scene!=1)$fatal(1,"web timer did not schedule sleep");
  allowed=0;say(1);if(setup_mode!=0)$fatal(1,"sleeping voice entered editor");
  allowed=1;say(1,1);if(setup_mode!=0)$fatal(1,"bad voice checksum entered editor");
  say(1);if(setup_mode!=1||setup_time[23:8]!=16'h2200)$fatal(1,"voice did not see web timer");
  web(3,1,0,8'h23,0,0,3);if(result!=4||requests!=1)$fatal(1,"web overwrote active editor");
  say(8);say(5);say(4);say(5);say(10);say(9);say(13);
  if(!write_busy||table_edit[37:19]!={1'b1,2'd1,16'h0101})$fatal(1,"voice timer edit/save failed");
  commit_table();
  @(negedge clk);key_long=1;@(negedge clk);key_long=0;repeat(3)@(negedge clk);
  if(setup_time[23:8]!=16'h2200)$fatal(1,"keypad did not load web record");
  @(negedge clk);key_cmd=`CMD_FAN_OFF;key_valid=1;@(negedge clk);key_valid=0;
  repeat(3)@(negedge clk);say(13);commit_table();if(timer_table[18])$fatal(1,"cross-end keypad disable failed");
  say(1);say(12);say(5);say(13);
  if(!write_busy||clock_edit!=24'h230000)$fatal(1,"voice RTC calibration failed");
  @(negedge clk);time_bcd=clock_edit;clock_done=1;@(negedge clk);clock_done=0;repeat(4)@(negedge clk);
  say(2);if(setup_mode!=0)$fatal(1,"exit RTC result failed");
  web(4,2,0,8'h12,8'h34,8'h56,0);if(result!=1||clock_edit!=24'h123456)$fatal(1,"web RTC calibration failed");
  @(negedge clk);clock_ok=0;clock_done=1;@(negedge clk);clock_done=0;repeat(4)@(negedge clk);
  if(result!=5)$fatal(1,"RTC failure falsely acknowledged");
  web(5,1,2,8'h08,8'h30,0,5);commit_table(0);if(result!=5)$fatal(1,"EEPROM failure falsely acknowledged");
  octet(0,8'hD6);octet(0,8'h06);repeat(HZ/100+20)@(negedge clk);
  web(6,1,2,8'h08,8'h30,0,5);commit_table();if(result!=2)$fatal(1,"partial packet did not recover");
  repeat(HZ/4)@(negedge clk);
  $display("PASS: tb_rtc_three_end (atomic UART, validation, EEPROM ACK, voice/key editor, RTC, arbitration, T-10, snapshot)");$finish;
 end
 initial begin #15000000;$fatal(1,"watchdog");end
endmodule
