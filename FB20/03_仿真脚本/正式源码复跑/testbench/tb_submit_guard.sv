`timescale 1ns/1ps

module tb_submit_guard;
reg clk=0,rst=1,key_event=0;
wire active,badge_hidden;
integer count=0;
always #5 clk=~clk;
manual_voice_protect #(.CLK_HZ(2000),.HOLD_MS(10000)) dut(.clk(clk),.rst(rst),.key_event(key_event),.active(active),.badge_hidden(badge_hidden));
initial begin
 repeat(4)@(negedge clk);rst=0;repeat(1000)@(negedge clk);
 key_event=1;@(negedge clk);key_event=0;
 while(active)begin
   // First sample is phase zero after the key; 2 cycles per equivalent ms.
   if(badge_hidden !== (count>=14000 && ((count-14000)%2000)<1000))
      $fatal(1,"badge phase mismatch @ cycle %0d hidden=%b",count,badge_hidden);
   count=count+1;@(negedge clk);
 end
 if(count!=20000)$fatal(1,"wrong duration %0d",count);
 repeat(1000)@(negedge clk);
 $display("SUBMIT_GUARD_PASS %0d cycles at 2 kHz equivalent 10s",count);$finish;
end
initial begin #250000;$fatal(1,"timeout");end
endmodule
