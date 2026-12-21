`timescale 1ns/1ps
module tb_three_end;
 localparam integer HZ=1152000, BIT=10;
 reg clk=0,rst=1,web_rx=1,voice_rx=1;
 always #10 clk=~clk;
 wire web_valid,web_tx,awake,required,busy,speech_enabled,muted,asr_config_synced;
 wire [1:0] oled_brightness;
 wire [5:0] web_cmd;
 wire config_tx;
 wire [3:0] relays,status;
 wire [1:0] bedroom,living,fan;
 wire [2:0] scene;
 home_web_bridge #(.CLK_HZ(HZ)) bridge(
 .clk(clk),.rst(rst),.rx(web_rx),.tx(web_tx),.cmd_valid(web_valid),.cmd(web_cmd),
 .relays(relays),.bedroom(bedroom),.living(living),.fan(fan),.scene(scene),
 .ui_status(status),.busy(busy),.store_error(1'b0),.wake_required(required),.voice_awake(awake),.speech_enabled(speech_enabled),.muted(muted),
 .oled_brightness(oled_brightness),.asr_config_synced(asr_config_synced),
 .time_bcd(24'h123456),.time_valid(1'b1),.calendar_valid(1'b1),.timer_table(57'd0),
 .setup_mode(2'd0),.setup_slot(2'd0),.setup_field(2'd0),.setup_scene(2'd0),.setup_enabled(1'b0),.setup_time(24'd0),
 .seconds_left(4'd0),.rtc_editor_busy(1'b0),.rtc_result_id(8'd0),.rtc_result(3'd0),
 .remote_rtc_valid(),.remote_id(),.remote_op(),.remote_slot(),.remote_hour(),.remote_minute(),.remote_second(),.remote_config());
 panel_ld3320_top #(.CLK_HZ(HZ),.ASRPRO_BACKEND(1),.FAN_LEVELS(3)) controller(.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk),.rst(rst),.web_valid(web_valid),.web_cmd(web_cmd),.keypad_col_n(4'b1111),
 .ld_sdi(config_tx),.ld_irq_n(1'b1),.ld_sdo(voice_rx),.fan_running(1'b0),.restore_valid(1'b0),
 .restore_scene(3'd0),.storage_ready(1'b1),.scene_profiles(88'd0),
 .actuator_fault_valid(1'b0),.scheduled_valid(1'b0),.setup_active(1'b0),
 .scheduled_scene(2'd0),.warning_beep(2'd0),.review_mode(2'd0),
 .voice_reconfigure(1'b0),.tune_values(72'd0),.room_relays(relays),
 .light_level(bedroom),.living_level(living),.fan_level(fan),.scene(scene),
 .ui_status(status),.scene_busy(busy),.wake_required(required),.voice_awake(awake),.speech_enabled(speech_enabled),.muted(muted),
 .oled_brightness(oled_brightness),.asr_config_synced(asr_config_synced));
 wire byte_valid,byte_error;wire [7:0] byte_data;
 uart_rx_8n1 #(.CLK_HZ(HZ),.BAUD(115200)) observer(
 .clk(clk),.rst(rst),.rx(web_tx),.data_valid(byte_valid),.data(byte_data),.frame_error(byte_error));
 wire config_byte_valid,config_error;wire [7:0] config_byte;
 uart_rx_8n1 #(.CLK_HZ(HZ),.BAUD(115200)) config_observer(
 .clk(clk),.rst(rst),.rx(config_tx),.data_valid(config_byte_valid),.data(config_byte),.frame_error(config_error));
 always @(posedge clk)if(config_byte_valid)$display("CONFIGBYTE:%02x",config_byte);
 always @(posedge clk) if(controller.panel.setting_valid && !muted)
  if(controller.panel.outputs.beep_request!==2'd1)$fatal(1,"accepted settings must request a single beep");
 reg [1:0] quiet_brightness;
 reg manual_valid=0;reg [5:0] manual_cmd=0;
 integer count=0;
 always @(posedge clk) begin
  if(byte_error) $fatal(1,"bad FPGA TX UART framing");
  if(byte_valid) begin $display("WIREBYTE:%02x",byte_data);count=count+1;end
 end
 task octet(input bit voice,input [7:0] b);
  @(negedge clk);if(voice)voice_rx=0;else web_rx=0;
  repeat(BIT) @(negedge clk);
  for(integer j=0;j<8;j++)begin
   if(voice)voice_rx=b[j];else web_rx=b[j];repeat(BIT) @(negedge clk);
  end
  if(voice)voice_rx=1;else web_rx=1;repeat(BIT) @(negedge clk);
 endtask
 task command(input bit voice,input [7:0] cmd,input bit bad=0);
  octet(voice,8'hA5);octet(voice,cmd);octet(voice,8'hA5^cmd^bad);
  repeat(200) @(negedge clk);
 endtask
 task keypress(input [5:0] c);
  @(negedge clk);manual_cmd=c;manual_valid=1;
  @(negedge clk);manual_valid=0;
  repeat(8) @(negedge clk);
 endtask
 initial begin
  force controller.panel.key_valid=manual_valid;
  force controller.panel.key_cmd=manual_cmd;
  repeat(10) @(negedge clk);rst=0;
  repeat(HZ/8) @(negedge clk); // adapter initialization (100 logical ms)
  command(0,40,1);if(relays!==0)$fatal(1,"bad checksum changed relays");
  command(0,40);if(relays!==8)$fatal(1,"web kitchen on failed");
  command(1,48);if(living!==0)$fatal(1,"sleeping voice command executed");
  command(1,1);if(!awake)$fatal(1,"wake did not open window");
  command(1,48);if(living!==2)$fatal(1,"ASR living level2 failed");
  command(1,41);if(relays!==8)$fatal(1,"web manual lock bypassed by voice");
  command(0,41);if(relays!==0)$fatal(1,"web kitchen off failed");
  command(0,57);if(required || !awake)$fatal(1,"always-on mode failed");
  if(status==4)$fatal(1,"command57 leaked into core");
  command(1,44);if(bedroom!==2)$fatal(1,"always-on voice command failed");
  command(0,57);if(!required || awake)$fatal(1,"required mode failed");
  command(1,49);if(living!==2)$fatal(1,"voice command outside window executed");
  command(1,58);if(required)$fatal(1,"voice always-on config failed while asleep");if(controller.last_voice!=58)$fatal(1,"mode command text missing");
  command(1,61);if(speech_enabled)$fatal(1,"voice speech off failed");if(controller.last_voice!=61)$fatal(1,"speech command text missing");
  command(0,62);if(!speech_enabled)$fatal(1,"web speech on failed");
  command(0,63);if(oled_brightness!==2)$fatal(1,"web brightness failed");
  command(1,59);if(!required||awake)$fatal(1,"voice required config failed");
  if(asr_config_synced)$fatal(1,"configuration confirmed without ACK");
  octet(1,8'hC4);octet(1,8'h05);octet(1,8'hC1);
  repeat(200) @(negedge clk);if(!asr_config_synced)$fatal(1,"configuration ACK missing");
  if(status==4)$fatal(1,"ACK became business command");
  repeat(HZ/4) @(negedge clk);
  if(count<40)$fatal(1,"no FPGA state snapshot");
  keypress(16);keypress(13);if(required)$fatal(1,"keypad mode toggle not shared");
  keypress(16);keypress(12);if(speech_enabled)$fatal(1,"keypad speech toggle not shared");
  keypress(16);keypress(14);if(oled_brightness!==3)$fatal(1,"keypad brightness not shared");
  // A keypad settings action must not replace the simultaneous web device command.
  keypress(16);
  @(negedge clk);
  force controller.panel.web_valid_r=1'b1;
  force controller.panel.web_cmd_r=6'd40;
  manual_cmd=14;manual_valid=1;
  @(negedge clk);
  manual_valid=0;
  force controller.panel.web_valid_r=1'b0;
  repeat(8) @(negedge clk);
  release controller.panel.web_valid_r;
  release controller.panel.web_cmd_r;
  if(relays!==8 || oled_brightness!==0)$fatal(1,"mixed setting/device arbitration selected the wrong command");
  command(0,41);
  command(0,62);if(!speech_enabled)$fatal(1,"web did not restore keypad speech state");
  command(1,59);if(!required)$fatal(1,"voice did not restore keypad mode state");
  command(1,57);if(controller.last_voice!=57)$fatal(1,"mode toggle text missing");
  command(1,60);if(controller.last_voice!=60)$fatal(1,"speech toggle text missing");
  command(1,58);command(1,18);command(1,18);command(1,18);
  if(!controller.quiet_active)$fatal(1,"three rejections did not enter quiet");
  if(controller.requested_flags[2]!==1'b0)$fatal(1,"quiet did not suppress ASR speech output");
  quiet_brightness=oled_brightness;command(1,63);
  if(oled_brightness!=quiet_brightness)$fatal(1,"voice setting bypassed quiet");
  command(1,52);if(busy)$fatal(1,"voice scene bypassed quiet");
  command(0,63);if(oled_brightness==quiet_brightness)$fatal(1,"manual web setting blocked by quiet");
  $display("PASS: tb_three_end (web/ASR UART, keypad settings router, shared state, lock, wake, state UART)");$finish;
 end
 initial begin #20000000;$fatal(1,"watchdog");end
endmodule
