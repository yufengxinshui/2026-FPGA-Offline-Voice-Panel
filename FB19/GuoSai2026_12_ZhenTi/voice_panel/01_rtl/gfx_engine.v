`timescale 1ns / 1ps
// M8 图形引擎：显示列表 -> 128x64 帧缓冲
// 流程：CLEAR（1024 字节清零） -> RECT 遍历 -> GLYPH 遍历 -> DONE
// 关键约定：
//   1. 仅在 display_busy=0 时启动，engine_busy=1 期间独占帧缓冲读口；
//   2. 帧缓冲是列字节结构（bit0=页内顶行），因此按“页 x 列”组装列字节后读-改-写；
//   3. 字形先取每页 8 行点阵到 page_rows，再按列 OR 进帧缓冲，避免逐像素两拍；
//   4. 6 套字库 ROM 内置，size 0~5 对应 5x7/10x10/12x12/16x16/20x20/32x32，size=7 为空条目。
module gfx_engine (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        refresh_req,
    output reg         engine_busy,
    output reg         refresh_done,
    input  wire        display_busy,     // OLED 正在上传

    // 显示列表读口
    output reg  [6:0]  gl_raddr,
    input  wire [23:0] gl_rdata,
    output reg  [4:0]  rl_raddr,
    input  wire [26:0] rl_rdata,

    // 帧缓冲写口
    output reg         fb_we,
    output reg  [9:0]  fb_waddr,
    output reg  [7:0]  fb_wdata,
    // 帧缓冲引擎读口
    output reg  [9:0]  fb_raddr,
    input  wire [7:0]  fb_rdata,
    output wire        eng_sel
);

    // ------------------------------------------------------------
    // 状态
    // ------------------------------------------------------------
    localparam [3:0] S_IDLE   = 4'd0;
    localparam [3:0] S_CLR    = 4'd1;
    localparam [3:0] S_RL_RD  = 4'd2;
    localparam [3:0] S_RL_DAT = 4'd3;
    localparam [3:0] S_RT_RD  = 4'd4;
    localparam [3:0] S_RT_WR  = 4'd5;
    localparam [3:0] S_GL_RD  = 4'd6;
    localparam [3:0] S_GL_DAT = 4'd7;
    localparam [3:0] S_GL_ROW = 4'd8;
    localparam [3:0] S_GL_RDT = 4'd9;
    localparam [3:0] S_GL_COL = 4'd10;
    localparam [3:0] S_GL_CWR = 4'd11;
    localparam [3:0] S_DONE   = 4'd12;

    reg [3:0]  state;
    reg [9:0]  clear_addr;
    reg        refresh_pending;   // display_busy/引擎忙期间到达的刷新请求锁存，空闲后补渲染

    // 矩形条目
    reg [4:0]  ridx;
    reg [6:0]  rx;
    reg [5:0]  ry;
    reg [6:0]  rw;
    reg [5:0]  rh;
    reg        rlast;
    reg [3:0]  rpage;
    reg [3:0]  rpage_end;
    reg [7:0]  rcol;
    reg [7:0]  rcol_end;

    // 字形条目
    reg [6:0]  gidx;
    reg [6:0]  gx;
    reg [5:0]  gy;
    reg [2:0]  gsize;
    reg [6:0]  gcode;
    reg        glast;
    reg [5:0]  gw;
    reg [5:0]  gh;
    reg [3:0]  gpage;
    reg [3:0]  gpage_end;
    reg [5:0]  gcol;
    reg [2:0]  grow_k;
    reg        row_valid;
    reg [31:0] page_rows [0:7];

    integer kk;

    // 字形页内行号：r = gpage*8 + grow_k - gy
    wire [9:0] row_rel = ({6'd0, gpage} << 3) + {7'd0, grow_k} - {4'd0, gy};

    // ------------------------------------------------------------
    // 字库 ROM
    // ------------------------------------------------------------
    reg  [4:0]  f5_code;   reg  [2:0]  f5_row;   wire [7:0]  f5_bits;
    reg  [6:0]  f10_code;  reg  [3:0]  f10_row;  wire [9:0]  f10_bits;
    reg  [6:0]  f12_code;  reg  [3:0]  f12_row;  wire [11:0] f12_bits;
    reg  [6:0]  f16_code;  reg  [3:0]  f16_row;  wire [15:0] f16_bits;
    reg  [2:0]  f20_code;  reg  [4:0]  f20_row;  wire [19:0] f20_bits;
    reg  [5:0]  f32_code;  reg  [4:0]  f32_row;  wire [31:0] f32_bits;

    font_rom_5x7 u_f5   (.clk(clk), .char_code(f5_code),  .row(f5_row),  .row_bits(f5_bits));
    font_rom_10x10 u_f10(.clk(clk), .char_code(f10_code), .row(f10_row), .row_bits(f10_bits));
    font_rom_12x12 u_f12(.clk(clk), .char_code(f12_code), .row(f12_row), .row_bits(f12_bits));
    font_rom_16x16 u_f16(.clk(clk), .char_code(f16_code), .row(f16_row), .row_bits(f16_bits));
    font_rom_20x20 u_f20(.clk(clk), .char_code(f20_code), .row(f20_row), .row_bits(f20_bits));
    font_rom_32x32 u_f32(.clk(clk), .char_code(f32_code), .row(f32_row), .row_bits(f32_bits));

    always @(*) begin
        f5_code  = gcode[4:0];  f5_row  = row_rel[2:0];
        f10_code = gcode;       f10_row = row_rel[3:0];
        f12_code = gcode;       f12_row = row_rel[3:0];
        f16_code = gcode;       f16_row = row_rel[3:0];
        f20_code = gcode[2:0];  f20_row = row_rel[4:0];
        f32_code = gcode[5:0];  f32_row = row_rel[4:0];
    end

    reg [31:0] bits_mux;
    always @(*) begin
        case (gsize)
            3'd0: bits_mux = {24'd0, f5_bits};
            3'd1: bits_mux = {22'd0, f10_bits};
            3'd2: bits_mux = {20'd0, f12_bits};
            3'd3: bits_mux = {16'd0, f16_bits};
            3'd4: bits_mux = {12'd0, f20_bits};
            default: bits_mux = f32_bits;
        endcase
    end

    // 当前页矩形竖直掩码（bit0=页内顶行）
    reg [7:0] rect_mask;
    always @(*) begin
        for (kk = 0; kk < 8; kk = kk + 1) begin
            rect_mask[kk] = (({1'b0, rpage, 3'b000} + kk) >= {2'd0, ry}) &&
                            (({1'b0, rpage, 3'b000} + kk) <  ({2'd0, ry} + {2'd0, rh}));
        end
    end

    // 当前字形的列字节：page_rows[0..7] 的第 gcol 位
    reg [7:0] col_byte;
    always @(*) begin
        for (kk = 0; kk < 8; kk = kk + 1) begin
            col_byte[kk] = page_rows[kk][gcol];
        end
    end

    // 矩形条目字段
    wire [6:0] rl_x     = rl_rdata[25:19];
    wire [5:0] rl_y     = rl_rdata[18:13];
    wire [6:0] rl_w     = rl_rdata[12:6];
    wire [5:0] rl_h     = rl_rdata[5:0];
    wire [7:0] rl_col_e = ({1'b0, rl_x} + {1'b0, rl_w} - 8'd1) > 8'd127
                          ? 8'd127 : ({1'b0, rl_x} + {1'b0, rl_w} - 8'd1);
    wire [4:0] rl_pg_e  = ({2'd0, rl_y} + {2'd0, rl_h} - 6'd1) >> 3;

    // 字形高度（由 size 决定）
    reg [5:0] gl_gh;
    always @(*) begin
        case (gl_rdata[9:7])
            3'd0: gl_gh = 6'd7;
            3'd1: gl_gh = 6'd10;
            3'd2: gl_gh = 6'd12;
            3'd3: gl_gh = 6'd16;
            3'd4: gl_gh = 6'd20;
            default: gl_gh = 6'd32;
        endcase
    end

    // 字形列坐标与页边界
    wire [7:0] gx_col  = gx + {2'd0, gcol};
    wire [4:0] gl_pg_e = ({2'd0, gl_rdata[15:10]} + {2'd0, gl_gh} - 6'd1) >> 3;

    // 帧缓冲读地址：组合给出，保证下一拍 fb_rdata 就是目标字节
    always @(*) begin
        if (state == S_RT_RD) begin
            fb_raddr = {rpage[2:0], rcol[6:0]};
        end else if (state == S_GL_COL) begin
            fb_raddr = {gpage[2:0], gx_col[6:0]};
        end else begin
            fb_raddr = 10'd0;
        end
    end

    // 显示列表读地址：同样组合给出，下一拍数据有效
    always @(*) begin
        gl_raddr = (state == S_GL_RD) ? gidx : 7'd0;
        rl_raddr = (state == S_RL_RD) ? ridx : 5'd0;
    end

    assign eng_sel = engine_busy;

    // ------------------------------------------------------------
    // 主状态机
    // ------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            engine_busy  <= 1'b0;
            refresh_done <= 1'b0;
            refresh_pending <= 1'b0;
            clear_addr   <= 10'd0;
            ridx         <= 5'd0;
            gidx         <= 7'd0;
            fb_we        <= 1'b0;
            fb_waddr     <= 10'd0;
            fb_wdata     <= 8'd0;
            rx <= 7'd0; ry <= 6'd0; rw <= 7'd0; rh <= 6'd0;
            rlast <= 1'b0; rpage <= 4'd0; rpage_end <= 4'd0;
            rcol <= 8'd0; rcol_end <= 8'd0;
            gx <= 7'd0; gy <= 6'd0; gsize <= 3'd0; gcode <= 7'd0;
            glast <= 1'b0; gw <= 6'd0; gh <= 6'd0;
            gpage <= 4'd0; gpage_end <= 4'd0; gcol <= 6'd0;
            grow_k <= 3'd0; row_valid <= 1'b0;
            for (kk = 0; kk < 8; kk = kk + 1) begin
                page_rows[kk] <= 32'd0;
            end
        end else begin
            fb_we        <= 1'b0;
            refresh_done <= 1'b0;

            // UI 的 refresh_req 为单拍脉冲：若此刻不能立即启动（OLED 正在上传或引擎忙），
            // 必须锁存，否则请求丢失会令 UI 永久停在 ST_WAIT，页面停留在上一帧。
            if (refresh_req && !((state == S_IDLE) && !display_busy)) begin
                refresh_pending <= 1'b1;
            end

            case (state)
                S_IDLE: begin
                    if (!display_busy && (refresh_req || refresh_pending)) begin
                        engine_busy     <= 1'b1;
                        refresh_pending <= 1'b0;
                        clear_addr      <= 10'd0;
                        state           <= S_CLR;
                    end
                end

                // 整屏清零
                S_CLR: begin
                    fb_we    <= 1'b1;
                    fb_waddr <= clear_addr;
                    fb_wdata <= 8'd0;
                    if (clear_addr >= 10'd1023) begin
                        clear_addr <= 10'd0;
                        ridx       <= 5'd0;
                        state      <= S_RL_RD;
                    end else begin
                        clear_addr <= clear_addr + 10'd1;
                    end
                end

                // ---------------- 矩形 ----------------
                S_RL_RD: begin
                    state <= S_RL_DAT;
                end

                S_RL_DAT: begin
                    rx    <= rl_x;
                    ry    <= rl_y;
                    rw    <= rl_w;
                    rh    <= rl_h;
                    rlast <= rl_rdata[26];

                    if (rl_w == 7'd0 || rl_h == 6'd0) begin
                        // 空矩形（也用作“无矩形”哨兵）
                        if (rl_rdata[26]) begin
                            gidx  <= 7'd0;
                            state <= S_GL_RD;
                        end else if (ridx >= 5'd23) begin
                            gidx  <= 7'd0;
                            state <= S_GL_RD;
                        end else begin
                            ridx  <= ridx + 5'd1;
                            state <= S_RL_RD;
                        end
                    end else begin
                        rpage     <= {1'b0, rl_y[5:3]};
                        rpage_end <= (rl_pg_e > 5'd7) ? 4'd7 : rl_pg_e[3:0];
                        rcol      <= {1'b0, rl_x};
                        rcol_end  <= rl_col_e;
                        state     <= S_RT_RD;
                    end
                end

                S_RT_RD: begin
                    state <= S_RT_WR;
                end

                S_RT_WR: begin
                    if (rpage <= 4'd7 && rcol <= 8'd127) begin
                        fb_we    <= 1'b1;
                        fb_waddr <= {rpage[2:0], rcol[6:0]};
                        fb_wdata <= fb_rdata | rect_mask;
                    end

                    if (rcol >= rcol_end) begin
                        rcol <= {1'b0, rx};
                        if (rpage >= rpage_end) begin
                            if (rlast) begin
                                gidx  <= 7'd0;
                                state <= S_GL_RD;
                            end else if (ridx >= 5'd23) begin
                                gidx  <= 7'd0;
                                state <= S_GL_RD;
                            end else begin
                                ridx  <= ridx + 5'd1;
                                state <= S_RL_RD;
                            end
                        end else begin
                            rpage <= rpage + 4'd1;
                            state <= S_RT_RD;
                        end
                    end else begin
                        rcol  <= rcol + 8'd1;
                        state <= S_RT_RD;
                    end
                end

                // ---------------- 字形 ----------------
                S_GL_RD: begin
                    state <= S_GL_DAT;
                end

                S_GL_DAT: begin
                    gx    <= gl_rdata[22:16];
                    gy    <= gl_rdata[15:10];
                    gsize <= gl_rdata[9:7];
                    gcode <= gl_rdata[6:0];
                    glast <= gl_rdata[23];

                    if (gl_rdata[9:7] == 3'd7) begin
                        // 空字形哨兵
                        if (gl_rdata[23] || gidx >= 7'd95) begin
                            state <= S_DONE;
                        end else begin
                            gidx  <= gidx + 7'd1;
                            state <= S_GL_RD;
                        end
                    end else begin
                        case (gl_rdata[9:7])
                            3'd0: begin gw <= 6'd5;  gh <= 6'd7;  end
                            3'd1: begin gw <= 6'd10; gh <= 6'd10; end
                            3'd2: begin gw <= 6'd12; gh <= 6'd12; end
                            3'd3: begin gw <= 6'd16; gh <= 6'd16; end
                            3'd4: begin gw <= 6'd20; gh <= 6'd20; end
                            default: begin gw <= 6'd32; gh <= 6'd32; end
                        endcase
                        gpage     <= {1'b0, gl_rdata[15:13]};
                        gpage_end <= (gl_pg_e > 5'd7) ? 4'd7 : gl_pg_e[3:0];
                        grow_k    <= 3'd0;
                        state     <= S_GL_ROW;
                    end
                end

                S_GL_ROW: begin
                    row_valid <= (row_rel < {4'd0, gh});
                    state     <= S_GL_RDT;
                end

                S_GL_RDT: begin
                    if (row_valid) begin
                        page_rows[grow_k] <= bits_mux;
                    end else begin
                        page_rows[grow_k] <= 32'd0;
                    end

                    if (grow_k >= 3'd7) begin
                        grow_k <= 3'd0;
                        gcol   <= 6'd0;
                        state  <= S_GL_COL;
                    end else begin
                        grow_k <= grow_k + 3'd1;
                        state  <= S_GL_ROW;
                    end
                end

                S_GL_COL: begin
                    state <= S_GL_CWR;
                end

                S_GL_CWR: begin
                    if (gpage <= 4'd7 && gx_col < 8'd128 && col_byte != 8'd0) begin
                        fb_we    <= 1'b1;
                        fb_waddr <= {gpage[2:0], gx_col[6:0]};
                        fb_wdata <= fb_rdata | col_byte;
                    end

                    if (gcol >= gw - 6'd1) begin
                        gcol <= 6'd0;
                        if (gpage >= gpage_end) begin
                            if (glast || gidx >= 7'd95) begin
                                state <= S_DONE;
                            end else begin
                                gidx  <= gidx + 7'd1;
                                state <= S_GL_RD;
                            end
                        end else begin
                            gpage <= gpage + 4'd1;
                            grow_k <= 3'd0;
                            state  <= S_GL_ROW;
                        end
                    end else begin
                        gcol  <= gcol + 6'd1;
                        state <= S_GL_COL;
                    end
                end

                S_DONE: begin
                    refresh_done <= 1'b1;
                    engine_busy  <= 1'b0;
                    state        <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
