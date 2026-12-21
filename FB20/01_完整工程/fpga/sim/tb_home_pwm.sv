`timescale 1ns/1ps
module tb_home_pwm;
reg clk=0,rst=1,tick_ms=0,socket_on=1,muted=0;reg [1:0] light_level=0,fan_level=0,beep_request=0;
wire light_pwm,fan_pwm,relay_enable,buzzer_enable;
always #10 clk=~clk;
panel_outputs #(.CLK_HZ(50000000),.PWM_HZ(25000),.FAN_LEVELS(3)) dut(.tune_values(72'd0),.*);
task check(input integer level, lamp_ticks,fan_ticks);
integer a,b;
begin @(negedge clk);light_level=2'(level);fan_level=2'(level);
repeat(4000)@(negedge clk);a=0;b=0;
repeat(2000)begin @(negedge clk);a+=light_pwm;b+=fan_pwm;end
if(a!=lamp_ticks||b!=fan_ticks)$fatal(1,"PWM level=%d lamp=%d fan=%d",level,a,b);
end endtask
initial begin repeat(3)@(negedge clk);rst=0;
check(0,0,0);check(1,500,900);check(2,1200,1300);check(3,2000,1700);
if(!relay_enable)$fatal(1,"socket on");socket_on=0;#1;if(relay_enable)$fatal(1,"socket off");
$display("PASS: tb_home_pwm (50MHz/25kHz, lamp 0/25/60/100, fan 0/45/65/85)");$finish;end
initial begin #1000000;$fatal(1,"watchdog");end
endmodule
