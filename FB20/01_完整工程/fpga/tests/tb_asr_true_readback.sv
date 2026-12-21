`timescale 1ns/1ps
module tb_asr_true_readback;
localparam integer HZ=1152000,BIT=10;
reg clk=0,rst=1,rx=1,inhibit=0;
always #5 clk=~clk;
reg [9:0] tick_count=0;
wire tick_ms=tick_count==999;
always @(posedge clk)if(tick_ms || rst)tick_count<=0;else tick_count<=tick_count+1'b1;
wire rv,re;wire [7:0] rb;
uart_rx_8n1 #(.CLK_HZ(HZ)) input_wire(.clk(clk),.rst(rst),.rx(rx),.data_valid(rv),.data(rb),.frame_error(re));
wire lv;wire [7:0] lb;
wire tv,tr,commit,fault,healthy,tx;
wire [63:0] tf;
wire [7:0] value;
home8_asr_readback #(.READ_MS(8),.HELLO_MS(25)) dut(.clk(clk),.rst(rst),.tick_ms(tick_ms),.inhibit(inhibit),
 .uart_valid(rv),.uart_error(re),.uart_byte(rb),.config_expected(4'd3),.legacy_valid(lv),.legacy_byte(lb),
 .tx_valid(tv),.tx_frame(tf),.tx_ready(tr),.commit(commit),.committed(value),.fault(fault),.healthy(healthy));
asr_control_tx #(.CLK_HZ(HZ)) output_wire(.clk(clk),.rst(rst),.flags(5'd3),.scene_valid(1'b0),.scene_id(3'd0),.result_valid(1'b0),.result_data(4'd0),
 .volume_valid(1'b0),.volume_data(8'd0),.volume_ready(),.ext_valid(tv),.ext_frame(tf),.ext_ready(tr),.tx(tx));
wire ov,oe;wire [7:0] ob;
uart_rx_8n1 #(.CLK_HZ(HZ)) observer(.clk(clk),.rst(rst),.rx(tx),.data_valid(ov),.data(ob),.frame_error(oe));
function automatic [7:0] crc8(input [55:0] body);
 reg [7:0] x;
 begin
  x=0;
  for(integer i=55;i>=0;i--)begin
   if(x[7]^body[i])x=(x<<1)^8'h07;
   else x=x<<1;
  end
  crc8=x;
 end
endfunction
reg [63:0] seen[0:159],holding;
integer n=0,cursor=0,w=0,legacy=0,applied=0,resets=0;
integer fan_on=0,timer_save=0;
always @(posedge clk) begin
 if(commit)begin
  applied<=applied+1;
  if(value==6)fan_on<=fan_on+1;
  if(value==8'h8D)timer_save<=timer_save+1;
 end
 if(lv)legacy<=legacy+1;
 if(oe)$fatal(1,"outbound UART framing error");
 if(ov)begin
  if(w==0)begin
   if(ob==8'hB9)begin holding<={56'd0,ob};w<=1;end
   else if(ob==8'hC3 || ob==8'hC5 || ob==8'hC6)w<=10;
  end else if(w==10)w<=11;
  else if(w==11)w<=0;
  else begin
   holding<={holding[55:0],ob};
   if(w==7)begin
    seen[n]<={holding[55:0],ob};n<=n+1;w<=0;
    if(holding[47:40]==4)resets<=resets+1;
    if(crc8(holding[55:0])!==ob)$fatal(1,"TX corrupt CRC");
   end else w<=w+1;
  end
 end
end
task octet(input [7:0] data);
 @(negedge clk); rx=0; repeat(BIT)@(negedge clk);
 for(integer b=0;b<8;b++)begin rx=data[b];repeat(BIT)@(negedge clk);end
 rx=1;repeat(BIT)@(negedge clk);
endtask
task send(input [7:0] typ,s,lo,hi,token,value,input bit corrupt=0);
 reg [55:0] p;
 begin p={8'hB8,typ,s,lo,hi,token,value};
 for(integer b=6;b>=0;b--)octet(p[8*b+:8]);octet(crc8(p)^{7'd0,corrupt});
 repeat(20)@(negedge clk);
 end
endtask
task config_ack;
 octet(8'hC4);octet(3);octet(8'hC7);repeat(20)@(negedge clk);
endtask
task expect_request(input [7:0] typ,input [15:0] seq,output reg [7:0] session,tok);
 reg [63:0] f;
 integer max;
 begin
  max=0;while(n<=cursor && max<65000)begin @(negedge clk);max=max+1;end
  if(n<=cursor)$fatal(1,"timeout waiting TX type %0d",typ);
  f=seen[cursor];cursor=cursor+1;
  if(f[55:48]!=typ || {f[31:24],f[39:32]}!=seq)$fatal(1,"unexpected TX %h",f);
  session=f[47:40];tok=f[23:16];
 end
endtask
reg [7:0] s,a,b,c,old_s,old_t,unused;
task bind_all;
 reg [7:0] wt,rt,channel;
 begin
  for(integer i=0;i<12;i++) begin
   if(healthy)$fatal(1,"link enabled with partial runtime vocabulary");
   expect_request(9,{i[7:0],i[7:0]+8'd2},channel,wt);
   if(channel!=s || seen[cursor-1][15:8]!=i+2)$fatal(1,"bad word binding");
   send(10,s,i+2,i,wt,i+2);
   expect_request(11,{i[7:0],8'd0},channel,rt);
   if(channel!=s || seen[cursor-1][15:8]!=0 || wt==rt)$fatal(1,"lookup did not challenge by slot alone");
   send(12,s,i+2,i,rt,i+2);
  end
 end
endtask
task check_special(input [7:0] serial,code);
 integer ref_count;
 begin
  ref_count=applied;
  send(1,s,serial,0,0,code);expect_request(2,{8'd0,serial},s,a);
  send(3,s,serial,0,a,code);expect_request(2,{8'd0,serial},s,b);
  if(applied!=ref_count || a==b)$fatal(1,"special committed early");
  send(3,s,serial,0,b,code);
  if(applied!=ref_count+1 || value!=code)$fatal(1,"special missing after dual verification");
 end
endtask
initial begin
 repeat(10)@(negedge clk);rst=0;
 expect_request(6,0,s,a);
 send(7,s,0,0,a,1);
 if(healthy)$fatal(1,"ready without post-HELLO config");
 config_ack();
 // Wrong action read back with a valid CRC: never connect, re-run a clean handshake.
 expect_request(9,2,s,a);send(10,s,2,0,a,2);expect_request(11,0,s,b);
 send(12,s,2,0,b,3);
 if(healthy||!fault)$fatal(1,"bad runtime table accepted");
 expect_request(6,0,s,a);send(7,s,0,0,a,1);config_ack();
 expect_request(9,2,s,a); // no ACK, autostart next challenge
 expect_request(6,0,s,a);send(7,s,0,0,a,1);config_ack();
 bind_all();if(!healthy||fault)$fatal(1,"clean handshake did not enable link");
 send(1,s,1,0,0,6);
 expect_request(2,1,s,a);
 send(3,s,1,0,a,6);
 if(applied!=0)$fatal(1,"first independent response already actuated");
 expect_request(2,1,s,b);
 if(a==b)$fatal(1,"distinct attempt tokens reused");
 send(3,s,1,0,a,6);
 if(applied!=0)$fatal(1,"stale first reply accepted as second");
 send(3,s,1,0,b,6);
 if(applied!=1||fan_on!=1)$fatal(1,"normal result not delivered exactly once");
 send(1,s,1,0,0,6);send(3,s,1,0,b,6);
 if(applied!=1||n!=cursor)$fatal(1,"duplicate result replay");
 // Test recovery on the third try: bad CRC -> no reply timeout -> matched two reads.
 send(1,s,2,0,0,8'h8D);expect_request(2,2,s,a);
 send(3,s,2,0,a,8'h8D,1);expect_request(2,2,s,b);
 expect_request(2,2,s,c);
 send(3,s,2,0,c,8'h8D);expect_request(2,2,s,a);
 if(applied!=1)$fatal(1,"retry first match actuated");
 send(3,s,2,0,a,8'h8D);
 if(applied!=2||timer_save!=1||fault||!healthy)$fatal(1,"two-failure recovery / RTC route tag");
 // Three distinct failed replies: wrong value, explicit missing, timeout.
 send(1,s,3,0,0,6);expect_request(2,3,s,a);
 send(3,s,3,0,a,7);expect_request(2,3,s,b);
 send(8,s,3,0,b,0);expect_request(2,3,s,c);
 expect_request(4,3,old_s,old_t);
 if(!fault||healthy||applied!=2||resets!=1)$fatal(1,"failed closed/reset one shot");
 send(7,old_s,0,0,old_t,1);config_ack();
 repeat(35000)@(negedge clk);
 if(!fault||healthy||n!=cursor||resets!=1)$fatal(1,"stale READY or timed repeated reset");
 send(5,0,0,0,0,1);expect_request(6,0,s,a);
 if(s==old_s)$fatal(1,"session did not change after real BOOT");
 config_ack();if(!fault||healthy)$fatal(1,"config alone cleared fault");
 send(7,s,0,0,a,1);
 bind_all();
 if(fault||!healthy)$fatal(1,"post-boot challenge+config did not resume");
 // Guard drops ANN without altering link or starting a read/reset.
 inhibit=1;send(1,s,1,0,0,6);if(n!=cursor||applied!=2)$fatal(1,"guard accepted request");
 inhibit=0;send(1,s,1,0,0,6);if(n!=cursor)$fatal(1,"guard replayed after release");
 send(1,s,8'hE8,0,0,6);expect_request(2,16'h00E8,s,a);
 inhibit=1;send(3,s,8'hE8,0,a,6);inhibit=0;
 if(applied!=2||fault||resets!=1)$fatal(1,"guard in-flight result fault/actuation");
 if(legacy!=15)$fatal(1,"typed payload leaked into legacy lane legacy=%0d",legacy);
 send(1,s,8'hE9,0,0,73);expect_request(2,16'h00E9,s,a);
 send(3,s,8'hE9,0,a,73);expect_request(2,16'h00E9,s,b);
 if(applied!=2||a==b)$fatal(1,"semantic first read applied");
 send(3,s,8'hE9,0,b,73);
 if(applied!=3||value!=73||fault)$fatal(1,"semantic readback route failed");
 check_special(8'hEA,1);check_special(8'hEB,18);
 $display("PASS 12 SDK bindings by independent slot read, mismatch/timeout restart, full reload after boot, dual wake/reject");
 $display("PASS real UART independent reads, duplicate isolation, retry2, fault3 fail-closed, one reset, boot challenge+config, guard, RTC tag");
 $finish;
end
initial begin #4000000;$fatal(1,"watchdog");end
endmodule
