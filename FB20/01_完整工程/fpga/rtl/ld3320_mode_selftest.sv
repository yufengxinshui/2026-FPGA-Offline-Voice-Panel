`timescale 1ns/1ps
// ============================================================================
// 答辩导读：LD3320 四种 SPI 模式的独立上板诊断模块，用于定位硬件协议而非业务软件问题。
// 测试方法：四组 CPOL/CPHA 引擎轮流占用同一物理总线，每种模式先读取固定寄存器，再做 35h 写入回读。
// 判定原则：固定值或回读值不符立即结束当前模式，pass_mask 对应位清零，不继续后续写操作。
// 输出解释：mode 表示当前模式，last_read 保留最近回读值，done=1 表示四种模式均已轮询完成。
// 安全边界：非活动引擎保持复位，物理 CS 在模式切换和测试结束时释放，避免多引擎同时驱动。
// 使用限制：这是诊断顶层子模块，不与正常识别流程同时运行；pass_mask 只是通信结果，不代表识别率。
// 验证入口：tb_ld3320_mode_selftest 覆盖正常事务和固定寄存器错误提前中止。
// ============================================================================
module ld3320_mode_selftest #(
 parameter integer CLK_HZ=50_000_000, HALF_CYCLES=250,
 parameter integer RESET_MS=10, SETTLE_MS=20
)(input wire clk,rst,ld_sdo,
 output wire ld_cs_n,ld_sck,ld_sdi,ld_rst_n,
 output reg done, output reg [3:0] pass_mask,
 output reg [1:0] mode, output reg [7:0] last_read);
 localparam integer LIMIT=(CLK_HZ/1000)*SETTLE_MS;
 reg [31:0] timer;
 reg [3:0] state, op;
 wire [3:0] ready,valid,cs,sck,sdi;
 wire [7:0] data[0:3];
 wire issue=state==2;
 wire writing=(op==4 || op==6);
 wire [7:0] addr=op<2 ? 8'h06 : op==3 ? 8'hB3 : 8'h35;
 wire [7:0] value=op==6 ? 8'h55 : 8'h43;
 wire mismatch=(op==0 && data[mode]!=8'h00 && data[mode]!=8'h87) ||
               (op==1 && data[mode]!=8'h87) ||
               (op==2 && data[mode]!=8'h80) ||
               (op==3 && data[mode]!=8'hFF) ||
               (op==5 && data[mode]!=8'h43);
 assign ld_rst_n=!rst && state!=0;
 assign ld_cs_n=rst || state<2 || done ? 1'b1:cs[mode];
 assign ld_sck=sck[mode];
 assign ld_sdi=sdi[mode];
 for(genvar i=0;i<4;i=i+1) begin: engines
  ld3320_spi #(.HALF_CYCLES(HALF_CYCLES),.CPOL((i>>1)&1),.CPHA(i&1)) spi(
   .clk(clk),.rst(rst || mode!=i || state<2 || done),
   .req_valid(issue && mode==i),.req_ready(ready[i]),.req_read(!writing),
   .req_addr(addr),.req_data(value),.rsp_valid(valid[i]),.rsp_data(data[i]),
   .stream_valid(1'b0),.stream_ready(),.stream_addr(8'd0),.stream_data(32'd0),.stream_len(3'd0),.stream_done(),
   .cs_n(cs[i]),.sck(sck[i]),.sdi(sdi[i]),.sdo(ld_sdo));
 end
 always @(posedge clk) begin
  if(rst) begin state<=0;timer<=0;op<=0;mode<=0;done<=0;pass_mask<=0;last_read<=0;end
  else case(state)
   0: if(timer==(CLK_HZ/1000)*RESET_MS-1) begin timer<=0;state<=1;end else timer<=timer+1;
   1: if(timer==LIMIT-1) begin timer<=0;op<=0;state<=2;end else timer<=timer+1;
   2: if(ready[mode]) begin state<=3;timer<=0;end
   3: if(valid[mode]) begin
    last_read<=data[mode];
    if(mismatch) begin pass_mask[mode]<=0;state<=4;end
    else if(op==7) begin pass_mask[mode]<=(data[mode]==8'h55);state<=4;end
    else begin op<=op+1;state<=2;end
   end else if(timer==LIMIT-1) begin pass_mask[mode]<=0;state<=4;end else timer<=timer+1;
   4: if(mode==3) begin done<=1;state<=5;end else begin mode<=mode+1;timer<=0;state<=0;end
   default: ;
  endcase
 end
endmodule
