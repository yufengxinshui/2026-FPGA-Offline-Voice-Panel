`timescale 1ns / 1ps
// ============================================================================
// 模型名  : model_ld3320
// 功能    : LD3320 行为模型（SPI Mode 1 从机 + 寄存器堆 + 词条/结果/异常注入）
// 依据    : LD3320 开发手册 §二（SPI）、§四（初始化/词条/识别/中断）
// 说明    :
//   - 下降沿采样 MOSI，上升沿驱动 MISO；每事务 24 bit
//   - 写 0x04 / 读 0x05；CS 全程低有效
//   - 可注入：无结果、回读状态不一致、非法 ID、无 IRQ、SPI 不响应、复位无效
//   - 仅用于仿真，不可综合
// ============================================================================

module model_ld3320 #(
    parameter integer IRQ_DELAY_CYCLES = 500000
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        cs_n,
    input  wire        sclk,
    input  wire        mosi,
    output reg         miso,
    input  wire        rstb,
    output reg         irq_n,

    // 异常注入
    input  wire        inject_valid,
    input  wire        inject_hold,          // 1=冻结识别结果（M5 系统 TB 用；=== 判断，M4 TB 不接不受影响）
    input  wire        inject_unrecog,
    input  wire        inject_status_mismatch,
    input  wire [3:0]  inject_mismatch_times,
    input  wire        inject_illegal_id,
    input  wire [7:0]  inject_word_id,
    input  wire [7:0]  inject_ba,
    input  wire        inject_no_irq,
    input  wire        inject_spi_dead,
    input  wire        inject_reset_stuck,

    // 观测
    output reg  [7:0]  word_count,
    output reg  [7:0]  last_word_id,
    output reg  [7:0]  reset_count,
    output reg  [15:0] trans_count,
    output reg         protocol_error,
    output reg         word_overflow
);

    // ------------------------------------------------------------------
    // 存储
    // ------------------------------------------------------------------
    reg [7:0] regs [0:255];

    reg [7:0] wr_addr_log [0:2047];
    reg [7:0] wr_data_log [0:2047];
    reg [15:0] wr_count;

    reg [7:0] rd_addr_log [0:1023];
    reg [15:0] rd_count;

    reg [7:0] word_id_log  [0:49];
    reg [7:0] word_len_log [0:49];
    reg [7:0] word_chars   [0:999];   // 50 词 × 20 字符

    reg [7:0] fifo_buf [0:19];
    reg [5:0] fifo_len;
    reg [7:0] cur_word_id;

    // ------------------------------------------------------------------
    // SPI 从机状态
    // ------------------------------------------------------------------
    reg        sclk_d;
    reg        cs_d;
    reg        rstb_d;
    reg [5:0]  bit_cnt;
    reg [23:0] shift_in;
    reg [7:0]  shift_out;
    reg        rd_active;
    reg        sclk_seen;

    // 回读注入
    reg [7:0]  bf_rd_cnt;
    reg [3:0]  mismatch_left;
    reg        mismatch_this;

    // ASR 调度
    reg        asr_pending;
    reg [31:0] asr_delay;

    integer i;
    integer j;

    // ------------------------------------------------------------------
    // 芯片状态清空（复位/软复位）
    // ------------------------------------------------------------------
    task clear_chip;
        begin
            for (i = 0; i < 256; i = i + 1) begin
                regs[i] <= 8'h00;
            end
            regs[8'hB2] <= 8'h21;
            word_count    <= 8'd0;
            last_word_id  <= 8'd0;
            cur_word_id   <= 8'd0;
            fifo_len      <= 6'd0;
            word_overflow <= 1'b0;
            bf_rd_cnt     <= 8'd0;
            mismatch_left <= 4'd0;
            mismatch_this <= 1'b0;
            asr_pending   <= 1'b0;
            asr_delay     <= 32'd0;
            irq_n         <= 1'b1;
            miso          <= 1'b0;
            rd_active     <= 1'b0;
            shift_out     <= 8'd0;
        end
    endtask

    // ------------------------------------------------------------------
    // 主流程
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_d        <= 1'b0;
            cs_d          <= 1'b1;
            rstb_d        <= 1'b0;
            bit_cnt       <= 6'd0;
            shift_in      <= 24'd0;
            shift_out     <= 8'd0;
            rd_active     <= 1'b0;
            sclk_seen     <= 1'b0;
            miso          <= 1'b0;
            irq_n         <= 1'b1;
            bf_rd_cnt     <= 8'd0;
            mismatch_left <= 4'd0;
            mismatch_this <= 1'b0;
            asr_pending   <= 1'b0;
            asr_delay     <= 32'd0;
            word_count    <= 8'd0;
            last_word_id  <= 8'd0;
            reset_count   <= 8'd0;
            trans_count   <= 16'd0;
            protocol_error<= 1'b0;
            word_overflow <= 1'b0;
            cur_word_id   <= 8'd0;
            fifo_len      <= 6'd0;
            wr_count      <= 16'd0;
            rd_count      <= 16'd0;
            for (j = 0; j < 256; j = j + 1) begin
                regs[j] <= 8'h00;
            end
            regs[8'hB2] <= 8'h21;
            for (j = 0; j < 2048; j = j + 1) begin
                wr_addr_log[j] <= 8'h00;
                wr_data_log[j] <= 8'h00;
            end
            for (j = 0; j < 1024; j = j + 1) begin
                rd_addr_log[j] <= 8'h00;
            end
            for (j = 0; j < 50; j = j + 1) begin
                word_id_log[j]  <= 8'h00;
                word_len_log[j] <= 8'h00;
            end
            for (j = 0; j < 1000; j = j + 1) begin
                word_chars[j] <= 8'h00;
            end
            for (j = 0; j < 20; j = j + 1) begin
                fifo_buf[j] <= 8'h00;
            end
        end else begin
            sclk_d <= sclk;
            cs_d   <= cs_n;
            rstb_d <= rstb;

            // ---- 芯片硬复位（RSTB 下降沿）----
            if (rstb_d && !rstb) begin
                if (!inject_reset_stuck) begin
                    clear_chip;
                end
            end
            if (!rstb_d && rstb) begin
                reset_count <= reset_count + 8'd1;
            end

            // ---- CS 下降沿：开始事务 ----
            if (cs_d && !cs_n) begin
                bit_cnt   <= 6'd0;
                shift_in  <= 24'd0;
                shift_out <= 8'd0;
                rd_active <= 1'b0;
                sclk_seen <= 1'b0;
                miso      <= 1'b0;
            end

            // ---- SCLK 下降沿：采样 MOSI ----
            if (!cs_n && sclk_d && !sclk) begin
                sclk_seen <= 1'b1;
                shift_in  <= {shift_in[22:0], mosi};
                bit_cnt   <= bit_cnt + 6'd1;

                // 第 16 个下降沿：命令+地址已到齐，装载读数据
                if (bit_cnt == 6'd15) begin
                    if (shift_in[14:7] == 8'h05) begin
                        rd_active <= 1'b1;
                        if (inject_spi_dead || inject_reset_stuck) begin
                            shift_out <= 8'h00;
                        end else begin
                            case ({shift_in[6:0], mosi})
                                8'h2B: shift_out <= regs[8'h2B];
                                8'hBF: begin
                                    if (inject_status_mismatch && bf_rd_cnt[0] && (mismatch_left != 4'd0)) begin
                                        shift_out     <= 8'h00;
                                        mismatch_left <= mismatch_left - 4'd1;
                                        mismatch_this <= 1'b1;
                                    end else begin
                                        shift_out <= regs[8'hBF];
                                        if (!bf_rd_cnt[0]) begin
                                            mismatch_this <= 1'b0;
                                        end
                                    end
                                    bf_rd_cnt <= bf_rd_cnt + 8'd1;
                                end
                                8'hBA: begin
                                    if (mismatch_this) begin
                                        shift_out <= 8'h00;
                                    end else begin
                                        shift_out <= regs[8'hBA];
                                    end
                                end
                                default: shift_out <= regs[{shift_in[6:0], mosi}];
                            endcase
                        end
                    end else begin
                        rd_active <= 1'b0;
                    end
                end
            end

            // ---- SCLK 上升沿：驱动 MISO ----
            if (!cs_n && !sclk_d && sclk) begin
                if (rd_active && (bit_cnt >= 6'd16)) begin
                    miso      <= shift_out[7];
                    shift_out <= {shift_out[6:0], 1'b0};
                end else begin
                    miso <= 1'b0;
                end
            end

            // ---- CS 上升沿：完成事务并解析 ----
            if (!cs_d && cs_n) begin
                if (sclk_seen) begin
                    trans_count <= trans_count + 16'd1;
                    if (bit_cnt != 6'd24) begin
                        protocol_error <= 1'b1;
                    end
                    if (sclk != 1'b0) begin
                        protocol_error <= 1'b1;
                    end

                    if (shift_in[23:16] == 8'h04) begin
                        // 写事务
                        wr_addr_log[wr_count] <= shift_in[15:8];
                        wr_data_log[wr_count] <= shift_in[7:0];
                        wr_count <= wr_count + 16'd1;

                        if (!inject_spi_dead && !inject_reset_stuck) begin
                            if ((shift_in[15:8] == 8'h17) && (shift_in[7:0] == 8'h35)) begin
                                clear_chip;
                            end else begin
                                if (shift_in[15:8] != 8'hB2) begin
                                    regs[shift_in[15:8]] <= shift_in[7:0];
                                end

                                case (shift_in[15:8])
                                    8'h08: begin
                                        if (shift_in[2]) begin // 0x04 清 FIFO_EXT
                                            fifo_len <= 6'd0;
                                        end
                                    end
                                    8'h05: begin
                                        if (fifo_len < 6'd20) begin
                                            fifo_buf[fifo_len] <= shift_in[7:0];
                                            fifo_len <= fifo_len + 6'd1;
                                        end
                                    end
                                    8'hC1: begin
                                        cur_word_id <= shift_in[7:0];
                                    end
                                    8'h37: begin
                                        if (shift_in[7:0] == 8'h04) begin
                                            // 提交一条词条
                                            word_id_log[word_count]  <= cur_word_id;
                                            word_len_log[word_count] <= regs[8'hB9];
                                            for (i = 0; i < 20; i = i + 1) begin
                                                word_chars[word_count*20 + i] <= fifo_buf[i];
                                            end
                                            last_word_id <= cur_word_id;
                                            if (word_count < 8'd50) begin
                                                word_count <= word_count + 8'd1;
                                            end else begin
                                                word_overflow <= 1'b1;
                                            end
                                        end else if (shift_in[7:0] == 8'h06) begin
                                            // 启动 ASR
                                            bf_rd_cnt     <= 8'd0;
                                            mismatch_this <= 1'b0;
                                            mismatch_left <= inject_status_mismatch ? inject_mismatch_times : 4'd0;
                                            asr_delay     <= IRQ_DELAY_CYCLES;
                                            asr_pending   <= 1'b1;
                                            irq_n         <= 1'b1;
                                        end
                                    end
                                    8'hB2: begin
                                        if (shift_in[7:0] == 8'h21) begin
                                            regs[8'hB2] <= 8'h21;
                                        end
                                        // 0xFF 是启动命令，不改变 B2 空闲值
                                    end
                                    8'h2B: begin
                                        if (shift_in[7:0] == 8'h00) begin
                                            irq_n <= 1'b1;
                                        end
                                    end
                                    8'h1C: begin
                                        if (shift_in[7:0] == 8'h00) begin
                                            irq_n <= 1'b1;
                                        end
                                    end
                                    default: ;
                                endcase
                            end
                        end
                    end else if (shift_in[23:16] == 8'h05) begin
                        // 读事务
                        rd_addr_log[rd_count] <= shift_in[15:8];
                        rd_count <= rd_count + 16'd1;
                    end else begin
                        protocol_error <= 1'b1;
                    end
                end
                rd_active <= 1'b0;
                miso      <= 1'b0;
            end

            // ---- 空闲时 SCLK 必须为低 ----
            if (cs_n && (sclk_d != sclk)) begin
                protocol_error <= 1'b1;
            end

            // ---- ASR 结果调度 ----
            if (asr_pending) begin
                if (inject_hold === 1'b1) begin
                    // 保持：冻结倒计时，等待 TB 释放
                end else if (asr_delay == 32'd0) begin
                    asr_pending <= 1'b0;
                    if (!inject_no_irq) begin
                        regs[8'hB2] <= 8'h21;
                        if (inject_unrecog) begin
                            regs[8'h2B] <= 8'h10;   // 真实芯片：ASR 结束（无候选）仍置结果位
                            regs[8'hBF] <= 8'h35;
                            regs[8'hBA] <= 8'h00;
                            regs[8'hC5] <= 8'h00;
                        end else if (inject_valid) begin
                            regs[8'h2B] <= 8'h10;
                            regs[8'hBF] <= 8'h35;
                            regs[8'hBA] <= (inject_ba == 8'd0) ? 8'd1 : inject_ba;
                            regs[8'hC5] <= inject_illegal_id ? 8'h00 : inject_word_id;
                        end else begin
                            regs[8'h2B] <= 8'h00;
                            regs[8'hBF] <= 8'h35;
                            regs[8'hBA] <= 8'h00;
                            regs[8'hC5] <= 8'h00;
                        end
                        irq_n <= 1'b0;
                    end
                end else begin
                    asr_delay <= asr_delay - 32'd1;
                end
            end
        end
    end

endmodule
