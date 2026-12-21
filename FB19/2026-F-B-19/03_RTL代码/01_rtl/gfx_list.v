`timescale 1ns / 1ps
// M8 显示列表：字形表 + 矩形表，各自独立写口（UI）与读口（gfx_engine）
// 写入协议（P2/P3 的 UI 必须遵守）：
//   1. 仅在 engine_busy=0 时写入；
//   2. 从地址 0 开始逐条写，最后一条的 last 置 1；
//   3. 即使没有条目，也要写一条 last=1 的哨兵（字形 size=7 / 矩形 w=0）。
//
// 字形条目 24bit：{last, x[6:0], y[5:0], size[2:0], code[6:0]}
//   size：0=5x7 1=10x10 2=12x12 3=16x16 4=20x20 5=32x32 7=空条目
// 矩形条目 27bit：{last, x[6:0], y[5:0], w[6:0], h[5:0]}（w/h=0 时跳过）
module gfx_list (
    input  wire        clk,

    // 字形表写口（UI）
    input  wire        glyph_we,
    input  wire [6:0]  glyph_waddr,
    input  wire [23:0] glyph_wdata,
    // 字形表读口（引擎）
    input  wire [6:0]  glyph_raddr,
    output reg  [23:0] glyph_rdata,

    // 矩形表写口（UI）
    input  wire        rect_we,
    input  wire [4:0]  rect_waddr,
    input  wire [26:0] rect_wdata,
    // 矩形表读口（引擎）
    input  wire [4:0]  rect_raddr,
    output reg  [26:0] rect_rdata
);

    reg [23:0] glyphs [0:95];
    reg [26:0] rects  [0:23];

    always @(posedge clk) begin
        if (glyph_we) begin
            glyphs[glyph_waddr] <= glyph_wdata;
        end
        glyph_rdata <= glyphs[glyph_raddr];

        if (rect_we) begin
            rects[rect_waddr] <= rect_wdata;
        end
        rect_rdata <= rects[rect_raddr];
    end

endmodule
