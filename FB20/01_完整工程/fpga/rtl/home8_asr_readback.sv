`timescale 1ns/1ps
// Full-frame arbitration over the existing ASR UART. The FPGA never substitutes its
// ANN register for a response. Every independent READ has a distinct attempt token.
module home8_asr_readback #(
 parameter integer READ_MS=65, parameter integer HELLO_MS=350,
 // Enable bits for canonical SDK lexemes 2..13. Zero disables all aliases.
 parameter [11:0] ENABLE_WORDS=12'hfff,
 parameter bit DEMO_SEQUENCE_ENABLE=1,
 parameter integer DEMO_WINDOW_MS=15000
)(
 input wire clk,rst,tick_ms,inhibit,
 input wire uart_valid,uart_error,input wire [7:0] uart_byte,
 input wire [3:0] config_expected,
 output reg legacy_valid,output reg [7:0] legacy_byte,
 output wire tx_valid,output wire [63:0] tx_frame,input wire tx_ready,
 output reg commit,output reg [7:0] committed,
 output reg fault, output wire healthy
);
 localparam [3:0] HELLO_SEND=0,HELLO_WAIT=1,LISTEN=2,READ_SEND=3,READ_WAIT=4,RESET_SEND=5,WAIT_BOOT=6,
                  BIND_SEND=7,BIND_WAIT=8,LOOKUP_SEND=9,LOOKUP_WAIT=10;
 localparam [7:0] ANN=1, READ=2, RESULT=3, RESET=4, BOOT=5, HELLO=6, READY=7, MISSING=8,
                  WORD_BIND=9,WORD_BOUND=10,WORD_LOOKUP=11,WORD_ENTRY=12;
 reg [3:0] word_index;
 wire [7:0] word_id=8'd2+{4'b0,word_index};
 wire [7:0] word_action=ENABLE_WORDS[word_index] ? word_id : 8'd0;
 wire [15:0] word_key={4'b0,word_index,word_id};
 localparam integer TIMER_W=$clog2((READ_MS>HELLO_MS?READ_MS:HELLO_MS)+2);
 reg [3:0] state;
 reg [TIMER_W-1:0] timer;
 reg [7:0] session,token,expected;
 reg [15:0] pending_seq,last_seq;
 reg seen_seq,passed_first,config_ok,ready_ok;
 reg [1:0] failures;
 // Explicit controlled fault exercise: unsupported-device, digit 3, confirm.
 // Only twice-verified ASR results advance this bounded sequence. No fault is
 // synthesized directly; on completion a genuine read for an absent seq is sent.
 reg [1:0] demo_stage;
 reg [$clog2(DEMO_WINDOW_MS+1)-1:0] demo_left;

 function automatic [7:0] crc_step(input [7:0] previous,input [7:0] data);
  reg [7:0] x;
  begin x=previous^data;for(integer b=0;b<8;b++)x=(x<<1)^(x[7]?8'h07:8'h00);crc_step=x;end
 endfunction
 function automatic [7:0] crc_frame(input [55:0] data);
  reg [7:0] c;
  begin c=0;for(integer b=6;b>=0;b--)c=crc_step(c,data[8*b+:8]);crc_frame=c;end
 endfunction
 wire [7:0] request_type=(state==HELLO_SEND ? HELLO : state==RESET_SEND ? RESET :
                         state==BIND_SEND ? WORD_BIND : state==LOOKUP_SEND ? WORD_LOOKUP : READ);
 wire [15:0] wire_seq=state==HELLO_SEND ? 16'd0 : state==BIND_SEND ? word_key :
                      state==LOOKUP_SEND ? {4'b0,word_index,8'd0} : pending_seq;
 wire [55:0] tx_data={8'hB9,request_type,session,wire_seq[7:0],wire_seq[15:8],token,
                       state==HELLO_SEND ? 8'd1 : state==RESET_SEND ? 8'hA7 : state==BIND_SEND ? word_action : 8'd0};
 assign tx_frame={tx_data,crc_frame(tx_data)};
 assign tx_valid=(state==HELLO_SEND || (state==READ_SEND && !inhibit) || state==RESET_SEND ||
                   state==BIND_SEND || state==LOOKUP_SEND);
 assign healthy=(state==LISTEN || state==READ_SEND || state==READ_WAIT) && !fault;

 // The legacy decoders receive only bytes from known legacy three-byte frames.
 // Payload/token/CRC bytes from typed frames never masquerade as A5, D5, C4 or E8.
 reg [2:0] typed_left;
 reg [1:0] legacy_left;
 reg [2:0] idle_age;
 reg [55:0] typed_body;
 reg [7:0] typed_crc,old_header,old_value;
 reg typed_received,typed_good,cfg_frame;
 reg [3:0] cfg_flags;
 always @(posedge clk)begin
  if(rst)begin
   typed_left<=0;legacy_left<=0;idle_age<=0;typed_body<=0;typed_crc<=0;
   old_header<=0;old_value<=0;typed_received<=0;typed_good<=0;
   cfg_frame<=0;cfg_flags<=0;legacy_valid<=0;legacy_byte<=0;
  end else begin
   typed_received<=0;legacy_valid<=0;cfg_frame<=0;
   if(uart_error)begin typed_left<=0;legacy_left<=0;idle_age<=0;end
   else if(uart_valid)begin
    idle_age<=0;
    if(typed_left!=0)begin
     typed_left<=typed_left-1'b1;
     if(typed_left==1)begin typed_received<=1;typed_good<=uart_byte==typed_crc;end
     else begin typed_body<={typed_body[47:0],uart_byte};typed_crc<=crc_step(typed_crc,uart_byte);end
    end else if(legacy_left!=0)begin
     legacy_valid<=1;legacy_byte<=uart_byte;legacy_left<=legacy_left-1'b1;
     if(legacy_left==2)old_value<=uart_byte;
     else if(old_header==8'hC4 && old_value[7:4]==0 && uart_byte==(old_value^old_header))begin
      cfg_frame<=1;cfg_flags<=old_value[3:0];
     end
    end else if(uart_byte==8'hB8)begin
     typed_left<=7;typed_body<={48'd0,uart_byte};typed_crc<=crc_step(0,uart_byte);
    end else if(uart_byte==8'hA5 || uart_byte==8'hD5 || uart_byte==8'hC4 || uart_byte==8'hC7 || uart_byte==8'hE8)begin
     legacy_left<=2;old_header<=uart_byte;legacy_valid<=1;legacy_byte<=uart_byte;
    end
   end else if(tick_ms && (legacy_left!=0 || typed_left!=0))begin
    if(idle_age==3'd6)begin typed_left<=0;legacy_left<=0;idle_age<=0;end
    else idle_age<=idle_age+1'b1;
   end
  end
 end
 wire [7:0] kind=typed_body[47:40], incoming_session=typed_body[39:32];
 wire [15:0] seq={typed_body[23:16],typed_body[31:24]};
 wire [7:0] incoming_token=typed_body[15:8],value=typed_body[7:0];
 wire [15:0] forward=seq-last_seq;
 wire new_seq=!seen_seq || (forward!=0 && !forward[15]);
 wire allowed=value[7] ? (value>=8'h81 && value<=8'h8D) :
                          (value>=1 && value<=73 && value!=19 && value!=20);
 wire word_response=typed_received && incoming_session==session && incoming_token==token &&
                    ((state==BIND_WAIT && kind==WORD_BOUND) ||
                     (state==LOOKUP_WAIT && kind==WORD_ENTRY));
 wire start_packet=typed_received && typed_good && kind==BOOT && incoming_session==0 &&
                    seq==0 && incoming_token==0 && value==1;
 wire matching_read=typed_received && (kind==RESULT || kind==MISSING) &&
                    incoming_session==session && seq==pending_seq && incoming_token==token;
 task automatic next_attempt_failed;
  begin
   if(failures==2)begin
    fault<=1;failures<=3;token<=token+1'b1;state<=RESET_SEND;
   end else begin
    failures<=failures+1'b1;token<=token+1'b1;state<=READ_SEND;
   end
  end
 endtask
 task automatic begin_hello;
  begin
   word_index<=0;session<=session==255 ? 8'd1 : session+1'b1;token<=token+1'b1;state<=HELLO_SEND;
   config_ok<=0;ready_ok<=0;seen_seq<=0;passed_first<=0;failures<=0;demo_stage<=0;demo_left<=0;
  end
 endtask
 always @(posedge clk)begin
  if(rst)begin
   state<=HELLO_SEND;timer<=0;word_index<=0;session<=1;token<=1;expected<=0;
   pending_seq<=0;last_seq<=0;seen_seq<=0;passed_first<=0;
   config_ok<=0;ready_ok<=0;failures<=0;commit<=0;committed<=0;fault<=0;demo_stage<=0;demo_left<=0;
  end else begin
   commit<=0;
   if(inhibit)begin demo_stage<=0;demo_left<=0;end
   else if(tick_ms && demo_left!=0)begin
    demo_left<=demo_left-1'b1;
    if(demo_left==1)demo_stage<=0;
   end
   if(start_packet && (state==WAIT_BOOT || healthy || state>=BIND_SEND))begin
    if(state==READ_WAIT || state==READ_SEND)fault<=1;
    begin_hello();
   end else case(state)
    HELLO_SEND:if(tx_ready)begin state<=HELLO_WAIT;timer<=0;config_ok<=0;ready_ok<=0;end
    HELLO_WAIT:begin
     if(cfg_frame)config_ok<=cfg_flags==config_expected;
     if(typed_received && typed_good && kind==READY && incoming_session==session &&
        seq==0 && incoming_token==token && value==1)ready_ok<=1;
     if(config_ok && ready_ok)begin
      word_index<=0;token<=token+1'b1;state<=BIND_SEND;
     end
     else if(tick_ms)begin
      if(timer==HELLO_MS-1)begin begin_hello();end
      else timer<=timer+1'b1;
     end
    end
    // Never enter LISTEN solely on a HELLO/configuration ACK. A second
    // transaction reads each runtime entry by index without echoing its ID.
    BIND_SEND, LOOKUP_SEND:if(tx_ready)begin
     state<=state==BIND_SEND ? BIND_WAIT : LOOKUP_WAIT;timer<=0;
    end
    BIND_WAIT, LOOKUP_WAIT:begin
     if(word_response)begin
      if(!typed_good || seq!=word_key || value!=word_action)begin
       fault<=1;begin_hello();
      end else if(state==BIND_WAIT)begin
       token<=token+1'b1;state<=LOOKUP_SEND;
      end else if(word_index==11)begin
       state<=LISTEN;fault<=0;
      end else begin
       word_index<=word_index+1'b1;token<=token+1'b1;state<=BIND_SEND;
      end
     end else if(tick_ms)begin
      if(timer==READ_MS-1)begin fault<=1;begin_hello();end
      else timer<=timer+1'b1;
     end
    end
    LISTEN:if(typed_received && typed_good && kind==ANN && incoming_session==session &&
             incoming_token==0 && allowed && new_seq)begin
     seen_seq<=1;last_seq<=seq;
     if(!inhibit)begin
      pending_seq<=seq;expected<=value;token<=token+1'b1;passed_first<=0;failures<=0;state<=READ_SEND;
     end
    end
    READ_SEND:if(inhibit)state<=LISTEN;
              else if(tx_ready)begin state<=READ_WAIT;timer<=0;end
    READ_WAIT:if(inhibit)state<=LISTEN;
              else if(matching_read)begin
               if(typed_good && kind==RESULT && value==expected)begin
                failures<=0;
                if(passed_first)begin
                 if(DEMO_SEQUENCE_ENABLE && demo_stage==2 && demo_left!=0 && value==8'd22)begin
                  // The ASR latches the genuine pending_seq, never this sequence.
                  // Keep the same real READ retry/reset/BOOT/READY state machine.
                  pending_seq<=pending_seq^16'h8000;expected<=8'd7;
                  token<=token+1'b1;passed_first<=0;state<=READ_SEND;
                  demo_stage<=0;demo_left<=0;
                 end else begin
                  state<=LISTEN;committed<=value;
                  if(DEMO_SEQUENCE_ENABLE && value==8'd73)begin
                   demo_stage<=1;demo_left<=DEMO_WINDOW_MS;commit<=1;
                  end else if(DEMO_SEQUENCE_ENABLE && demo_stage==1 && demo_left!=0 && value==8'd25)begin
                   demo_stage<=2;commit<=0;
                  end else begin
                   commit<=1;
                   if(value!=8'd1 || demo_left==0)begin demo_stage<=0;demo_left<=0;end
                  end
                 end
                end else begin passed_first<=1;token<=token+1'b1;state<=READ_SEND;end
               end else next_attempt_failed();
              end else if(tick_ms)begin
               if(timer==READ_MS-1)next_attempt_failed();
               else timer<=timer+1'b1;
              end
    RESET_SEND:if(tx_ready)state<=WAIT_BOOT;
    // Reset sent exactly once for the failed result. A dead wire cannot prove reset.
    WAIT_BOOT:;
    default:begin_hello();
   endcase
  end
 end
endmodule
