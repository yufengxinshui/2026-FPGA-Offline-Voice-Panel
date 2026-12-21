`timescale 1ns/1ps

module tb_submit_scene;
 reg clk=0,rst=1,key_valid=0; reg [5:0] key_cmd=0;
 wire [1:0] light_level,fan_level; wire socket_on,scene_busy,save_valid;
 integer n=0, tl=-1,tf=-1,tr=-1;
 reg armed=0;
 always #10 clk=~clk;
 always @(posedge clk) begin
   n=n+1; #1;
   if(armed) begin
     if(tl<0&&light_level==0)tl=n;
     if(tf<0&&fan_level==0)tf=n;
     if(tr<0&&!socket_on)tr=n;
   end
 end
 panel_core #(.CYCLES_PER_MS(50000),.FAN_LEVELS(3)) dut(.clk(clk),.rst(rst),.tick_ms(1'b0),
   .key_valid(key_valid),.key_cmd(key_cmd),.key_is_web(1'b0),.voice_valid(1'b0),.voice_cmd(6'd0),.voice_wake_notice(1'b0),
   .restore_valid(1'b0),.restore_scene(3'd0),.scene_profiles(88'd0),.scheduled_valid(1'b0),.scheduled_scene(2'd0),
   .light_level(light_level),.fan_level(fan_level),.socket_on(socket_on),.scene_busy(scene_busy),.save_valid(save_valid));
 task send(input [5:0] c);begin key_cmd=c;key_valid=1;@(negedge clk); key_valid=0;@(negedge clk);end endtask
 initial begin
   repeat(4)@(negedge clk);rst=0;send(45);send(6);send(10);
   if(light_level==0 || fan_level==0 || !socket_on)$fatal(1,"setup failed");
   #20000000;@(negedge clk);armed=1;send(14);
   wait(!scene_busy);@(negedge clk);
   if(tf-tl!=10000000 || tr-tf!=10000000)$fatal(1,"wrong delta %0d %0d",tf-tl,tr-tf);
   #20000000;$display("SUBMIT_SCENE_PASS cycles=%0d,%0d (RTL dispatch)",tf-tl,tr-tf);$finish;
 end
 initial begin #450000000;$fatal(1,"timeout");end
endmodule
