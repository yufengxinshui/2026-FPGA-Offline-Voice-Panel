`timescale 1ns/1ps

module tb_submit_compound;
 reg clk=0,rst=1,voice_valid=0;
 reg [6:0] voice_cmd=0;
 wire [1:0] fan_level; wire [3:0] ui_status;
 always #10 clk=~clk;
 panel_core #(.CYCLES_PER_MS(1),.FAN_LEVELS(3)) dut(.clk(clk),.rst(rst),.tick_ms(1'b1),
   .key_valid(1'b0),.key_cmd(6'd0),.key_is_web(1'b0),.voice_valid(voice_valid),.voice_cmd(voice_cmd),.voice_wake_notice(1'b0),
   .restore_valid(1'b0),.restore_scene(3'd0),.scene_profiles(88'd0),.scheduled_valid(1'b0),.scheduled_scene(2'd0),
   .fan_level(fan_level),.ui_status(ui_status));
 task say(input [5:0] c);begin voice_cmd=c;voice_valid=1;@(negedge clk);voice_valid=0;repeat(12)@(negedge clk);end endtask
 initial begin
   repeat(4)@(negedge clk);rst=0;repeat(8)@(negedge clk);
   say(25);if(fan_level!=0)$fatal(1,"bare number executed");
   say(27);if(fan_level!=0)$fatal(1,"prefix executed");
   say(25);if(fan_level!=3)$fatal(1,"third fan level not applied");
   repeat(15)@(negedge clk);$display("SUBMIT_COMPOUND_PASS");$finish;
 end
endmodule
