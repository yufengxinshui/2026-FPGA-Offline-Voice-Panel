
`timescale 1ns/1ps

module tb_metric_pwm_voice;
  reg clk=0, rst=1, confirmed_voice=0; reg [6:0] tested_voice_code=0;
  wire [1:0] fan_level;
  wire fan_pwm;
  wire [2:0] voice_apply;
  time confirmed_at, first_edge, second_edge;
  always #10 clk=~clk;
  panel_core #(.CYCLES_PER_MS(50000),.FAN_LEVELS(3)) core (
    .clk(clk),.rst(rst),.tick_ms(1'b0),.key_valid(1'b0),.key_cmd(6'd0),.key_is_web(1'b0),
    .voice_valid(confirmed_voice),.voice_cmd(tested_voice_code),.voice_wake_notice(1'b0),
    .restore_valid(1'b0),.restore_scene(3'd0),.scene_profiles(88'd0),
    .scheduled_valid(1'b0),.scheduled_scene(3'd0),.scheduled_devices(3'd0),.scheduled_device_cmds(18'd0),.fan_level(fan_level),.voice_apply(voice_apply)
  );
  panel_outputs #(.CLK_HZ(50000000),.USE_RUNTIME_TUNING(1),.FAN_LEVELS(3)) outp (
    .clk(clk),.rst(rst),.tick_ms(1'b0),.light_level(2'd0),.fan_level(fan_level),
    .socket_on(1'b0),.muted(1'b0),.beep_request(2'd0),.tune_values(72'h00000064462364320f),.fan_pwm(fan_pwm)
  );
  initial begin
    repeat(5) @(negedge clk); rst=0;
    repeat(650) @(negedge clk); tested_voice_code=7'd31; confirmed_voice=1; confirmed_at=$time;
    @(negedge clk); confirmed_voice=0; if(fan_level!==1) $fatal(1,"confirmed command not accepted: raw=%d cmd=%d status=%d",core.raw_cmd,core.cmd,core.ui_status);
    @(posedge fan_pwm); first_edge=$time;
    if(fan_level!=1 || first_edge-confirmed_at>500000000) $fatal(1,"FPGA logic response exceeded");
    @(posedge fan_pwm); second_edge=$time;
    if(second_edge-first_edge!=40000) $fatal(1,"Wrong PWM period");
    $display("METRIC_PASS FPGA command -> fan PWM: %0d ns; PWM period: %0d ns",first_edge-confirmed_at,second_edge-first_edge);
    #40000; $finish;
  end
  initial #220000 $fatal(1,"timeout");
endmodule
module tb_metric_debounce;
 reg clk=0,rst=1,contact=0;
 wire [3:0] row_drive_low;
 wire [3:0] col_n = (row_drive_low[0] && contact) ? 4'b1110 : 4'b1111;
 wire key_valid;
 wire [5:0] key_cmd;
 reg accepted=0;
 time stable_at;
 always #10 clk=~clk;
 always @(posedge clk) if(key_valid) accepted<=1;
 keypad_scan #(.CLK_HZ(50000000),.USE_RUNTIME_TUNING(1),.REPEAT_NAV(1)) dut(
  .clk(clk),.rst(rst),.col_n(col_n),.tune_debounce(8'd4),.row_drive_low(row_drive_low),
  .key_valid(key_valid),.key_cmd(key_cmd));
 initial begin
  repeat(5)@(negedge clk);rst=0;
  #100000;contact=1; #150000;contact=0;
  #150000;contact=1; #100000;contact=0;
  #150000;
  if(accepted) $fatal(1,"bounce accepted");
  contact=1;stable_at=$time;
  @(posedge key_valid);
  if($time-stable_at>5000000 || key_cmd!=4) $fatal(1,"debounce exceeded");
  $display("METRIC_PASS stable contact -> key_valid: %0d ns",$time-stable_at);
  #350000; $finish;
 end
 initial #6000000 $fatal(1,"timeout");
endmodule
