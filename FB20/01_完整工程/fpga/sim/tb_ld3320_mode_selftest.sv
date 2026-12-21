`timescale 1ns/1ps
module tb_ld3320_mode_selftest;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

 reg clk=0,rst=1,ld_sdo=0;
 always #10 clk=~clk;
 wire ld_cs_n,ld_sck,ld_sdi,ld_rst_n,done;
 wire [3:0] pass_mask;
 wire [1:0] mode;
 wire [7:0] last_read;
 reg [7:0] gain=8'h80;
 reg [23:0] frame;
 reg [7:0] reply;
 reg [3:0] corrupt_mask=0;
 integer six_reads=0;
 integer transactions=0;
 ld3320_mode_selftest #(.CLK_HZ(10000),.HALF_CYCLES(2),.RESET_MS(2),.SETTLE_MS(50)) dut(.*);
 initial begin repeat(3) @(negedge clk);rst=0;end
 always @(negedge ld_rst_n) begin gain=8'h80;six_reads=0;end
 // 线级寄存器模型：复位默认值来自 LD3320 简明调试步骤。
 initial forever begin
  @(negedge ld_cs_n);
  if(!ld_rst_n) $fatal(1,"SPI while chip held reset");
  frame=0;reply=0;ld_sdo=0;
  for(integer i=23;i>=0;i--) begin
   if(!mode[0] && i<8) ld_sdo=reply[i];
   @(ld_sck);#1;
   if(mode[0] && i<8) ld_sdo=reply[i];
   if(!mode[0]) frame[i]=ld_sdi;
   @(ld_sck);#1;
   if(mode[0]) frame[i]=ld_sdi;
   if(i==8) begin
    reply=0;
    if(frame[23:16]==8'h05) case(frame[15:8])
     8'h06: begin reply=six_reads==0 ? 8'h00 : 8'h87;six_reads=six_reads+1;end
     8'h35: reply=gain;
     8'hB3: reply=8'hFF;
     default: $fatal(1,"Unexpected diagnostic read address %h",frame[15:8]);
    endcase
    if(corrupt_mask[mode]) reply[0]=!reply[0];
   end
  end
  if(frame[23:16]==8'h04) begin
   if(frame[15:8]!=8'h35) $fatal(1,"Unexpected diagnostic write");
   gain=frame[7:0];
  end else if(frame[23:16]!=8'h05) $fatal(1,"Invalid SPI command");
  transactions++;
 end
 initial begin
  wait(done);#1;
  if(pass_mask!==4'b1111 || transactions!=32)
   $fatal(1,"Four-mode result %b count %0d",pass_mask,transactions);
  if(!ld_cs_n) $fatal(1,"Selftest must leave SPI idle");
  repeat(4) @(negedge clk);
  transactions=0;corrupt_mask=4'b0010;rst=1;
  repeat(3) @(negedge clk);rst=0;
  wait(!done);wait(done);#1;
  if(pass_mask!==4'b1101 || transactions!=25)
   $fatal(1,"Mismatch rejection/early-abort result %b count %0d",pass_mask,transactions);
  $display("PASS: tb_ld3320_mode_selftest (reset defaults 06/35/B3, four modes, write-read, reject mismatches)");
  $finish;
 end
 initial #500000 $fatal(1,"Selftest watchdog");
endmodule
