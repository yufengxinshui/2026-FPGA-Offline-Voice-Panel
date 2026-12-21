`timescale 1ns / 1ps
// 128x64 单色帧缓冲：1024 字节（8 页 x 128 列），SSD1309 GDDRAM 同构
// 写口：渲染器（文本或 gfx_engine）
// 读口：物理 BRAM 只有一个读端口，由 eng_sel 在 OLED 驱动与 gfx_engine 之间互斥复用
//   eng_sel=0：OLED 上传读（rdata）
//   eng_sel=1：gfx_engine 读-改-写（rdata_eng）
// 互斥前提：gfx_engine 仅在 display_busy=0（OLED 未上传）时运行
module framebuffer_128x64 (
    input  wire        clk,
    input  wire        we,
    input  wire [9:0]  waddr,
    input  wire [7:0]  wdata,
    // OLED 读口
    input  wire [9:0]  raddr,
    output reg  [7:0]  rdata,
    // gfx_engine 读口
    input  wire [9:0]  raddr_eng,
    input  wire        eng_sel,
    output reg  [7:0]  rdata_eng
);

    reg [7:0] mem [0:1023];

    always @(posedge clk) begin
        if (we) begin
            mem[waddr] <= wdata;
        end
        if (eng_sel) begin
            rdata_eng <= mem[raddr_eng];
        end else begin
            rdata <= mem[raddr];
        end
    end

endmodule
