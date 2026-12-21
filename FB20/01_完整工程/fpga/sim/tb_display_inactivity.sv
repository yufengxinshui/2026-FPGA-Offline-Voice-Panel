`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_display_inactivity;
reg clk=0,rst=1,tick_ms=0,key_valid=0,voice_valid=0;
reg [5:0] key_cmd=0,voice_cmd=0;
wire [1:0] light_level,living_level,fan_level;
wire [5:0] last_voice;wire [3:0] ui_status;reg voice_wake_notice=0;wire [2:0] scene;wire [3:0] room_relays;wire scene_busy;
always #5 clk=~clk;
panel_core #(.CYCLES_PER_MS(1)) dut(.key_is_web(1'b0),.clk(clk),.rst(rst),.tick_ms(tick_ms),.key_valid(key_valid),.voice_valid(voice_valid),.key_cmd(key_cmd),.voice_cmd(voice_cmd),.voice_wake_notice(voice_wake_notice),.last_voice(last_voice),.ui_status(ui_status),.restore_valid(1'b0),.restore_scene(3'd0),.scene_profiles(`PANEL_FACTORY_PROFILES),.scheduled_valid(1'b0),.scheduled_scene(2'd0),.light_level(light_level),.living_level(living_level),.fan_level(fan_level),.scene(scene),.room_relays(room_relays),.scene_busy(scene_busy));
task send(input [5:0] c,input bit manual);
begin @(negedge clk);key_cmd=c;voice_cmd=c;key_valid=manual;voice_valid=!manual;@(negedge clk);key_valid=0;voice_valid=0;end endtask
initial begin
repeat(3) @(negedge clk);rst=0;
send(45,1);if(light_level!=3 || living_level!=0)$fatal(1,"bedroom isolation");
send(48,0);if(living_level!=2)$fatal(1,"independent voice priority");
send(42,0);if(light_level!=3)$fatal(1,"manual protection");
for(integer i=0;i<4;i=i+1)begin send(34+2*i,1);if(!room_relays[i])$fatal(1,"relay on");send(35+2*i,1);if(room_relays[i])$fatal(1,"relay off");end
for(integer i=0;i<8;i=i+1)begin
send(i==0?13:i==1?12:i==2?14:i+49,1);
if(!scene_busy)$fatal(1,"scene start");
repeat(401)@(negedge clk);
if(scene_busy||scene!=i)$fatal(1,"scene completion");
if(i==1 && (light_level!=0||living_level!=0||fan_level!=1||room_relays!=0))$fatal(1,"sleep baseline");
end
send(50,1);repeat(401)@(negedge clk);if(room_relays!=15||light_level!=3||living_level!=3)$fatal(1,"all on");
send(51,1);repeat(401)@(negedge clk);if(room_relays!=0||light_level!=0||living_level!=0||fan_level!=0)$fatal(1,"all off");
tick_ms=1;
send(12,0);repeat(401)@(negedge clk);send(48,0);
if(last_voice!=48 || ui_status!=1)$fatal(1,"recent voice/status missing");
repeat(9999)@(negedge clk);if(ui_status==0)$fatal(1,"returned before 10 seconds");
@(negedge clk);if(ui_status!=0 || last_voice!=48)$fatal(1,"10-second home/recent voice retention");
voice_wake_notice=1;@(negedge clk);voice_wake_notice=0;
if(last_voice!=48)$fatal(1,"wake cleared recent voice text");
send(`CMD_UNRECOGNIZED,0);
if(ui_status!=`UI_UNKNOWN)$fatal(1,"unknown reason missing");
repeat(9999)@(negedge clk);if(ui_status==`UI_HOME)$fatal(1,"error returned too early");
@(negedge clk);if(ui_status!=`UI_HOME || last_voice!=48)$fatal(1,"error timeout/last voice retention");
$display("PASS: tb_display_inactivity");$finish;
end
initial begin #1000000;$fatal(1,"timeout");end
endmodule
