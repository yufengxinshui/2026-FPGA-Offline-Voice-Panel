`timescale 1ns/1ps
module tb_ui_idle;
reg clk=0,rst=1,tick_ms=1,active=0,activity=0;wire cancel;
always #5 clk=~clk;
panel_ui_idle dut(.*);
initial begin
repeat(3)@(negedge clk);rst=0;active=1;
repeat(9998)@(negedge clk);if(cancel)$fatal(1,"editor cancelled early");
@(negedge clk);if(!cancel)$fatal(1,"editor did not cancel on ten-second boundary");
activity=1;#1;if(cancel)$fatal(1,"activity must win cancellation");
@(negedge clk);activity=0;if(cancel)$fatal(1,"activity did not reset idle timer");
repeat(9999)@(negedge clk);if(!cancel)$fatal(1,"new idle interval missing");
active=0;#1;if(cancel)$fatal(1,"inactive page generated cancel");
$display("PASS: tb_ui_idle");$finish;end
initial begin #300000;$fatal(1,"watchdog");end
endmodule
