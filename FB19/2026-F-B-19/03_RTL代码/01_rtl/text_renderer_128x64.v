`timescale 1ns / 1ps
// 文本层：4 行 x 8 列 16x16 字符，渲染到 128x64 帧缓冲
// 字符来源：ui_status_screen 按字符写入 char_buf；refresh_req 触发整屏重绘
// 字模位序：font_bits[7:0] / [15:8] 的 bit0 均为该半行最左像素（与 SSD1309 GDDRAM bit0=页内顶行一致）
// 渲染过程：先缓存 16 行字模 -> 每页 16 列各组装 1 字节（bit0=页内第 0 行）-> 每字 32 字节
module text_renderer_128x64 (
    input  wire        clk,
    input  wire        rst_n,

    // 字符写入（UI 层）
    input  wire        char_we,
    input  wire [4:0]  char_pos,      // {row[1:0], col[2:0]}
    input  wire [6:0]  char_code,

    // 整屏重绘
    input  wire        refresh_req,
    output reg         refresh_busy,
    output reg         refresh_done,

    // 字模 ROM
    output reg  [6:0]  font_code,
    output reg  [3:0]  font_row,
    input  wire [15:0] font_bits,

    // 帧缓冲写口
    output reg         fb_we,
    output reg  [9:0]  fb_addr,
    output reg  [7:0]  fb_wdata
);

    localparam ST_IDLE  = 3'd0;
    localparam ST_FETCH = 3'd1;
    localparam ST_WROM  = 3'd2;
    localparam ST_STORE = 3'd3;
    localparam ST_EMIT  = 3'd4;
    localparam ST_DONE  = 3'd5;

    reg [6:0]  char_buf [0:31];
    reg [15:0] glyph [0:15];
    reg [2:0]  state;
    reg [4:0]  idx;         // 0~31
    reg [3:0]  row;         // 0~15，字模行
    reg [4:0]  emit_cnt;    // 0~31：{page[0], col[3:0]}

    integer k;

    // 取 8 行字模的同一列，组装成页内 1 字节（bit0 = 页内第 0 行）
    function [7:0] col_byte;
        input [1:0] page;
        input [3:0] col;
        integer r;
        begin
            for (r = 0; r < 8; r = r + 1) begin
                col_byte[r] = glyph[page * 8 + r][col];
            end
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (k = 0; k < 32; k = k + 1) begin
                char_buf[k] <= 7'd0;
            end
            for (k = 0; k < 16; k = k + 1) begin
                glyph[k] <= 16'd0;
            end
            state        <= ST_IDLE;
            idx          <= 5'd0;
            row          <= 4'd0;
            emit_cnt     <= 5'd0;
            refresh_busy <= 1'b0;
            refresh_done <= 1'b0;
            font_code    <= 7'd0;
            font_row     <= 4'd0;
            fb_we        <= 1'b0;
            fb_addr      <= 10'd0;
            fb_wdata     <= 8'd0;
        end else begin
            refresh_done <= 1'b0;
            fb_we        <= 1'b0;

            if (char_we && !refresh_busy) begin
                char_buf[char_pos] <= char_code;
            end

            case (state)
                ST_IDLE: begin
                    if (refresh_req) begin
                        refresh_busy <= 1'b1;
                        idx          <= 5'd0;
                        row          <= 4'd0;
                        emit_cnt     <= 5'd0;
                        state        <= ST_FETCH;
                    end
                end

                ST_FETCH: begin
                    font_code <= char_buf[idx];
                    font_row  <= row;
                    state     <= ST_WROM;
                end

                ST_WROM: begin
                    state <= ST_STORE;
                end

                ST_STORE: begin
                    glyph[row] <= font_bits;
                    if (row >= 4'd15) begin
                        row       <= 4'd0;
                        emit_cnt  <= 5'd0;
                        state     <= ST_EMIT;
                    end else begin
                        row   <= row + 4'd1;
                        state <= ST_FETCH;
                    end
                end

                ST_EMIT: begin
                    fb_we    <= 1'b1;
                    fb_addr  <= {idx[4:3], emit_cnt[4], idx[2:0], 4'b0000}
                                + {6'd0, emit_cnt[3:0]};
                    fb_wdata <= col_byte({1'b0, emit_cnt[4]}, emit_cnt[3:0]);

                    if (emit_cnt >= 5'd31) begin
                        emit_cnt <= 5'd0;
                        if (idx >= 5'd31) begin
                            state <= ST_DONE;
                        end else begin
                            idx   <= idx + 5'd1;
                            state <= ST_FETCH;
                        end
                    end else begin
                        emit_cnt <= emit_cnt + 5'd1;
                    end
                end

                ST_DONE: begin
                    refresh_busy <= 1'b0;
                    refresh_done <= 1'b1;
                    state        <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
