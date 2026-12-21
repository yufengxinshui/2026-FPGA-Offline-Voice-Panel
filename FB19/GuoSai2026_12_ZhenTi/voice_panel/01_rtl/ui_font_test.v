`timescale 1ns / 1ps
// M8 P0 临时字模测试页（仅用于上板验证字号/图标可读性，不进入正式 UI 架构）
// 功能：自轮播 7 页，每页停留 PAGE_MS 毫秒
//   1  5x7 时间串 + 16x16 主字「已执行 打开 请确认」
//   2  12x12 汉字「档速铃断连」+ 10x10 房子图标（10x10 文本已按回退条款停用）
//   3  12x12 汉字「睡眠模式正在 / 复位打开灯档」
//   4  20x20 八个实心图标 + 5x7 编号
//   5~7  32x32 数字 0~9 与警告图标
// 实现：私有 1024x8 帧存，组合完成后在 display_busy=0 时整帧拷贝到 framebuffer
// 说明：刷新完成脉冲 refresh_done 触发 system_core 的 frame_pending，再启动 OLED 上传
module ui_font_test #(
    parameter integer CLK_HZ  = 50_000_000,
    parameter integer PAGE_MS = 3000
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        display_busy,   // OLED 正在上传帧

    output reg         refresh_done,
    output wire        fb_we,
    output wire [9:0]  fb_addr,
    output wire [7:0]  fb_wdata
);

    localparam [31:0] PAGE_CYCLES = (CLK_HZ / 1000) * PAGE_MS;

    localparam [3:0] ST_CLEAR  = 4'd0;
    localparam [3:0] ST_ITEM   = 4'd1;
    localparam [3:0] ST_ROMADR = 4'd2;
    localparam [3:0] ST_ROMDAT = 4'd3;
    localparam [3:0] ST_PIXRD  = 4'd4;
    localparam [3:0] ST_PIXWR  = 4'd5;
    localparam [3:0] ST_BLITRD = 4'd6;
    localparam [3:0] ST_BLITWR = 4'd7;
    localparam [3:0] ST_DONE   = 4'd8;
    localparam [3:0] ST_WAIT   = 4'd9;

    localparam [2:0] SZ_5X7  = 3'd0;
    localparam [2:0] SZ_10X10= 3'd1;
    localparam [2:0] SZ_12X12= 3'd2;
    localparam [2:0] SZ_16X16= 3'd3;
    localparam [2:0] SZ_20X20= 3'd4;
    localparam [2:0] SZ_32X32= 3'd5;

    // ------------------------------------------------------------
    // 显示列表：每页 24 条，{valid, x[6:0], y[5:0], size[2:0], code[6:0]}
    // 坐标与 m8_ui_plan.md §2 的 P0 验证页一致
    // ------------------------------------------------------------
    function [23:0] item_at;
        input [2:0] pg;
        input [4:0] it;
        begin
            case (pg * 24 + it)
                // 页 1：时间 + 16x16
                8'd0:  item_at = 24'h830402;   // 1 x=3   y=1
                8'd1:  item_at = 24'h890403;   // 2 x=9
                8'd2:  item_at = 24'h8F040B;   // : x=15
                8'd3:  item_at = 24'h930404;   // 3 x=19
                8'd4:  item_at = 24'h990405;   // 4 x=25
                8'd5:  item_at = 24'h9F040B;   // : x=31
                8'd6:  item_at = 24'hA30406;   // 5 x=35
                8'd7:  item_at = 24'hA90407;   // 6 x=41
                8'd8:  item_at = 24'h9051DA;   // 已 x=16 y=20
                8'd9:  item_at = 24'hA051D0;   // 执 x=32
                8'd10: item_at = 24'hB051D1;   // 行 x=48
                8'd11: item_at = 24'hC851A8;   // 打 x=72
                8'd12: item_at = 24'hD851A9;   // 开 x=88
                8'd13: item_at = 24'hA8A1C0;   // 请 x=40 y=40
                8'd14: item_at = 24'hB8A1CC;   // 确 x=56
                8'd15: item_at = 24'hC8A1CD;   // 认 x=72
                8'd16: item_at = 24'hF80402;   // 页码 1 x=120 y=1
                // 页 2：12x12 小字（回退后全局小字）
                8'd24: item_at = 24'hA26918;   // 档 x=34 y=26
                8'd25: item_at = 24'hAE691E;   // 速 x=46
                8'd26: item_at = 24'hBA6921;   // 铃 x=58
                8'd27: item_at = 24'hC66920;   // 断 x=70
                8'd28: item_at = 24'hD2692C;   // 连 x=82
                8'd29: item_at = 24'h8A10D4;   // 房子 10x10 x=10 y=4
                8'd30: item_at = 24'hF80403;   // 页码 2
                // 页 3：12x12
                8'd48: item_at = 24'h9C4112;   // 睡 x=28 y=16
                8'd49: item_at = 24'hA84113;   // 眠
                8'd50: item_at = 24'hB4412A;   // 模
                8'd51: item_at = 24'hC0412B;   // 式
                8'd52: item_at = 24'hCC4150;   // 正
                8'd53: item_at = 24'hD84151;   // 在
                8'd54: item_at = 24'h9C8952;   // 复 x=28 y=34
                8'd55: item_at = 24'hA88953;   // 位
                8'd56: item_at = 24'hB48935;   // 打
                8'd57: item_at = 24'hC08936;   // 开
                8'd58: item_at = 24'hCC8916;   // 灯
                8'd59: item_at = 24'hD88918;   // 档
                8'd60: item_at = 24'hF80404;   // 页码 3
                // 页 4：20x20 图标 + 编号
                8'd72: item_at = 24'h8C1A00;   // 灯泡 x=12 y=6
                8'd73: item_at = 24'h936C02;   // 1 x=19 y=27
                8'd74: item_at = 24'hA81A01;   // 插头 x=40
                8'd75: item_at = 24'hAF6C03;   // 2
                8'd76: item_at = 24'hC41A02;   // 铃铛 x=68
                8'd77: item_at = 24'hCB6C04;   // 3
                8'd78: item_at = 24'hE01A03;   // 麦克风 x=96
                8'd79: item_at = 24'hE76C05;   // 4
                8'd80: item_at = 24'h8C9204;   // 锁 x=12 y=36
                8'd81: item_at = 24'h93E406;   // 5 y=57
                8'd82: item_at = 24'hA89205;   // 对勾 x=40
                8'd83: item_at = 24'hAFE407;   // 6
                8'd84: item_at = 24'hC49206;   // 箭头 x=68
                8'd85: item_at = 24'hCBE408;   // 7
                8'd86: item_at = 24'hE09207;   // 风扇 x=96
                8'd87: item_at = 24'hE7E409;   // 8
                8'd88: item_at = 24'hF80405;   // 页码 4
                // 页 5：32x32 数字 0~3
                8'd96:  item_at = 24'h804280;  // 0 x=0 y=16
                8'd97:  item_at = 24'hA04281;  // 1 x=32
                8'd98:  item_at = 24'hC04282;  // 2 x=64
                8'd99:  item_at = 24'hE04283;  // 3 x=96
                8'd100: item_at = 24'hF80406;  // 页码 5
                // 页 6：32x32 数字 4~7
                8'd120: item_at = 24'h804284;  // 4
                8'd121: item_at = 24'hA04285;  // 5
                8'd122: item_at = 24'hC04286;  // 6
                8'd123: item_at = 24'hE04287;  // 7
                8'd124: item_at = 24'hF80407;  // 页码 6
                // 页 7：32x32 数字 8、9 与警告
                8'd144: item_at = 24'h904288;  // 8 x=16
                8'd145: item_at = 24'hB04289;  // 9 x=48
                8'd146: item_at = 24'hD0428A;  // 警告 x=80
                8'd147: item_at = 24'hF80407;  // 页码 6
                default: item_at = 24'd0;
            endcase
        end
    endfunction

    // ------------------------------------------------------------
    // 私有帧存：写口用于组合（读-改-写），读口用于组合和整帧拷贝
    // ------------------------------------------------------------
    reg  [7:0] pmem [0:1023];
    reg  [9:0] p_raddr;
    reg  [7:0] p_rdata;
    reg        p_we;
    reg  [9:0] p_waddr;
    reg  [7:0] p_wdata;

    always @(posedge clk) begin
        if (p_we) begin
            pmem[p_waddr] <= p_wdata;
        end
        p_rdata <= pmem[p_raddr];
    end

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

    // ------------------------------------------------------------
    // FSM 状态
    // ------------------------------------------------------------
    reg [3:0]  state;
    reg [2:0]  page;
    reg [4:0]  idx;
    reg [6:0]  x0;
    reg [5:0]  y0;
    reg [2:0]  size;
    reg [6:0]  code;
    reg [5:0]  row;
    reg [5:0]  col;
    reg [5:0]  gw;
    reg [5:0]  gh;
    reg [31:0] bits_lat;
    reg [9:0]  clear_addr;
    reg [9:0]  blit_addr;
    reg [31:0] wait_cnt;

    wire [23:0] cur_item = item_at(page, idx);

    // 组合写使能：仅在 BLITWR 且 OLED 空闲时写，避免 display_busy 期间改写帧缓冲
    assign fb_we    = (state == ST_BLITWR) && !display_busy;
    assign fb_addr  = blit_addr;
    assign fb_wdata = p_rdata;

    // 目标像素坐标与帧存地址
    wire [7:0] px = {1'b0, x0} + {2'b0, col};
    wire [7:0] py = {2'b0, y0} + {2'b0, row};
    wire       pix_ok = (px < 8'd128) && (py < 8'd64);
    wire [9:0] pix_addr = {py[5:3], px[6:0]};

    // 私有帧存读地址：组合给出，保证 p_rdata 在下一拍即为目标字节
    always @(*) begin
        if (state == ST_BLITRD || state == ST_BLITWR) begin
            p_raddr = blit_addr;
        end else if (state == ST_PIXRD) begin
            p_raddr = pix_ok ? pix_addr : 10'd0;
        end else begin
            p_raddr = 10'd0;
        end
    end

    // ROM 地址：所有 ROM 同时读，按 size 选择数据
    always @(*) begin
        f5_code  = code[4:0];  f5_row  = row[2:0];
        f10_code = code;       f10_row = row[3:0];
        f12_code = code;       f12_row = row[3:0];
        f16_code = code;       f16_row = row[3:0];
        f20_code = code[2:0];  f20_row = row[4:0];
        f32_code = code[5:0];  f32_row = row[4:0];
    end

    reg [31:0] bits_mux;
    always @(*) begin
        case (size)
            SZ_5X7:   bits_mux = {24'd0, f5_bits};
            SZ_10X10: bits_mux = {22'd0, f10_bits};
            SZ_12X12: bits_mux = {20'd0, f12_bits};
            SZ_16X16: bits_mux = {16'd0, f16_bits};
            SZ_20X20: bits_mux = {12'd0, f20_bits};
            default:  bits_mux = f32_bits;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= ST_CLEAR;
            page         <= 3'd0;
            idx          <= 5'd0;
            x0           <= 7'd0;
            y0           <= 6'd0;
            size         <= 3'd0;
            code         <= 7'd0;
            row          <= 6'd0;
            col          <= 6'd0;
            gw           <= 6'd0;
            gh           <= 6'd0;
            bits_lat     <= 32'd0;
            clear_addr   <= 10'd0;
            blit_addr    <= 10'd0;
            wait_cnt     <= 32'd0;
            p_we         <= 1'b0;
            p_waddr      <= 10'd0;
            p_wdata      <= 8'd0;
            refresh_done <= 1'b0;
        end else begin
            p_we         <= 1'b0;
            refresh_done <= 1'b0;

            case (state)
                // 清空私有帧存
                ST_CLEAR: begin
                    p_we    <= 1'b1;
                    p_waddr <= clear_addr;
                    p_wdata <= 8'd0;
                    if (clear_addr >= 10'd1023) begin
                        clear_addr <= 10'd0;
                        idx        <= 5'd0;
                        state      <= ST_ITEM;
                    end else begin
                        clear_addr <= clear_addr + 10'd1;
                    end
                end

                // 取显示列表条目
                ST_ITEM: begin
                    if (cur_item[23] == 1'b0) begin
                        blit_addr <= 10'd0;
                        state     <= ST_BLITRD;
                    end else begin
                        x0    <= cur_item[22:16];
                        y0    <= cur_item[15:10];
                        size  <= cur_item[9:7];
                        code  <= cur_item[6:0];
                        row   <= 6'd0;
                        col   <= 6'd0;
                        case (cur_item[9:7])
                            SZ_5X7:   begin gw <= 6'd5;  gh <= 6'd7;  end
                            SZ_10X10: begin gw <= 6'd10; gh <= 6'd10; end
                            SZ_12X12: begin gw <= 6'd12; gh <= 6'd12; end
                            SZ_16X16: begin gw <= 6'd16; gh <= 6'd16; end
                            SZ_20X20: begin gw <= 6'd20; gh <= 6'd20; end
                            default:  begin gw <= 6'd32; gh <= 6'd32; end
                        endcase
                        state <= ST_ROMADR;
                    end
                end

                // 字模行地址建立
                ST_ROMADR: begin
                    state <= ST_ROMDAT;
                end

                // 锁存当前行点阵
                ST_ROMDAT: begin
                    bits_lat <= bits_mux;
                    state    <= ST_PIXRD;
                end

                // 读私有帧存对应字节
                ST_PIXRD: begin
                    state <= ST_PIXWR;
                end

                // 透明叠加写回
                ST_PIXWR: begin
                    if (pix_ok && bits_lat[col]) begin
                        p_we    <= 1'b1;
                        p_waddr <= pix_addr;
                        p_wdata <= p_rdata | (8'd1 << py[2:0]);
                    end

                    if (col >= gw - 6'd1) begin
                        col <= 6'd0;
                        if (row >= gh - 6'd1) begin
                            idx   <= idx + 5'd1;
                            state <= ST_ITEM;
                        end else begin
                            row   <= row + 6'd1;
                            state <= ST_ROMADR;
                        end
                    end else begin
                        col   <= col + 6'd1;
                        state <= ST_PIXRD;
                    end
                end

                // 整帧拷贝：先读
                ST_BLITRD: begin
                    if (!display_busy) begin
                        state <= ST_BLITWR;
                    end
                end

                // 整帧拷贝：再写 framebuffer（display_busy 期间逐字节等待）
                ST_BLITWR: begin
                    if (!display_busy) begin
                        if (blit_addr >= 10'd1023) begin
                            state <= ST_DONE;
                        end else begin
                            blit_addr <= blit_addr + 10'd1;
                            state     <= ST_BLITRD;
                        end
                    end
                end

                // 通知 system_core 上传
                ST_DONE: begin
                    refresh_done <= 1'b1;
                    wait_cnt     <= 32'd0;
                    state        <= ST_WAIT;
                end

                // 页停留计时
                ST_WAIT: begin
                    if (wait_cnt >= PAGE_CYCLES - 32'd1) begin
                        wait_cnt <= 32'd0;
                        if (page >= 3'd6) begin
                            page <= 3'd0;
                        end else begin
                            page <= page + 3'd1;
                        end
                        state <= ST_CLEAR;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                default: state <= ST_CLEAR;
            endcase
        end
    end

endmodule
