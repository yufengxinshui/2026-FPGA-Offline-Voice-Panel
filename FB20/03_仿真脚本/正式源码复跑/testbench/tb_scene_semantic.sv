
`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_scene_semantic;
localparam HZ=100000,BAUD=10000;
reg clk=0,rst=1;always #5 clk=~clk;
reg key_valid=0,voice_valid=0,key_is_web=0,acoustic=0,speech=1,manual=0;
reg [5:0] key_cmd=0;reg [6:0] voice_cmd=0;
wire [1:0] light_level,fan_level,beep_request;wire [3:0] room_relays,ui_status;wire [2:0] scene,save_scene;
wire scene_busy,save_valid,quiet_active,tx; wire [6:0] confirm_mask;
panel_core #(.CYCLES_PER_MS(1),.FAN_LEVELS(3),.FACTORY_PROFILES(`PANEL_FACTORY_PROFILES)) core(
 .clk(clk),.rst(rst),.tick_ms(1'b1),.voice_wake_notice(1'b0),.key_valid(key_valid),.key_is_web(key_is_web),
 .voice_valid(voice_valid),.key_cmd(key_cmd),.voice_cmd(voice_cmd),.restore_valid(1'b0),.restore_scene(3'd0),
 .scene_profiles(88'd0),.scheduled_valid(1'b0),.scheduled_scene(3'd0),.scheduled_devices(3'd0),.scheduled_device_cmds(18'd0),
 .light_level(light_level),.fan_level(fan_level),.room_relays(room_relays),.scene(scene),.scene_busy(scene_busy),.save_valid(save_valid),.save_scene(save_scene),.ui_status(ui_status),.beep_request(beep_request),.quiet_active(quiet_active),.confirm_mask(confirm_mask));
asr_control_tx #(.CLK_HZ(HZ),.BAUD(BAUD)) sender(.clk(clk),.rst(rst),.flags({acoustic,manual,speech&&!quiet_active,2'b11}),
 .result_valid(1'b0),.result_data(4'd0),.scene_valid(save_valid && speech && !quiet_active),.scene_id(save_scene),
 .volume_valid(1'b0),.volume_data(8'd0),.volume_ready(),.tx(tx),.ext_valid(1'b0),.ext_frame(64'd0),.ext_ready());
wire valid,err;wire [7:0] data;
uart_rx_8n1 #(.CLK_HZ(HZ),.BAUD(BAUD)) receiver(.clk(clk),.rst(rst),.rx(tx),.data_valid(valid),.frame_error(err),.data(data));
integer commits=0,announces=0, configs=0, phase=0;reg [7:0] header,payload;reg [2:0] last_scene;
reg saw_acoustic=0;
always @(posedge clk) if(!rst)begin
 if(save_valid) commits<=commits+1;
 if(err)$fatal(1,"UART framing");
 if(valid)begin
  case(phase)
   0:begin header<=data;phase<=1;end
   1:begin payload<=data;phase<=2;end
   2:begin
     if(data!==(header^payload))$fatal(1,"UART XOR failed");
     if(header==8'hC8)begin
       if(commits<=announces)$fatal(1,"C8 before scene completion");
       announces<=announces+1;last_scene<=payload[2:0];
     end
     if(header==8'hC3)begin configs<=configs+1;if(payload[4])saw_acoustic<=1;end
     phase<=0;
   end
  endcase
 end
end
task send(input [6:0] c);
 @(negedge clk);voice_valid=1;voice_cmd=c;
 @(negedge clk);voice_valid=0;
endtask
initial begin
 repeat(4)@(negedge clk);rst=0;
 repeat(400)@(negedge clk);if(configs==0||announces!=0)$fatal(1,"startup incorrectly announced");
 acoustic=1;repeat(400)@(negedge clk);if(!saw_acoustic)$fatal(1,"missing acoustic bit");
 acoustic=0;
 send(`CMD_AWAY);repeat(199)@(negedge clk);
 if(announces!=0 || !scene_busy)$fatal(1,"scene announcement early");
 repeat(210)@(negedge clk);if(commits!=1 || scene!=2 || scene_busy)$fatal(1,"scene completion wrong");
 repeat(500)@(negedge clk);if(announces!=1 || last_scene!=2)$fatal(1,"C8 scene wrong");
 send(`CMD_NORMAL);repeat(410)@(negedge clk);repeat(500)@(negedge clk);
 if(announces!=2 || last_scene!=0)$fatal(1,"normal scene not announced");
 manual=1;send(`CMD_SLEEP);repeat(410)@(negedge clk);repeat(500)@(negedge clk);
 if(announces!=2)$fatal(1,"manual protected scene announced");
 manual=0;send(`CMD_NORMAL);repeat(410)@(negedge clk);repeat(500)@(negedge clk);
 begin reg[1:0] old_light,old_fan;reg[3:0] old_relays;old_light=light_level;old_fan=fan_level;old_relays=room_relays;
 send(`CMD_UNSUPPORTED);if(ui_status!=`UI_UNSUPPORTED||beep_request!=2||quiet_active)$fatal(1,"first unsupported feedback wrong");
 send(`CMD_UNSUPPORTED);if(ui_status!=`UI_UNSUPPORTED||quiet_active)$fatal(1,"second unsupported feedback wrong");
 send(`CMD_UNSUPPORTED);if(!quiet_active||ui_status!=`UI_QUIET)$fatal(1,"third unsupported failed quiet");
 if(light_level!=old_light||fan_level!=old_fan||room_relays!=old_relays)$fatal(1,"unsupported actuated device");
 repeat(4999)@(negedge clk);
 if(!quiet_active)$fatal(1,"semantic quiet shorter than 5s");
 @(negedge clk);if(quiet_active)$fatal(1,"semantic quiet longer than 5s");
 send(`CMD_UNSUPPORTED);send(`CMD_UNSUPPORTED);
 send(`CMD_UNRECOGNIZED);
 if(quiet_active||ui_status!=`UI_UNKNOWN||beep_request!=2)$fatal(1,"mixed class counted or missed double beep");
 send(`CMD_UNRECOGNIZED);if(quiet_active)$fatal(1,"early acoustic quiet");
 send(`CMD_LIGHT_OFF);old_light=light_level;
 send(`CMD_UNRECOGNIZED);if(quiet_active)$fatal(1,"valid speech did not reset reject streak");
 send(`CMD_UNRECOGNIZED);if(quiet_active)$fatal(1,"two became three");
 send(`CMD_UNRECOGNIZED);
 if(!quiet_active||ui_status!=`UI_QUIET||beep_request!=2)$fatal(1,"acoustic triple missing");
 send(`CMD_LIGHT_ON);if(light_level!=old_light)$fatal(1,"quiet allowed speech");
 repeat(4997)@(negedge clk);
 if(!quiet_active)$fatal(1,"acoustic quiet shorter than 5s");
 @(negedge clk);if(quiet_active)$fatal(1,"acoustic quiet longer than 5s");
 send(`CMD_LIGHT_ON);if(light_level==old_light||beep_request!=1)$fatal(1,"voice missing on recovery");
 $display("PASS separate semantic vs acoustic streaks, correct command resets, double beep, exact 5000ms quiet, recovery single beep");
 end
 $display("PASS C8 after actual scene completion, acoustic C3 flag, manual suppression, distinct unsupported UI and three invalid semantic commands -> quiet without actuation");
 $finish;
end
initial begin #300000;$fatal(1,"watchdog");end
endmodule
