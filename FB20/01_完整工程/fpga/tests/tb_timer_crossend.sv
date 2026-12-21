`timescale 1ns/1ps
module tb_timer_crossend;
`include "home8_timer_actions.svh"
localparam HZ=1152000,BIT=10;
reg clk=0,rst=1,rx=1,key_valid=0;
always #5 clk=~clk;
reg [5:0] key_cmd=0;
wire [1:0] setup_mode,setup_slot,setup_field,setup_scene,oled_page;
wire [2:0] cursor;
wire [4:0] setup_target;
wire [23:0] setup_time,local_clock_edit;
wire setup_enabled,editor_valid,editor_enter,local_table_save,local_clock_save,table_save,clock_save,write_busy;
wire [5:0] editor_cmd;
wire [56:0] local_table_edit,table_edit;
reg [56:0] timer_table=0;
reg timer_done=0,storage_busy=0;
wire remote_valid,web_tx,web_rx_valid,web_rx_error;
wire [7:0] web_rx_data;
reg [7:0] field_id,field_value;
reg [1:0] snap_parse=0;
reg [7:0] snapshot [0:127];
integer snapshot_count=0;
uart_rx_8n1 #(.CLK_HZ(HZ)) web_observer(.clk(clk),.rst(rst),.rx(web_tx),.data_valid(web_rx_valid),.frame_error(web_rx_error),.data(web_rx_data));
always @(posedge clk) if(!rst) begin
 if(web_rx_error)$fatal(1,"FPGA web TX framing");
 if(web_rx_valid) case(snap_parse)
  0:if(web_rx_data==8'h5A)snap_parse<=1;
  1:begin field_id<=web_rx_data;snap_parse<=2;end
  2:begin field_value<=web_rx_data;snap_parse<=3;end
  3:begin
   if(web_rx_data!==(8'h5A^field_id^field_value))$fatal(1,"FPGA web TX checksum");
   if(field_id<128)snapshot[field_id]<=field_value;
   if(field_id==8'h7F)snapshot_count<=snapshot_count+1;
   snap_parse<=0;
  end
 endcase
end
wire [7:0] remote_id,remote_op,remote_slot,remote_hour,remote_minute,remote_second,remote_config,result_id;
wire [2:0] result;
wire [31:0] remote_date;
home_web_bridge #(.CLK_HZ(HZ)) bridge(
.clk(clk),.rst(rst),.rx(rx),.tx(web_tx),.relays(4'd0),.bedroom(2'd0),.living(2'd0),.fan(2'd0),.scene(3'd0),.ui_status(4'd0),.busy(1'b0),.store_error(1'b0),.wake_required(1'b0),.voice_awake(1'b0),.speech_enabled(1'b1),.muted(1'b0),.asr_config_synced(1'b1),.oled_brightness(2'd1),.asr_volume_level(3'd4),.asr_volume_busy(1'b0),.time_bcd(24'h100000),.time_valid(1'b1),.calendar_valid(1'b1),.calendar_date(24'h261215),.seconds_left(4'd0),.timer_table(timer_table),.timer_ext_ready(1'b1),
.rtc_editor_busy(setup_mode!=0 || write_busy),.setup_mode(setup_mode),.setup_slot(setup_slot),.setup_field(setup_field),
.setup_scene(setup_scene),.setup_enabled(setup_enabled),.setup_time(setup_time),.rtc_result_id(result_id),.rtc_result(result),
.remote_rtc_valid(remote_valid),.remote_id(remote_id),.remote_op(remote_op),.remote_slot(remote_slot),
.remote_hour(remote_hour),.remote_minute(remote_minute),.remote_second(remote_second),.remote_config(remote_config),.remote_date(remote_date));
home8_oled_keys nav(.clk(clk),.rst(rst),.ready(1'b1),.busy(1'b0),.review_mode(1'b0),.confirm_pending(1'b0),
.voice_activity(1'b0),.voice_timer_select(1'b0),.voice_timer_target(2'd0),.tick_ms(1'b0),
.key_valid(key_valid),.key_repeat(1'b0),.key_cmd(key_cmd),.setup_mode(setup_mode),.light_level(2'd0),.living_level(2'd0),.fan_level(2'd0),
.scene(3'd0),.confirm_mask(7'd0),.room_relays(4'd0),.oled_page(oled_page),.cursor(cursor),.editor_valid(editor_valid),.editor_enter(editor_enter),.editor_cmd(editor_cmd));
panel_setup #(.OLED_KEYPAD(1)) setup(.clk(clk),.rst(rst),.key_valid(editor_valid && !write_busy),.key_long(editor_enter && !write_busy),
.key_cmd(editor_cmd),.time_valid(1'b1),.clock_done(1'b0),.clock_ok(1'b0),.time_bcd(24'h100000),.timer_table(timer_table),
.setup_mode(setup_mode),.setup_slot(setup_slot),.setup_field(setup_field),.setup_scene(setup_scene),.setup_target(setup_target),
.setup_time(setup_time),.setup_enabled(setup_enabled),.table_edit(local_table_edit),.table_save(local_table_save),.clock_save(local_clock_save),.clock_edit(local_clock_edit));
panel_rtc_control control(.clk(clk),.rst(rst),.ready(1'b1),.blocked(setup_mode!=0 || key_valid),.storage_timer_loaded(1'b1),
.local_table_save(local_table_save),.local_clock_save(local_clock_save),.local_table_edit(local_table_edit),.local_clock_edit(local_clock_edit),.timer_table(timer_table),
.remote_valid(remote_valid),.remote_id(remote_id),.remote_op(remote_op),.remote_slot(remote_slot),.remote_hour(remote_hour),.remote_minute(remote_minute),.remote_second(remote_second),.remote_config(remote_config),.remote_date(remote_date),
.timer_done(timer_done),.timer_ok(1'b1),.storage_timer_busy(storage_busy),.clock_done(1'b0),.clock_ok(1'b0),
.table_save(table_save),.clock_save(clock_save),.table_edit(table_edit),.write_busy(write_busy),.result_id(result_id),.result(result));
integer writes=0;
always @(posedge clk)if(table_save)writes<=writes+1;
task key(input [5:0] cmd);
 @(negedge clk);key_cmd=cmd;key_valid=1;@(negedge clk);key_valid=0;repeat(4)@(negedge clk);
endtask
task octet(input [7:0] value);
 @(negedge clk);rx=0;repeat(BIT)@(negedge clk);
 for(integer b=0;b<8;b++)begin rx=value[b];repeat(BIT)@(negedge clk);end
 rx=1;repeat(BIT)@(negedge clk);
endtask
task web(input [7:0] id,slot,h,m,conf);
 octet(8'hD6);octet(id);octet(3);octet(slot);octet(h);octet(m);octet(0);octet(conf);
 octet(8'hD6^id^8'd3^slot^h^m^conf);repeat(15)@(negedge clk);
endtask
task commit_table;
 if(!write_busy)$fatal(1,"expected pending write");
 @(negedge clk);storage_busy=1;repeat(5)@(negedge clk);
 timer_table=table_edit;timer_done=1;@(negedge clk);timer_done=0;storage_busy=0;
 repeat(6)@(negedge clk);
 if(write_busy)$fatal(1,"busy did not clear");
endtask
task enter_timer;
 key(9);key(9);if(setup_mode!=1||setup_slot!=0||cursor!=0)$fatal(1,"local entry failed");
endtask
integer a;
reg [18:0] left_neighbor,right_neighbor;
initial begin
 repeat(6)@(negedge clk);rst=0;
 web(1,1,8'h07,8'h20,8'd55);commit_table();
 web(2,2,8'h18,8'h40,8'd15);commit_table();
 left_neighbor=timer_table[37:19];right_neighbor=timer_table[56:38];
 for(a=0;a<28;a=a+1)begin
  web(10+a,0,8'h23,8'h59,2*a+1);
  if(result!=1)$fatal(1,"web action %0d rejected",a);
  commit_table();if(result!=2)$fatal(1,"web result failed");
  enter_timer();
  if(setup_target!=a||setup_time!=24'h235900||!setup_enabled)$fatal(1,"load action %0d",a);
  key(3); // K5 toggles enable
  if(setup_enabled)$fatal(1,"web action %0d cannot disable",a);
  key(12); // K8 moves to time
  key(7); // K6 hour increment 23 -> 00
  key(3); // K5 selects minutes
  key(7); // K6 minute increment 59 -> 00
  if(setup_time!=0)$fatal(1,"web action %0d cannot edit time",a);
  key(14); // K9 saves
  if(!write_busy||setup_mode!=0)$fatal(1,"web action %0d cannot save",a);
  commit_table();
  if(timer_table[18:0]!=home8_timer_pack(0,a,0)||timer_table[37:19]!=left_neighbor||timer_table[56:38]!=right_neighbor)$fatal(1,"packed action %0d corrupted",a);
  enter_timer();key(3);key(14);commit_table();
  if(timer_table[18:0]!=home8_timer_pack(1,a,0))$fatal(1,"action %0d cannot re-enable",a);
 end
 enter_timer();key(12);key(12);key(7); // target 27 -> 0
 if(setup_target!=0)$fatal(1,"action wrap next failed");
 key(20);if(setup_target!=27)$fatal(1,"action wrap prev failed");
 key(20);if(setup_target!=26)$fatal(1,"device action change failed");
 web(100,0,1,2,1);if(result!=4)$fatal(1,"remote overwrote local draft");
 key(14);commit_table();
 if(timer_table[18:0]!=home8_timer_pack(1,26,0))$fatal(1,"edited target save failed");
 enter_timer();key(12);key(12);key(7);key(2);
 if(timer_table[18:0]!=home8_timer_pack(1,26,0))$fatal(1,"cancel changed record");
 web(101,0,8'h08,8'h30,8'd11);commit_table();
 enter_timer();if(setup_target!=5||setup_time!=24'h083000)$fatal(1,"return web->key failed");
 // Exercise both remaining records, including disabled extended targets.
 key(7); // row0 K6 -> T2
 if(setup_slot!=1||setup_target!=27||setup_time!=24'h072000)$fatal(1,"slot2 load failed");
 key(3);key(14);commit_table();
 if(timer_table[37:19]!=home8_timer_pack(0,27,16'h0720)||timer_table[18:0]!=home8_timer_pack(1,5,16'h0830)||timer_table[56:38]!=right_neighbor)$fatal(1,"slot2 save corrupted adjacent record");
 enter_timer();key(20); // row0 K4 wraps T1 -> T3
 if(setup_slot!=2||setup_target!=7||setup_time!=24'h184000)$fatal(1,"slot3 load failed");
 key(3);key(14);commit_table();
 if(timer_table[56:38]!=home8_timer_pack(0,7,16'h1840)||timer_table[37:19]!=home8_timer_pack(0,27,16'h0720))$fatal(1,"slot3 save corrupted adjacent record");

 repeat(40000)@(negedge clk);
 if(snapshot_count==0||snapshot[8'h14]!==8'h08||snapshot[8'h15]!==8'h30||snapshot[8'h16]!==8'd11||
                       snapshot[8'h17]!==8'h07||snapshot[8'h18]!==8'h20||snapshot[8'h19]!==8'd54||
                       snapshot[8'h1A]!==8'h18||snapshot[8'h1B]!==8'h40||snapshot[8'h1C]!==8'd14)
  $fatal(1,"web snapshot failed to reflect verified keypad changes");
 $display("PASS: tb_timer_crossend (28 web actions, local disable/time/save/re-enable, neighbors, target changes, arbitration/cancel)");$finish;
end
initial #10000000 $fatal(1,"watchdog");
endmodule
