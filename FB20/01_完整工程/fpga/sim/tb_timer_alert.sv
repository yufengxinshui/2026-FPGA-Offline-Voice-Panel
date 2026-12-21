`timescale 1ns/1ps
module tb_timer_alert;
reg clk=0,rst=1,tick_ms=1;reg [1:0] beep_request=0;wire active,buzzer_enable;
always #5 clk=~clk;
panel_timer_alert #(.CLK_HZ(100000),.PASSIVE(0)) dut(.*);
task pulse(input [1:0] code);begin @(negedge clk);beep_request=code;@(negedge clk);beep_request=0;end endtask
initial begin repeat(3)@(negedge clk);rst=0;
pulse(3);if(!active||!buzzer_enable)$fatal(1,"long reminder start");
repeat(299)@(negedge clk);if(!active)$fatal(1,"long reminder ended early");
@(negedge clk);if(active||buzzer_enable)$fatal(1,"long reminder duration");
pulse(1);repeat(79)@(negedge clk);if(!buzzer_enable)$fatal(1,"short reminder ended early");
@(negedge clk);if(active)$fatal(1,"short reminder duration");
pulse(3);rst=1;#1;if(buzzer_enable)$fatal(1,"reset must immediately suppress buzzer");
$display("PASS: tb_timer_alert (300/80 tick duration and reset)");$finish;end
initial begin #10000;$fatal(1,"watchdog");end
endmodule
