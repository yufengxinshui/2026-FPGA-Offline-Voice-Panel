`timescale 1ns / 1ps
// ============================================================================
// 模块名  : ld3320_ctrl
// 功能    : LD3320 语音识别控制器（复位/初始化/写词/启动/结果/回读/重试/复位）
// 依据    : LD3320 开发手册 p.10-21；本项目 command_dictionary.md（19 词）
// 说明    :
//   1. SPI Mode 1，默认 1MHz；CS 全程有效；写 0x04 / 读 0x05
//   2. 上电自动初始化；每次结果回读 BF/BA + C5，再读状态校验
//   3. 回读失败自动重读；连续 3 次失败输出 voice_abnormal 并复位芯片
//   4. 结果处理完清中断并重新启动 ASR，保持连续监听
//   5. 仿真用 DELAY_SCALE 缩短 ms 延时；综合默认 1 = 真实毫秒
// ============================================================================

module ld3320_ctrl #(
    parameter integer CLK_HZ       = 50_000_000,
    parameter integer SCLK_HZ      = 1_000_000,
    parameter integer DELAY_SCALE  = 1,
    parameter integer RESET_MS     = 1,
    parameter integer CS_GAP_MS    = 1,
    parameter integer WORD_NUM     = 20,
    parameter integer VERIFY_RETRY = 3
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       init_req,          // 单周期：重新初始化
    input  wire       chip_reset_req,    // 单周期：复位语音芯片并重初始化

    // 运行时调参（VIO；正式版可接常量）
    input  wire [7:0] tune_mic_gain,
    input  wire [7:0] tune_vad,
    input  wire [7:0] tune_vad_start,
    input  wire [7:0] tune_pass_frame,

    // LD3320 物理接口
    output wire       voice_cs_n,
    output wire       voice_sclk,
    output wire       voice_mosi,
    input  wire       voice_miso,
    output reg        voice_rst_n,
    input  wire       voice_int_n,

    // 上行事件
    output reg  [7:0] voice_cmd_id,
    output reg        voice_event,            // 单周期：识别结果（回读通过）
    output reg        voice_result_confirmed, // 单周期：T0
    output reg        unrecog_event,          // 单周期：无法识别
    output reg  [1:0] readback_fail_cnt,
    output reg        voice_abnormal,         // 单周期：连续 3 次回读失败
    output reg        init_done,
    output reg        init_error,
    output reg        busy,
    output reg  [3:0] state
);

    // ------------------------------------------------------------------
    // 参数与状态编码
    // ------------------------------------------------------------------
    localparam integer MS_RAW     = CLK_HZ / 1000;
    localparam integer MS_CYCLES  = ((MS_RAW / DELAY_SCALE) < 1) ? 1 : (MS_RAW / DELAY_SCALE);
    localparam integer SPI_TO_CYC = CLK_HZ / 1000; // 1ms 超时
    localparam integer INIT_NUM   = 25;            // 24 写 + 1 次读 0x06

    localparam [3:0] S_IDLE   = 4'd0;
    localparam [3:0] S_RESET  = 4'd1;
    localparam [3:0] S_INIT   = 4'd2;
    localparam [3:0] S_ADD    = 4'd3;
    localparam [3:0] S_RUN    = 4'd4;
    localparam [3:0] S_WAIT   = 4'd5;
    localparam [3:0] S_READ   = 4'd6;
    localparam [3:0] S_VERIFY = 4'd7;
    localparam [3:0] S_CLEAR  = 4'd8;
    localparam [3:0] S_ERROR  = 4'd9;

    // 读结果寄存器选择
    localparam [3:0] RD_NONE = 4'd0;
    localparam [3:0] RD_2B   = 4'd1;
    localparam [3:0] RD_29   = 4'd2;
    localparam [3:0] RD_02   = 4'd3;
    localparam [3:0] RD_BF1  = 4'd4;
    localparam [3:0] RD_B2   = 4'd5;
    localparam [3:0] RD_BA1  = 4'd6;
    localparam [3:0] RD_C5   = 4'd7;
    localparam [3:0] RD_BF2  = 4'd8;
    localparam [3:0] RD_BA2  = 4'd9;
    localparam [3:0] RD_B2CK = 4'd10;

    // ------------------------------------------------------------------
    // 初始化序列（手册 p.12-13）：24 写 + 1 读
    // ------------------------------------------------------------------
    function [7:0] init_addr;
        input [4:0] idx;
        begin
            case (idx)
                5'd0:  init_addr = 8'h17;
                5'd1:  init_addr = 8'h06; // 读 FIFO 状态
                5'd2:  init_addr = 8'h89;
                5'd3:  init_addr = 8'hCF;
                5'd4:  init_addr = 8'hCB;
                5'd5:  init_addr = 8'h11;
                5'd6:  init_addr = 8'h1E;
                5'd7:  init_addr = 8'h19;
                5'd8:  init_addr = 8'h1B;
                5'd9:  init_addr = 8'h1D;
                5'd10: init_addr = 8'hCD;
                5'd11: init_addr = 8'h17;
                5'd12: init_addr = 8'hB9;
                5'd13: init_addr = 8'hCF;
                5'd14: init_addr = 8'h6F;
                5'd15: init_addr = 8'hBD;
                5'd16: init_addr = 8'h17;
                5'd17: init_addr = 8'h3C;
                5'd18: init_addr = 8'h3E;
                5'd19: init_addr = 8'h38;
                5'd20: init_addr = 8'h3A;
                5'd21: init_addr = 8'h40;
                5'd22: init_addr = 8'h42;
                5'd23: init_addr = 8'h44;
                5'd24: init_addr = 8'h46;
                default: init_addr = 8'h00;
            endcase
        end
    endfunction

    function [7:0] init_data;
        input [4:0] idx;
        begin
            case (idx)
                5'd0:  init_data = 8'h35;
                5'd1:  init_data = 8'h00;
                5'd2:  init_data = 8'h03;
                5'd3:  init_data = 8'h43;
                5'd4:  init_data = 8'h02;
                5'd5:  init_data = 8'h0B;
                5'd6:  init_data = 8'h00;
                5'd7:  init_data = 8'h3F;
                5'd8:  init_data = 8'h48;
                5'd9:  init_data = 8'h1F;
                5'd10: init_data = 8'h04;
                5'd11: init_data = 8'h4C;
                5'd12: init_data = 8'h00;
                5'd13: init_data = 8'h4F;
                5'd14: init_data = 8'hFF;
                5'd15: init_data = 8'h00;
                5'd16: init_data = 8'h48;
                5'd17: init_data = 8'h80;
                5'd18: init_data = 8'h07;
                5'd19: init_data = 8'hFF;
                5'd20: init_data = 8'h07;
                5'd21: init_data = 8'h00;
                5'd22: init_data = 8'h08;
                5'd23: init_data = 8'h00;
                5'd24: init_data = 8'h08;
                default: init_data = 8'h00;
            endcase
        end
    endfunction

    function init_is_read;
        input [4:0] idx;
        begin
            init_is_read = (idx == 5'd1);
        end
    endfunction

    function [31:0] init_delay_ms;
        input [4:0] idx;
        begin
            case (idx)
                5'd0:  init_delay_ms = 32'd10;
                5'd2:  init_delay_ms = 32'd5;
                5'd3:  init_delay_ms = 32'd5;
                5'd11: init_delay_ms = 32'd5;
                5'd16: init_delay_ms = 32'd10;
                5'd24: init_delay_ms = 32'd1;
                default: init_delay_ms = 32'd0;
            endcase
        end
    endfunction

    // ------------------------------------------------------------------
    // 19 条词条拼音表（每条 ≤20 字符，左侧对齐，右侧补 0）
    // ------------------------------------------------------------------
    function [159:0] word_str;
        input [4:0] widx;
        begin
            case (widx)
                5'd0:  word_str = {"da kai deng", 72'd0};          // 0x01 打开灯
                5'd1:  word_str = {"guan bi deng", 64'd0};         // 0x02 关闭灯
                5'd2:  word_str = {"deng liang yi dian", 16'd0};   // 0x03 灯调亮一点
                5'd3:  word_str = {"deng an yi dian", 40'd0};      // 0x04 灯调暗一点
                5'd4:  word_str = {"da kai feng shan", 32'd0};     // 0x05 打开风扇
                5'd5:  word_str = {"guan bi feng shan", 24'd0};    // 0x06 关闭风扇
                5'd6:  word_str = {"feng shan jia su", 32'd0};     // 0x07 风扇加速
                5'd7:  word_str = {"feng shan jian su", 24'd0};    // 0x08 风扇减速
                5'd8:  word_str = {"lian tong cha zuo", 24'd0};    // 0x09 连通插座
                5'd9:  word_str = {"duan kai cha zuo", 32'd0};     // 0x0A 断开插座
                5'd10: word_str = {"pu tong mo shi", 48'd0};       // 0x0B 普通模式
                5'd11: word_str = {"shui mian mo shi", 32'd0};     // 0x0C 睡眠模式
                5'd12: word_str = "jin ru li jia mo shi";            // 0x0D 离家模式（20 字符）
                5'd13: word_str = {"bao chi jing yin", 32'd0};     // 0x0E 保持静音
                5'd14: word_str = {"hui fu xiang ling", 24'd0};    // 0x0F 恢复响铃
                5'd15: word_str = {"guan bi", 104'd0};             // 0x10 关闭
                5'd16: word_str = {"qi dong", 104'd0};            // 0x11 启动（与QSPI基线一致）
                5'd17: word_str = {"que ren", 104'd0};             // 0x12 确认
                5'd18: word_str = {"qu xiao", 104'd0};             // 0x13 取消
                5'd19: word_str = {"xiao ge zai ma", 48'd0};        // 0x14 唤醒词「晓歌在吗」
                default: word_str = 160'd0;
            endcase
        end
    endfunction

    function [4:0] word_len;
        input [4:0] widx;
        begin
            case (widx)
                5'd0:  word_len = 5'd11;
                5'd1:  word_len = 5'd12;
                5'd2:  word_len = 5'd18;
                5'd3:  word_len = 5'd15;
                5'd4:  word_len = 5'd16;
                5'd5:  word_len = 5'd17;
                5'd6:  word_len = 5'd16;
                5'd7:  word_len = 5'd17;
                5'd8:  word_len = 5'd17;
                5'd9:  word_len = 5'd16;
                5'd10: word_len = 5'd14;
                5'd11: word_len = 5'd16;
                5'd12: word_len = 5'd20;
                5'd13: word_len = 5'd16;
                5'd14: word_len = 5'd17;
                5'd15: word_len = 5'd7;
                5'd16: word_len = 5'd7;
                5'd17: word_len = 5'd7;
                5'd18: word_len = 5'd7;
                5'd19: word_len = 5'd14;
                default: word_len = 5'd0;
            endcase
        end
    endfunction

    // ------------------------------------------------------------------
    // 内部信号
    // ------------------------------------------------------------------
    reg [4:0]  step;
    reg [4:0]  init_idx;
    reg [4:0]  word_idx;
    reg [5:0]  char_idx;
    reg [3:0]  b2_try;
    reg [1:0]  retry_cnt;
    reg [1:0]  init_try;
    reg        rearm_flag;
    reg        auto_started;

    reg [159:0] word_shift;
    reg [4:0]   word_len_lat;

    // 结果寄存器
    reg [7:0] reg_2b;
    reg [7:0] reg_29;
    reg [7:0] reg_02;
    reg [7:0] reg_bf1;
    reg [7:0] reg_b2;
    reg [7:0] reg_ba1;
    reg [7:0] reg_c5;
    reg [7:0] reg_bf2;
    reg [7:0] reg_ba2;
    reg [7:0] b2_val;

    // SPI 事务控制
    reg        spi_start;
    reg        spi_rw;
    reg [7:0]  spi_addr;
    reg [7:0]  spi_wdata;
    reg        spi_wait;
    reg        spi_rw_saved;
    reg [3:0]  spi_rd_sel;
    reg [31:0] spi_to_cnt;
    wire       spi_done;
    wire [7:0] spi_rdata;
    wire       spi_cs_n;

    // 延时控制
    reg [31:0] delay_cnt;
    reg        delay_wait;

    // CS 强制（复位时的 CS 低→高）
    reg cs_force_low;

    // 复位请求挂起：chip_reset_req 为单周期脉冲，若落在识别/回读等忙态，
    // 先锁存，等到 S_IDLE/S_WAIT/S_ERROR 空闲点再统一执行整芯片重初始化
    reg chip_reset_pending;

    // IRQ 同步
    reg [1:0] irq_sync;
    reg       irq_neg;
    reg [3:0] irq_low_cnt;

    // ------------------------------------------------------------------
    // SPI 主机
    // ------------------------------------------------------------------
    ld3320_spi #(
        .CLK_HZ  (CLK_HZ),
        .SCLK_HZ (SCLK_HZ)
    ) u_spi (
        .clk   (clk),
        .rst_n (rst_n),
        .start (spi_start),
        .rw    (spi_rw),
        .addr  (spi_addr),
        .wdata (spi_wdata),
        .busy  (),
        .done  (spi_done),
        .rdata (spi_rdata),
        .sclk  (voice_sclk),
        .cs_n  (spi_cs_n),
        .mosi  (voice_mosi),
        .miso  (voice_miso)
    );

    // 复位阶段的 CS 低→高激活脉冲；其余时间由 SPI 主机驱动
    assign voice_cs_n = cs_force_low ? 1'b0 : spi_cs_n;

    // ------------------------------------------------------------------
    // 主状态机
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state                  <= S_IDLE;
            step                   <= 4'd0;
            init_idx               <= 5'd0;
            word_idx               <= 5'd0;
            char_idx               <= 6'd0;
            b2_try                 <= 4'd0;
            retry_cnt              <= 2'd0;
            init_try               <= 2'd0;
            rearm_flag             <= 1'b0;
            auto_started           <= 1'b0;

            word_shift             <= 160'd0;
            word_len_lat           <= 5'd0;

            reg_2b                 <= 8'd0;
            reg_29                 <= 8'd0;
            reg_02                 <= 8'd0;
            reg_bf1                <= 8'd0;
            reg_b2                 <= 8'd0;
            reg_ba1                <= 8'd0;
            reg_c5                 <= 8'd0;
            reg_bf2                <= 8'd0;
            reg_ba2                <= 8'd0;
            b2_val                 <= 8'd0;

            spi_start              <= 1'b0;
            spi_rw                 <= 1'b0;
            spi_addr               <= 8'd0;
            spi_wdata              <= 8'd0;
            spi_wait               <= 1'b0;
            spi_rw_saved           <= 1'b0;
            spi_rd_sel             <= RD_NONE;
            spi_to_cnt             <= 32'd0;

            delay_cnt              <= 32'd0;
            delay_wait             <= 1'b0;

            cs_force_low           <= 1'b0;
            chip_reset_pending     <= 1'b0;

            voice_rst_n            <= 1'b0;
            voice_cmd_id           <= 8'd0;
            voice_event            <= 1'b0;
            voice_result_confirmed <= 1'b0;
            unrecog_event          <= 1'b0;
            readback_fail_cnt      <= 2'd0;
            voice_abnormal         <= 1'b0;
            init_done              <= 1'b0;
            init_error             <= 1'b0;
            busy                   <= 1'b0;

            irq_sync               <= 2'b11;
            irq_neg                <= 1'b0;
            irq_low_cnt            <= 4'd0;
        end else begin
            // 默认单周期脉冲
            voice_event            <= 1'b0;
            voice_result_confirmed <= 1'b0;

            // 复位请求挂起锁存（忙态时不会丢失）
            if (chip_reset_req) chip_reset_pending <= 1'b1;
            unrecog_event          <= 1'b0;
            voice_abnormal         <= 1'b0;
            spi_start              <= 1'b0;

            // IRQ 两级同步 + 下降沿
            irq_sync <= {irq_sync[0], voice_int_n};
            // IRQ 去抖：低电平需连续保持 9 个时钟（约 180ns）才认作有效中断，滤掉毛刺
            if (irq_sync[0] == 1'b0) begin
                if (irq_low_cnt < 4'd9) irq_low_cnt <= irq_low_cnt + 4'd1;
            end else begin
                irq_low_cnt <= 4'd0;
            end
            irq_neg <= (irq_low_cnt == 4'd8) && (irq_sync[0] == 1'b0);

            if (delay_wait) begin
                if (delay_cnt == 32'd0) begin
                    delay_wait <= 1'b0;
                end else begin
                    delay_cnt <= delay_cnt - 32'd1;
                end
            end else if (spi_wait) begin
                if (spi_done) begin
                    spi_wait <= 1'b0;
                    if (spi_rw_saved) begin
                        case (spi_rd_sel)
                            RD_2B:   reg_2b  <= spi_rdata;
                            RD_29:   reg_29  <= spi_rdata;
                            RD_02:   reg_02  <= spi_rdata;
                            RD_BF1:  reg_bf1 <= spi_rdata;
                            RD_B2:   reg_b2  <= spi_rdata;
                            RD_BA1:  reg_ba1 <= spi_rdata;
                            RD_C5:   reg_c5  <= spi_rdata;
                            RD_BF2:  reg_bf2 <= spi_rdata;
                            RD_BA2:  reg_ba2 <= spi_rdata;
                            RD_B2CK: b2_val  <= spi_rdata;
                            default: ;
                        endcase
                    end
                end else if (spi_to_cnt >= (SPI_TO_CYC - 1)) begin
                    // SPI 超时保护，避免状态机死锁
                    spi_wait <= 1'b0;
                    state    <= S_ERROR;
                    step     <= 4'd0;
                end else begin
                    spi_to_cnt <= spi_to_cnt + 32'd1;
                end
            end else begin
                case (state)
                    // --------------------------------------------------
                    S_IDLE: begin
                        busy <= 1'b0;
                        if (!auto_started) begin
                            auto_started <= 1'b1;
                            init_try     <= 2'd0;
                            state        <= S_RESET;
                            step         <= 4'd0;
                        end else if (init_req || chip_reset_req || chip_reset_pending) begin
                            chip_reset_pending <= 1'b0;
                            init_try <= 2'd0;
                            state    <= S_RESET;
                            step     <= 4'd0;
                        end
                    end

                    // --------------------------------------------------
                    S_RESET: begin
                        busy              <= 1'b1;
                        init_done         <= 1'b0;
                        init_error        <= 1'b0;
                        readback_fail_cnt <= 2'd0;
                        retry_cnt         <= 2'd0;
                        rearm_flag        <= 1'b0;
                        case (step)
                            4'd0: begin
                                voice_rst_n <= 1'b0;
                                delay_cnt   <= (MS_CYCLES * RESET_MS) - 32'd1;
                                delay_wait  <= 1'b1;
                                step        <= 4'd1;
                            end
                            4'd1: begin
                                voice_rst_n <= 1'b1;
                                delay_cnt   <= (MS_CYCLES * RESET_MS) - 32'd1;
                                delay_wait  <= 1'b1;
                                step        <= 4'd2;
                            end
                            4'd2: begin
                                cs_force_low <= 1'b1;
                                delay_cnt    <= (MS_CYCLES * CS_GAP_MS) - 32'd1;
                                delay_wait   <= 1'b1;
                                step         <= 4'd3;
                            end
                            4'd3: begin
                                cs_force_low <= 1'b0;
                                delay_cnt    <= (MS_CYCLES * CS_GAP_MS) - 32'd1;
                                delay_wait   <= 1'b1;
                                step         <= 4'd4;
                            end
                            4'd4: begin
                                init_idx <= 5'd0;
                                step     <= 4'd0;
                                state    <= S_INIT;
                            end
                            default: step <= 4'd0;
                        endcase
                    end

                    // --------------------------------------------------
                    S_INIT: begin
                        case (step)
                            4'd0: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= init_is_read(init_idx);
                                spi_addr     <= init_addr(init_idx);
                                spi_wdata    <= init_data(init_idx);
                                spi_rd_sel   <= RD_NONE;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= init_is_read(init_idx);
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd1;
                            end
                            4'd1: begin
                                if (init_delay_ms(init_idx) != 32'd0) begin
                                    delay_cnt  <= (MS_CYCLES * init_delay_ms(init_idx)) - 32'd1;
                                    delay_wait <= 1'b1;
                                end
                                step <= 4'd2;
                            end
                            4'd2: begin
                                if (init_idx >= (INIT_NUM - 1)) begin
                                    word_idx <= 5'd0;
                                    char_idx <= 6'd0;
                                    b2_try   <= 4'd0;
                                    step     <= 4'd0;
                                    state    <= S_ADD;
                                end else begin
                                    init_idx <= init_idx + 5'd1;
                                    step     <= 4'd0;
                                end
                            end
                            default: step <= 4'd0;
                        endcase
                    end

                    // --------------------------------------------------
                    S_ADD: begin
                        case (step)
                            4'd0: begin // 读 B2，等待芯片空闲
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b1;
                                spi_addr     <= 8'hB2;
                                spi_wdata    <= 8'h00;
                                spi_rd_sel   <= RD_B2CK;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b1;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd1;
                            end
                            4'd1: begin
                                if (b2_val == 8'h21) begin
                                    word_shift   <= word_str(word_idx);
                                    word_len_lat <= word_len(word_idx);
                                    char_idx     <= 6'd0;
                                    step         <= 4'd2;
                                end else if (b2_try >= 4'd9) begin
                                    if (init_try < 2'd2) begin
                                        init_try <= init_try + 2'd1;
                                        state    <= S_RESET;
                                        step     <= 4'd0;
                                    end else begin
                                        state <= S_ERROR;
                                        step  <= 4'd0;
                                    end
                                end else begin
                                    b2_try     <= b2_try + 4'd1;
                                    delay_cnt  <= (MS_CYCLES * 10) - 32'd1;
                                    delay_wait <= 1'b1;
                                    step       <= 4'd3;
                                end
                            end
                            4'd3: begin
                                step <= 4'd0;
                            end
                            4'd2: begin // C1 = ID
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hC1;
                                spi_wdata    <= {3'd0, word_idx} + 8'd1;
                                spi_rd_sel   <= RD_NONE;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd4;
                            end
                            4'd4: begin // C3 = 00
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hC3;
                                spi_wdata    <= 8'h00;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd5;
                            end
                            4'd5: begin // 08 = 04
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h08;
                                spi_wdata    <= 8'h04;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd6;
                            end
                            4'd6: begin // 1ms
                                delay_cnt  <= MS_CYCLES - 32'd1;
                                delay_wait <= 1'b1;
                                step       <= 4'd7;
                            end
                            4'd7: begin // 08 = 00
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h08;
                                spi_wdata    <= 8'h00;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd8;
                            end
                            4'd8: begin // 1ms
                                delay_cnt  <= MS_CYCLES - 32'd1;
                                delay_wait <= 1'b1;
                                step       <= 4'd9;
                            end
                            4'd9: begin // 逐字符写 FIFO_EXT
                                if ((char_idx < 6'd20) && (word_shift[159:152] != 8'h00)) begin
                                    spi_start    <= 1'b1;
                                    spi_rw       <= 1'b0;
                                    spi_addr     <= 8'h05;
                                    spi_wdata    <= word_shift[159:152];
                                    spi_wait     <= 1'b1;
                                    spi_rw_saved <= 1'b0;
                                    spi_to_cnt   <= 32'd0;
                                    word_shift   <= {word_shift[151:0], 8'h00};
                                    char_idx     <= char_idx + 6'd1;
                                    step         <= 4'd9;
                                end else begin
                                    step <= 4'd10;
                                end
                            end
                            4'd10: begin // B9 = 长度
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hB9;
                                spi_wdata    <= {3'd0, word_len_lat};
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd11;
                            end
                            4'd11: begin // B2 = FF
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hB2;
                                spi_wdata    <= 8'hFF;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd12;
                            end
                            4'd12: begin // 37 = 04，提交词条
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h37;
                                spi_wdata    <= 8'h04;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd13;
                            end
                            4'd13: begin
                                if (word_idx >= (WORD_NUM - 1)) begin
                                    step  <= 4'd0;
                                    state <= S_RUN;
                                end else begin
                                    word_idx <= word_idx + 5'd1;
                                    char_idx <= 6'd0;
                                    b2_try   <= 4'd0;
                                    step     <= 4'd0;
                                end
                            end
                            default: step <= 4'd0;
                        endcase
                    end

                    // --------------------------------------------------
                    S_RUN: begin
                        case (step)
                            4'd0: begin // MIC_VOL：由 tune_mic_gain 运行时给定
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h35;
                                spi_wdata    <= tune_mic_gain;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                b2_try       <= 4'd0;
                                step         <= 4'd1;
                            end
                            4'd1: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h1C;
                                spi_wdata    <= 8'h09;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd2;
                            end
                            4'd2: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hBD;
                                spi_wdata    <= 8'h20;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd3;
                            end
                            4'd3: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h08;
                                spi_wdata    <= 8'h01;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd4;
                            end
                            4'd4: begin
                                delay_cnt  <= MS_CYCLES - 32'd1;
                                delay_wait <= 1'b1;
                                step       <= 4'd5;
                            end
                            4'd5: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h08;
                                spi_wdata    <= 8'h00;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd6;
                            end
                            4'd6: begin
                                delay_cnt  <= MS_CYCLES - 32'd1;
                                delay_wait <= 1'b1;
                                step       <= 4'd7;
                            end
                            4'd7: begin // 读 B2
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b1;
                                spi_addr     <= 8'hB2;
                                spi_wdata    <= 8'h00;
                                spi_rd_sel   <= RD_B2CK;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b1;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd8;
                            end
                            4'd8: begin
                                if (b2_val == 8'h21) begin
                                    step <= 4'd9;
                                end else if (b2_try >= 4'd9) begin
                                    if (rearm_flag) begin
                                        rearm_flag <= 1'b0;
                                        init_try   <= 2'd0;
                                        state      <= S_RESET;
                                        step       <= 4'd0;
                                    end else if (init_try < 2'd2) begin
                                        init_try <= init_try + 2'd1;
                                        state    <= S_RESET;
                                        step     <= 4'd0;
                                    end else begin
                                        state <= S_ERROR;
                                        step  <= 4'd0;
                                    end
                                end else begin
                                    b2_try     <= b2_try + 4'd1;
                                    delay_cnt  <= (MS_CYCLES * 10) - 32'd1;
                                    delay_wait <= 1'b1;
                                    step       <= 4'd15;
                                end
                            end
                            4'd9: begin // B2 = FF
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hB2;
                                spi_wdata    <= 8'hFF;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 5'd17;
                            end
                            5'd17: begin // B3：VAD 抗噪（tune_vad）
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hB3;
                                spi_wdata    <= tune_vad;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 5'd18;
                            end
                            5'd18: begin // B4：VAD 起始时间（tune_vad_start）
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hB4;
                                spi_wdata    <= tune_vad_start;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 5'd19;
                            end
                            5'd19: begin // B7：起始忽略帧（tune_pass_frame）
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hB7;
                                spi_wdata    <= tune_pass_frame;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd10;
                            end
                            4'd10: begin // 37 = 06
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h37;
                                spi_wdata    <= 8'h06;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd11;
                            end
                            4'd11: begin // 5ms
                                delay_cnt  <= (MS_CYCLES * 5) - 32'd1;
                                delay_wait <= 1'b1;
                                step       <= 4'd12;
                            end
                            4'd12: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h1C;
                                spi_wdata    <= 8'h0B;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd13;
                            end
                            4'd13: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'h29;
                                spi_wdata    <= 8'h10;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 4'd14;
                            end
                            4'd14: begin
                                spi_start    <= 1'b1;
                                spi_rw       <= 1'b0;
                                spi_addr     <= 8'hBD;
                                spi_wdata    <= 8'h00;
                                spi_wait     <= 1'b1;
                                spi_rw_saved <= 1'b0;
                                spi_to_cnt   <= 32'd0;
                                step         <= 5'd16;
                            end
                            4'd15: begin // B2 忙等待后重读
                                step <= 4'd7;
                            end
                            5'd16: begin
                                if (rearm_flag) begin
                                    rearm_flag <= 1'b0;
                                    busy       <= 1'b0;
                                    step       <= 4'd0;
                                    state      <= S_WAIT;
                                end else begin
                                    init_done <= 1'b1;
                                    init_try  <= 2'd0;
                                    busy      <= 1'b0;
                                    step      <= 4'd0;
                                    state     <= S_WAIT;
                                end
                            end
                            default: step <= 4'd0;
                        endcase
                    end

                    // --------------------------------------------------
                    S_WAIT: begin
                        busy <= 1'b0;
                        if (chip_reset_req || init_req || chip_reset_pending) begin
                            chip_reset_pending <= 1'b0;
                            init_try <= 2'd0;
                            state    <= S_RESET;
                            step     <= 4'd0;
                        end else if (irq_neg) begin
                            retry_cnt         <= 2'd0;
                            readback_fail_cnt <= 2'd0;
                            state             <= S_READ;
                            step              <= 4'd0;
                        end
                    end

                    // --------------------------------------------------
                    S_READ: begin
                        busy <= 1'b1;
                        case (step)
                            4'd0: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'h2B; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_2B; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd1;
                            end
                            4'd1: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'h29; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_29; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd2;
                            end
                            4'd2: begin
                                spi_start<=1'b1; spi_rw<=1'b0; spi_addr<=8'h29; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_NONE; spi_wait<=1'b1; spi_rw_saved<=1'b0; spi_to_cnt<=32'd0;
                                step<=4'd3;
                            end
                            4'd3: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'h02; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_02; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd4;
                            end
                            4'd4: begin
                                spi_start<=1'b1; spi_rw<=1'b0; spi_addr<=8'h02; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_NONE; spi_wait<=1'b1; spi_rw_saved<=1'b0; spi_to_cnt<=32'd0;
                                step<=4'd5;
                            end
                            4'd5: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'hBF; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_BF1; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd6;
                            end
                            4'd6: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'hB2; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_B2; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd7;
                            end
                            4'd7: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'hBA; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_BA1; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd8;
                            end
                            4'd8: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'hC5; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_C5; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd9;
                            end
                            4'd9: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'hBF; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_BF2; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd10;
                            end
                            4'd10: begin
                                spi_start<=1'b1; spi_rw<=1'b1; spi_addr<=8'hBA; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_BA2; spi_wait<=1'b1; spi_rw_saved<=1'b1; spi_to_cnt<=32'd0;
                                step<=4'd11;
                            end
                            4'd11: begin
                                step  <= 4'd0;
                                state <= S_VERIFY;
                            end
                            default: step <= 4'd0;
                        endcase
                    end

                    // --------------------------------------------------
                    S_VERIFY: begin
                        if ((reg_2b & 8'h08) != 8'h00) begin
                            // 芯片内部错误（0x2B.bit3）：按手册需复位后重新初始化
                            readback_fail_cnt <= 2'd3;
                            voice_abnormal    <= 1'b1;
                            retry_cnt         <= 2'd0;
                            init_try          <= 2'd0;
                            step              <= 4'd0;
                            state             <= S_RESET;
                        end else if ((reg_2b & 8'h10) == 8'h00) begin
                            // 非 ASR 中断（FIFO/噪声毛刺）：静默忽略，不提示、不计数
                            retry_cnt         <= 2'd0;
                            readback_fail_cnt <= 2'd0;
                            step              <= 4'd0;
                            state             <= S_CLEAR;
                        end else if ((reg_bf1 == 8'h35) &&
                                     (reg_b2  == 8'h21) &&
                                     (reg_ba1 >= 8'd1) && (reg_ba1 <= 8'd4) &&
                                     (reg_bf2 == 8'h35) &&
                                     (reg_ba2 == reg_ba1) &&
                                     (reg_c5  >= 8'd1) && (reg_c5 <= WORD_NUM)) begin
                            // 回读校验通过
                            voice_cmd_id           <= reg_c5;
                            voice_event            <= 1'b1;
                            voice_result_confirmed <= 1'b1;
                            readback_fail_cnt      <= 2'd0;
                            retry_cnt              <= 2'd0;
                            step                   <= 4'd0;
                            state                  <= S_CLEAR;
                        end else if ((reg_bf1 == 8'h35) && (reg_b2 == 8'h21) &&
                                     ((reg_ba1 == 8'd0) || (reg_ba1 > 8'd4))) begin
                            // 有效 ASR 结束但无候选（BF/B2 正常，BA=0 或 >4）
                            unrecog_event     <= 1'b1;
                            readback_fail_cnt <= 2'd0;
                            retry_cnt         <= 2'd0;
                            step              <= 4'd0;
                            state             <= S_CLEAR;
                        end else if (retry_cnt >= (VERIFY_RETRY - 1)) begin
                            // 连续 3 次回读失败：提示并复位语音芯片
                            readback_fail_cnt <= 2'd3;
                            voice_abnormal    <= 1'b1;
                            retry_cnt         <= 2'd0;
                            init_try          <= 2'd0;
                            step              <= 4'd0;
                            state             <= S_RESET;
                        end else begin
                            retry_cnt         <= retry_cnt + 2'd1;
                            readback_fail_cnt <= retry_cnt + 2'd1;
                            step              <= 4'd0;
                            state             <= S_READ;
                        end
                    end

                    // --------------------------------------------------
                    S_CLEAR: begin
                        busy <= 1'b1;
                        case (step)
                            4'd0: begin
                                spi_start<=1'b1; spi_rw<=1'b0; spi_addr<=8'h2B; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_NONE; spi_wait<=1'b1; spi_rw_saved<=1'b0; spi_to_cnt<=32'd0;
                                step<=4'd1;
                            end
                            4'd1: begin
                                spi_start<=1'b1; spi_rw<=1'b0; spi_addr<=8'h1C; spi_wdata<=8'h00;
                                spi_rd_sel<=RD_NONE; spi_wait<=1'b1; spi_rw_saved<=1'b0; spi_to_cnt<=32'd0;
                                step<=4'd2;
                            end
                            4'd2: begin
                                rearm_flag <= 1'b1;
                                step       <= 4'd0;
                                state      <= S_RUN;
                            end
                            default: step <= 4'd0;
                        endcase
                    end

                    // --------------------------------------------------
                    // 初始化失败：保持复位 200ms 后自动重试，避免冷启动时
                    // LD3320 电源/晶振尚未就绪导致一次失败后永久失效
                    S_ERROR: begin
                        busy        <= 1'b0;
                        init_error  <= 1'b1;
                        init_done   <= 1'b0;
                        voice_rst_n <= 1'b0;
                        cs_force_low<= 1'b0;
                        if (init_req || chip_reset_req || chip_reset_pending) begin
                            chip_reset_pending <= 1'b0;
                            init_try <= 2'd0;
                            state    <= S_RESET;
                            step     <= 4'd0;
                        end else begin
                            case (step)
                                4'd0: begin
                                    delay_cnt  <= (MS_CYCLES * 200) - 32'd1;
                                    delay_wait <= 1'b1;
                                    step       <= 4'd1;
                                end
                                4'd1: begin
                                    init_try <= 2'd0;
                                    state    <= S_RESET;
                                    step     <= 4'd0;
                                end
                                default: step <= 4'd0;
                            endcase
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
