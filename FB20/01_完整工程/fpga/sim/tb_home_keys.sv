`timescale 1ns/1ps
module tb_home_keys;
reg clk=0,rst=1;
always #5 clk=!clk;
wire init_req;
reg init_rsp=0;
always @(posedge clk) init_rsp <= init_req;
integer pressed=-1;
wire [3:0] rows;
wire [3:0] cols=(pressed>=0 && rows[pressed/4]) ? ~(4'b0001 << (pressed%4)) : 4'b1111;
wire [1:0] key_page, light_level, living_level;
wire [3:0] room_relays;
wire [2:0] scene;
panel_logic_top #(.CLK_HZ(40000),.PWM_HZ(20000)) dut(.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk),.rst(rst),.keypad_col_n(cols),.keypad_row_drive_low(rows),
.storage_ready(1'b1),.restore_valid(1'b0),.scheduled_valid(1'b0),.setup_active(1'b0),
.review_mode(2'd0),.voice_reconfigure(1'b0),.web_valid(1'b0),.web_cmd(6'd0),
.voice_pending(1'b0),.voice_req_valid(init_req),.voice_req_ready(1'b1),.voice_rsp_valid(init_rsp),.voice_rsp_ok(1'b1),
.actuator_fault_valid(1'b0),.mp3_busy(1'b0),.mp3_done(1'b0),.mp3_error(1'b0),
.key_page(key_page),.room_relays(room_relays),.scene(scene),.light_level(light_level),.living_level(living_level));
task key(input integer position);
    @(negedge clk); pressed=position; repeat(150) @(negedge clk);
    pressed=-1; repeat(150) @(negedge clk);
endtask
task menu(input integer page);
    for(integer j=0;j<page;j++) key(15);
    if(key_page!==page) $fatal(1,"menu navigation expected=%0d actual=%0d status=%0d",page,key_page,dut.ui_status);
endtask
initial begin
    repeat(5) @(negedge clk);rst=0;
    menu(1);key(8);if(dut.wake_required!==0)$fatal(1,"key wake mode");
    menu(1);key(9);if(dut.speech_enabled!==0)$fatal(1,"key speech");
    menu(1);key(10);if(dut.oled_brightness!==2)$fatal(1,"key brightness");
    menu(1);key(6);if(room_relays!==8) $fatal(1,"kitchen only");
    menu(2);key(3);if(light_level!==3 || living_level!==0) $fatal(1,"bedroom only");
    menu(2);key(6);if(living_level!==2 || light_level!==3) $fatal(1,"living room only");
    for(integer n=0;n<8;n++)begin menu(3);key(n);repeat(16200) @(negedge clk);if(scene!==n) $fatal(1,"scene %0d",n);end
    $display("PASS: tb_home_keys (raw matrix contacts, four pages, independent outputs and eight scenes)");$finish;
end
endmodule
