`timescale 1ns/1ps
// One writer for local editor and remote atomic RTC/timer requests.
// Result: 0 idle, 1 pending, 2 verified, 3 invalid, 4 busy, 5 I/O failure.
module panel_rtc_control #(parameter integer FAN_LEVELS=3) (
 input wire clk,rst,ready,blocked,storage_timer_loaded,
 input wire local_table_save,local_clock_save,
 input wire [56:0] local_table_edit,timer_table,
 input wire [23:0] local_clock_edit,
 input wire remote_valid,
 input wire [7:0] remote_id,remote_op,remote_slot,remote_hour,remote_minute,remote_second,remote_config,
 input wire [31:0] remote_date,
 input wire timer_done,timer_ok,storage_timer_busy,clock_done,clock_ok,
 output reg table_save,clock_save,
 output reg [56:0] table_edit,
 output reg [23:0] clock_edit,
 output reg calendar_write,
 output reg [31:0] date_edit,
 output wire write_busy,
 output reg [7:0] result_id,
 output reg [2:0] result
);
`include "home8_timer_actions.svh"
`include "home8_calendar.svh"
 reg pending,clock_job,remote_job,have_id;
 reg timer_busy_sampled;
 reg [7:0] job_id;
 // pending blocks the acceptance cycle through the completion pulse.
 // Sample storage busy separately to keep EEPROM state decode off the
 // device arbitration path. On failure it covers the existing retry window.
 assign write_busy = pending || timer_busy_sampled;
 function automatic good_bcd(input [7:0] v,limit);
  good_bcd=v[3:0]<=9 && v[7:4]<=9 && v<=limit;
 endfunction
 wire cfg_valid=(remote_op==1 && remote_config<6) ||
                (remote_op==3 && remote_config<56 && (FAN_LEVELS==3 || remote_config[5:1]!=5'd19));
 wire remote_clock=(remote_op==2 || remote_op==4);
 wire valid_request=(cfg_valid && remote_slot<3 &&
                     good_bcd(remote_hour,8'h23) && good_bcd(remote_minute,8'h59) && remote_second==0) ||
                    (remote_clock && remote_slot==0 && remote_config==0 &&
                     (remote_op==2 || date_weekday_valid(remote_date)) &&
                     good_bcd(remote_hour,8'h23) && good_bcd(remote_minute,8'h59) && good_bcd(remote_second,8'h59));
 always @(posedge clk) begin
  if(rst) begin
   table_save<=0;clock_save<=0;table_edit<=0;clock_edit<=0;calendar_write<=0;date_edit<=0;
   pending<=0;clock_job<=0;remote_job<=0;have_id<=0;job_id<=0;result_id<=0;result<=0;
   timer_busy_sampled <= 0;
  end else begin
   timer_busy_sampled <= storage_timer_busy;
   table_save<=0;clock_save<=0;calendar_write<=0;
   if(pending && (clock_job?clock_done:timer_done)) begin
    pending<=0;
    if(remote_job)begin result_id<=job_id;result<=(clock_job?clock_ok:timer_ok)?3'd2:3'd5;end
   end
   if(!write_busy && ready && ((local_table_save && storage_timer_loaded===1'b1) || local_clock_save)) begin
    pending<=1;remote_job<=0;clock_job<=local_clock_save;
    if(local_clock_save)begin clock_save<=1;clock_edit<=local_clock_edit;end
    else begin table_save<=1;table_edit<=local_table_edit;end
   end
   if(remote_valid && !(have_id && remote_id==result_id)) begin
    have_id<=1;result_id<=remote_id;
    if(!valid_request)result<=3;
    else if(!ready || blocked || write_busy || local_table_save || local_clock_save || (!remote_clock && storage_timer_loaded!==1'b1))result<=4;
    else begin
     result<=1;pending<=1;remote_job<=1;clock_job<=remote_clock;job_id<=remote_id;
     if(remote_clock)begin
      clock_save<=1;clock_edit<={remote_hour,remote_minute,remote_second};
      calendar_write<=remote_op==4;date_edit<=remote_date;
     end
     else begin
      table_save<=1;table_edit<=timer_table;
      case(remote_slot[1:0])
       0:table_edit[18:0]<=home8_timer_pack(remote_config[0],remote_config[5:1],{remote_hour,remote_minute});
       1:table_edit[37:19]<=home8_timer_pack(remote_config[0],remote_config[5:1],{remote_hour,remote_minute});
       2:table_edit[56:38]<=home8_timer_pack(remote_config[0],remote_config[5:1],{remote_hour,remote_minute});
       default:;
      endcase
     end
    end
   end
  end
 end
endmodule
