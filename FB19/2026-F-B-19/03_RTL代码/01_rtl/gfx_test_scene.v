`timescale 1ns / 1ps
// M8 P1 静态测试场景：一次性写入显示列表，之后每 PERIOD_MS 触发一次整屏重绘
// 覆盖：5x7 时间串、10x10 房子、12x12 汉字、16x16 主字、20x20 图标、32x32 数字、
//       水平/竖直矩形、填充矩形 + 字形覆盖叠加
module gfx_test_scene #(
    parameter integer CLK_HZ    = 50_000_000,
    parameter integer PERIOD_MS = 1000
)(
    input  wire        clk,
    input  wire        rst_n,

    output reg         glyph_we,
    output reg  [6:0]  glyph_waddr,
    output reg  [23:0] glyph_wdata,

    output reg         rect_we,
    output reg  [4:0]  rect_waddr,
    output reg  [26:0] rect_wdata,

    output reg         refresh_req,
    input  wire        engine_busy
);

    localparam [1:0] S_WR_G   = 2'd0;
    localparam [1:0] S_WR_R   = 2'd1;
    localparam [1:0] S_READY  = 2'd2;

    localparam [31:0] PERIOD_CYCLES = (CLK_HZ / 1000) * PERIOD_MS;

    reg [1:0]  state;
    reg [4:0]  gi;
    reg [2:0]  ri;
    reg [31:0] timer;
    reg        pending;
    reg [15:0] settle;

    // 字形条目：{last, x[6:0], y[5:0], size[2:0], code[6:0]}
    function [23:0] gitem;
        input [4:0] it;
        begin
            case (it)
                5'd0:  gitem = 24'h031002;   // '1' x=3  y=4
                5'd1:  gitem = 24'h091003;   // '2'
                5'd2:  gitem = 24'h0F100B;   // ':'
                5'd3:  gitem = 24'h131004;   // '3'
                5'd4:  gitem = 24'h191005;   // '4'
                5'd5:  gitem = 24'h1F100B;   // ':'
                5'd6:  gitem = 24'h231006;   // '5'
                5'd7:  gitem = 24'h291007;   // '6'
                5'd8:  gitem = 24'h0440D4;   // 房子 10x10 x=4 y=16
                5'd9:  gitem = 24'h124112;   // 睡 12x12 x=18 y=16
                5'd10: gitem = 24'h1E4113;   // 眠 x=30
                5'd11: gitem = 24'h3039DA;   // 已 16x16 x=48 y=14
                5'd12: gitem = 24'h4039D0;   // 执 x=64
                5'd13: gitem = 24'h5039D1;   // 行 x=80
                5'd14: gitem = 24'h681200;   // 灯泡 20x20 x=104 y=4
                5'd15: gitem = 24'h5E7A88;   // 数字 8 32x32 x=94 y=30
                5'd16: gitem = 24'h24E402;   // '1' 叠加 x=36 y=57
                5'd17: gitem = 24'h2AE403;   // '2' x=42
                5'd18: gitem = 24'hB0E404;   // '3' x=48（last=1）
                default: gitem = 24'd0;
            endcase
        end
    endfunction

    // 矩形条目：{last, x[6:0], y[5:0], w[6:0], h[5:0]}
    function [26:0] ritem;
        input [2:0] it;
        begin
            case (it)
                3'd0: ritem = 27'h0001FC2;   // 顶横条 x=0 y=0 w=127 h=2
                3'd1: ritem = 27'h3F000BF;   // 右竖条 x=126 y=0 w=2 h=63
                3'd2: ritem = 27'h007F001;   // 底左横线 x=0 y=63 w=64 h=1
                3'd3: ritem = 27'h207F001;   // 底右横线 x=64 y=63 w=64 h=1
                3'd4: ritem = 27'h4070A08;   // 填充块 x=0 y=56 w=40 h=8（last=1）
                default: ritem = 27'd0;
            endcase
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= S_WR_G;
            gi          <= 5'd0;
            ri          <= 3'd0;
            timer       <= 32'd0;
            pending     <= 1'b0;
            settle      <= 16'd0;
            glyph_we    <= 1'b0;
            glyph_waddr <= 7'd0;
            glyph_wdata <= 24'd0;
            rect_we     <= 1'b0;
            rect_waddr  <= 5'd0;
            rect_wdata  <= 27'd0;
            refresh_req <= 1'b0;
        end else begin
            glyph_we    <= 1'b0;
            rect_we     <= 1'b0;
            refresh_req <= 1'b0;

            case (state)
                S_WR_G: begin
                    glyph_we    <= 1'b1;
                    glyph_waddr <= gi;
                    glyph_wdata <= gitem(gi);
                    if (gi >= 5'd18) begin
                        state <= S_WR_R;
                    end else begin
                        gi <= gi + 5'd1;
                    end
                end

                S_WR_R: begin
                    rect_we    <= 1'b1;
                    rect_waddr <= ri;
                    rect_wdata <= ritem(ri);
                    if (ri >= 3'd4) begin
                        settle <= 16'd0;
                        state  <= S_READY;
                    end else begin
                        ri <= ri + 3'd1;
                    end
                end

                S_READY: begin
                    if (settle < 16'd200) begin
                        settle <= settle + 16'd1;
                    end else begin
                        if (timer >= PERIOD_CYCLES - 32'd1) begin
                            timer   <= 32'd0;
                            pending <= 1'b1;
                        end else begin
                            timer <= timer + 32'd1;
                        end

                        if (pending && !engine_busy) begin
                            refresh_req <= 1'b1;
                            pending     <= 1'b0;
                        end
                    end
                end

                default: state <= S_WR_G;
            endcase
        end
    end

endmodule
