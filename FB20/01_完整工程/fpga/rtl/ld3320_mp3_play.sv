// ============================================================================
// LD3320 MP3 播放控制器。
// 流程依据 ICRoute《LD3320 开发手册》“声音播放”和 LibDriver LD3320：
// 通用/MP3 初始化 -> 音量 -> FIFO 数据 -> 启动播放 -> 中断续装/结束通知 -> 清理。
// FIFO_DATA=01h，FIFO 满标志为 06h.bit3；BC=01h 通知数据结束，BA.bit5 表示解码结束。
// 本模块不直接驱动物理引脚，只发出事务，由 ld3320_adapter 内唯一的 ld3320_spi 执行。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"

module ld3320_mp3_play #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer PROFILE_MHZ = `PANEL_LD_PROFILE_MHZ,
    parameter bit USE_IRQ = `PANEL_LD_USE_IRQ,
    parameter integer POLL_MS = `PANEL_LD_POLL_MS,
    // 与唤醒层 5 秒看门狗保持一致；异常时必须及时退出 MP3 并恢复 ASR。
    parameter integer PLAY_TIMEOUT_MS = 5_000,
    parameter [3:0] VOLUME = 4'd8
) (
    input  wire        clk, rst,
    input  wire        tick_ms,
    input  wire        start,
    input  wire [1:0]  clip_id,
    output wire        busy,
    output reg         done,
    output reg         error,
    output wire [1:0]  active_clip,
    input  wire        irq_n,
    output wire        req_valid,
    input  wire        req_ready,
    output wire        req_read,
    output wire [7:0]  req_addr,
    output wire [7:0]  req_data,
    input  wire        req_done,
    input  wire [7:0]  req_rdata,
    output wire        stream_valid,
    input  wire        stream_ready,
    output wire [7:0]  stream_addr,
    output wire [31:0] stream_data,
    output wire [2:0]  stream_len,
    input  wire        stream_done
);
    localparam integer MS_CYCLES = CLK_HZ / 1000;
    localparam integer POLL_CYCLES = POLL_MS * MS_CYCLES;
    localparam integer TIME_W = $clog2(PLAY_TIMEOUT_MS + 1);
    localparam [31:0] MP3_PLL_24 = 32'h0B0F182C;
    localparam [31:0] MP3_PLL_22 = 32'h0A0F182B;
    wire [31:0] mp3_pll = PROFILE_MHZ == 22 ? MP3_PLL_22 : MP3_PLL_24;

    localparam [4:0] S_IDLE=0, S_REG=1, S_FIFO_CHECK=2, S_ROM_ADDR=3,
        S_ROM_CAP=4, S_STREAM=5, S_WAIT_IRQ=6, S_IRQ_FLAG=7,
        S_IRQ_INT_CONF=8, S_IRQ_FIFO_CONF=9, S_IRQ_AUX=10,
        S_DONE=11, S_ERROR=12;
    localparam [3:0] Q_INIT=0, Q_VOLUME=1, Q_CLEAR=2, Q_START=3,
        Q_DISABLE_IRQ=4, Q_RESTORE_IRQ=5, Q_END_NOTIFY=6,
        Q_CLEANUP=7, Q_ERROR_CLEANUP=8;

    reg [4:0] state;
    reg [3:0] seq_id;
    reg [5:0] step;
    reg [31:0] delay_left;
    reg waiting, stream_waiting;
    reg [1:0] selected_clip;
    reg [15:0] position, chunk_length;
    reg [2:0] chunk_index;
    reg [31:0] chunk_data;
    reg initial_load;
    reg [7:0] saved_int_conf, saved_fifo_conf;
    reg [31:0] poll_count;
    reg [TIME_W-1:0] play_elapsed;
    (* ASYNC_REG = "TRUE" *) reg [1:0] irq_sync;

    wire [15:0] rom_length;
    reg [7:0] rom_data;
    wire [15:0] rom_addr = position + chunk_index;
    ld3320_prompt_rom prompt_rom (
        .clk(clk), .clip_id(selected_clip), .addr(rom_addr),
        .data(rom_data), .length(rom_length)
    );

    reg seq_id_read;
    reg [7:0] seq_id_addr, seq_id_data;
    reg [3:0] seq_id_delay_ms;

    assign busy = state != S_IDLE;
    assign active_clip = selected_clip;
    assign req_valid = ((state == S_REG && seq_id != Q_CLEANUP && seq_id != Q_ERROR_CLEANUP) ||
                        state == S_FIFO_CHECK || state == S_IRQ_FLAG ||
                        state == S_IRQ_INT_CONF || state == S_IRQ_FIFO_CONF || state == S_IRQ_AUX ||
                        (state == S_REG && (seq_id == Q_CLEANUP || seq_id == Q_ERROR_CLEANUP))) &&
                       !waiting && delay_left == 0 && !rst;
    assign req_read = state == S_FIFO_CHECK || state == S_IRQ_FLAG ||
                      state == S_IRQ_INT_CONF || state == S_IRQ_FIFO_CONF || state == S_IRQ_AUX ||
                      (state == S_REG && seq_id == Q_INIT && (step == 0 || step == 2));
    assign req_addr = state == S_FIFO_CHECK ? 8'h06 :
                      state == S_IRQ_FLAG ? 8'h2B :
                      state == S_IRQ_INT_CONF ? 8'h29 :
                      state == S_IRQ_FIFO_CONF ? 8'h02 :
                      state == S_IRQ_AUX ? 8'hBA : seq_id_addr;
    assign req_data = state == S_REG ? seq_id_data : 8'h00;
    assign stream_valid = state == S_STREAM && !stream_waiting && !rst;
    assign stream_addr = 8'h01;
    assign stream_data = chunk_data;
    assign stream_len = chunk_length[2:0];

    // 寄存器顺序与手册/LibDriver 对齐；延时只影响事务发起，不占用额外时钟域。
    always @* begin
        seq_id_read = 0;
        seq_id_addr = 0;
        seq_id_data = 0;
        seq_id_delay_ms = 0;
        case (seq_id)
            Q_INIT: case (step)
                0: begin seq_id_read=1; seq_id_addr=8'h06; end
                1: begin seq_id_addr=8'h17; seq_id_data=8'h35; seq_id_delay_ms=10; end
                2: begin seq_id_read=1; seq_id_addr=8'h06; end
                3: begin seq_id_addr=8'h89; seq_id_data=8'h03; seq_id_delay_ms=5; end
                4: begin seq_id_addr=8'hCF; seq_id_data=8'h43; seq_id_delay_ms=5; end
                5: begin seq_id_addr=8'hCB; seq_id_data=8'h02; end
                6: begin seq_id_addr=8'h11; seq_id_data=mp3_pll[31:24]; end
                7: begin seq_id_addr=8'h1E; seq_id_data=8'h00; end
                8: begin seq_id_addr=8'h19; seq_id_data=mp3_pll[23:16]; end
                9: begin seq_id_addr=8'h1B; seq_id_data=mp3_pll[15:8]; end
                10: begin seq_id_addr=8'h1D; seq_id_data=mp3_pll[7:0]; seq_id_delay_ms=10; end
                11: begin seq_id_addr=8'hCD; seq_id_data=8'h04; end
                12: begin seq_id_addr=8'h17; seq_id_data=8'h4C; seq_id_delay_ms=5; end
                13: begin seq_id_addr=8'hB9; seq_id_data=8'h00; end
                14: begin seq_id_addr=8'hCF; seq_id_data=8'h4F; end
                15: begin seq_id_addr=8'h6F; seq_id_data=8'hFF; end
                16: begin seq_id_addr=8'hBD; seq_id_data=8'h02; end
                17: begin seq_id_addr=8'h17; seq_id_data=8'h48; seq_id_delay_ms=10; end
                18: begin seq_id_addr=8'h85; seq_id_data=8'h52; end
                19: begin seq_id_addr=8'h8F; seq_id_data=8'h00; end
                20: begin seq_id_addr=8'h81; seq_id_data=8'h00; end
                21: begin seq_id_addr=8'h83; seq_id_data=8'h00; seq_id_delay_ms=2; end
                22: begin seq_id_addr=8'h8E; seq_id_data=8'hFF; end
                23: begin seq_id_addr=8'h8D; seq_id_data=8'hFF; seq_id_delay_ms=2; end
                24: begin seq_id_addr=8'h87; seq_id_data=8'hFF; end
                25: begin seq_id_addr=8'h89; seq_id_data=8'hFF; seq_id_delay_ms=2; end
                26: begin seq_id_addr=8'h22; seq_id_data=8'h00; end
                27: begin seq_id_addr=8'h23; seq_id_data=8'h00; end
                28: begin seq_id_addr=8'h20; seq_id_data=8'hEF; end
                29: begin seq_id_addr=8'h21; seq_id_data=8'h07; end
                30: begin seq_id_addr=8'h24; seq_id_data=8'h77; end
                31: begin seq_id_addr=8'h25; seq_id_data=8'h03; end
                32: begin seq_id_addr=8'h26; seq_id_data=8'hBB; end
                33: begin seq_id_addr=8'h27; seq_id_data=8'h01; end
                default: ;
            endcase
            Q_VOLUME: case (step)
                0: begin seq_id_addr=8'h8E; seq_id_data=8'hC3 | {2'b00,(4'd15-VOLUME),2'b00}; end
                1: begin seq_id_addr=8'h87; seq_id_data=8'hFF; end
                default: ;
            endcase
            Q_CLEAR: case (step)
                0: begin seq_id_addr=8'h08; seq_id_data=8'h01; seq_id_delay_ms=1; end
                1: begin seq_id_addr=8'h08; seq_id_data=8'h00; seq_id_delay_ms=1; end
                default: ;
            endcase
            Q_START: case (step)
                0: begin seq_id_addr=8'hBA; seq_id_data=8'h00; end
                1: begin seq_id_addr=8'h17; seq_id_data=8'h48; end
                2: begin seq_id_addr=8'h33; seq_id_data=8'h01; end
                3: begin seq_id_addr=8'h29; seq_id_data=8'h04; end
                4: begin seq_id_addr=8'h02; seq_id_data=8'h01; end
                5: begin seq_id_addr=8'h85; seq_id_data=8'h5A; end
                default: ;
            endcase
            Q_DISABLE_IRQ: case (step)
                0: begin seq_id_addr=8'h29; seq_id_data=8'h00; end
                1: begin seq_id_addr=8'h02; seq_id_data=8'h00; end
                default: ;
            endcase
            Q_RESTORE_IRQ: case (step)
                0: begin seq_id_addr=8'h29; seq_id_data=saved_int_conf; end
                1: begin seq_id_addr=8'h02; seq_id_data=saved_fifo_conf; end
                default: ;
            endcase
            Q_END_NOTIFY: case (step)
                0: begin seq_id_addr=8'hBC; seq_id_data=8'h01; end
                1: begin seq_id_addr=8'h29; seq_id_data=8'h10; end
                default: ;
            endcase
            Q_CLEANUP: case (step)
                0: begin seq_id_addr=8'h2B; seq_id_data=8'h00; end
                1: begin seq_id_addr=8'hBA; seq_id_data=8'h00; end
                2: begin seq_id_addr=8'hBC; seq_id_data=8'h00; end
                3: begin seq_id_addr=8'h08; seq_id_data=8'h01; seq_id_delay_ms=1; end
                4: begin seq_id_addr=8'h08; seq_id_data=8'h00; seq_id_delay_ms=1; end
                5: begin seq_id_addr=8'h33; seq_id_data=8'h00; end
                default: ;
            endcase
            Q_ERROR_CLEANUP: case (step)
                0: begin seq_id_addr=8'h2B; seq_id_data=8'h00; end
                1: begin seq_id_addr=8'h29; seq_id_data=8'h00; end
                2: begin seq_id_addr=8'h02; seq_id_data=8'h00; end
                3: begin seq_id_addr=8'h33; seq_id_data=8'h00; end
                default: ;
            endcase
            default: ;
        endcase
    end

    task automatic start_seq_id(input [3:0] next_seq_id);
        seq_id <= next_seq_id;
        step <= 0;
        waiting <= 0;
        state <= S_REG;
    endtask

    task automatic fail_playback;
        start_seq_id(Q_ERROR_CLEANUP);
    endtask

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            seq_id <= Q_INIT;
            step <= 0;
            delay_left <= 0;
            waiting <= 0;
            stream_waiting <= 0;
            selected_clip <= 0;
            position <= 0;
            chunk_length <= 0;
            chunk_index <= 0;
            chunk_data <= 0;
            initial_load <= 0;
            saved_int_conf <= 8'h04;
            saved_fifo_conf <= 8'h01;
            poll_count <= 0;
            play_elapsed <= 0;
            irq_sync <= 2'b11;
            done <= 0;
            error <= 0;
        end else begin
            irq_sync <= {irq_sync[0], irq_n};
            done <= 0;
            error <= 0;
            if (delay_left != 0) delay_left <= delay_left - 1'b1;

            case (state)
                S_IDLE: if (start) begin
                    selected_clip <= clip_id;
                    position <= 0;
                    chunk_data <= 0;
                    chunk_index <= 0;
                    initial_load <= 1;
                    play_elapsed <= 0;
                    poll_count <= 0;
                    start_seq_id(Q_INIT);
                end
                S_ROM_ADDR: state <= S_ROM_CAP;
                S_ROM_CAP: begin
                    // 固定 4 字节移位打包：1/2/3/4 字节分别落在低 1/2/3/4 个字节，
                    // 与 ld3320_spi 的 stream_data 低字节先发顺序一致。
                    // 避免用 chunk_length 做变量 part-select，综合时不再生成大 mux。
                    chunk_data <= {chunk_data[23:0], rom_data};
                    if (chunk_index + 1 == chunk_length) begin
                        stream_waiting <= 0;
                        state <= S_STREAM;
                    end else begin
                        chunk_index <= chunk_index + 1'b1;
                        state <= S_ROM_ADDR;
                    end
                end
                S_STREAM: begin
                    if (stream_valid && stream_ready) stream_waiting <= 1;
                    if (stream_waiting && stream_done) begin
                        stream_waiting <= 0;
                        position <= position + chunk_length;
                        waiting <= 0;
                        state <= S_FIFO_CHECK;
                    end
                end
                S_WAIT_IRQ: begin
                    if (tick_ms) begin
                        if (play_elapsed >= PLAY_TIMEOUT_MS-1) fail_playback();
                        else play_elapsed <= play_elapsed + 1'b1;
                    end
                    if (USE_IRQ && !irq_sync[1]) begin
                        waiting <= 0;
                        state <= S_IRQ_FLAG;
                    end else if (!USE_IRQ) begin
                        if (poll_count >= POLL_CYCLES-1) begin
                            poll_count <= 0;
                            waiting <= 0;
                            state <= S_IRQ_FLAG;
                        end else poll_count <= poll_count + 1'b1;
                    end
                end
                S_DONE: begin done <= 1; state <= S_IDLE; end
                S_ERROR: begin error <= 1; state <= S_IDLE; end
                default: ;
            endcase

            // 普通寄存器事务的完成处理。
            if (((state == S_REG) || (state == S_FIFO_CHECK) ||
                 (state == S_IRQ_FLAG) || (state == S_IRQ_INT_CONF) ||
                 (state == S_IRQ_FIFO_CONF) || (state == S_IRQ_AUX)) && !rst) begin
                if (req_valid && req_ready) waiting <= 1;
                else if (waiting && req_done) begin
                    waiting <= 0;
                    delay_left <= seq_id_delay_ms * MS_CYCLES;
                    case (state)
                        S_REG: case (seq_id)
                            Q_INIT: if (step == 33) start_seq_id(Q_VOLUME); else step <= step + 1'b1;
                            Q_VOLUME: if (step == 1) start_seq_id(Q_CLEAR); else step <= step + 1'b1;
                            Q_CLEAR: if (step == 1) begin waiting <= 0; state <= S_FIFO_CHECK; end else step <= step + 1'b1;
                            Q_START: if (step == 5) begin
                                initial_load <= 0;
                                poll_count <= 0;
                                state <= S_WAIT_IRQ;
                            end else step <= step + 1'b1;
                            Q_DISABLE_IRQ: if (step == 1) begin waiting <= 0; state <= S_IRQ_AUX; end else step <= step + 1'b1;
                            Q_RESTORE_IRQ: if (step == 1) begin poll_count <= 0; state <= S_WAIT_IRQ; end else step <= step + 1'b1;
                            Q_END_NOTIFY: if (step == 1) begin poll_count <= 0; state <= S_WAIT_IRQ; end else step <= step + 1'b1;
                            Q_CLEANUP: if (step == 5) state <= S_DONE; else step <= step + 1'b1;
                            Q_ERROR_CLEANUP: if (step == 3) state <= S_ERROR; else step <= step + 1'b1;
                            default: fail_playback();
                        endcase
                        S_FIFO_CHECK: begin
                            if (req_rdata[3] || position >= rom_length) begin
                                if (initial_load) start_seq_id(Q_START);
                                else start_seq_id(Q_RESTORE_IRQ);
                            end else begin
                                chunk_length <= (rom_length - position >= 4) ? 16'd4 : rom_length - position;
                                chunk_index <= 0;
                                chunk_data <= 32'd0;
                                state <= S_ROM_ADDR;
                            end
                        end
                        S_IRQ_FLAG: begin
                            if (req_rdata[3]) fail_playback();
                            else if (req_rdata[2] || req_rdata[4]) begin waiting <= 0; state <= S_IRQ_INT_CONF; end
                            else state <= S_WAIT_IRQ;
                        end
                        S_IRQ_INT_CONF: begin saved_int_conf <= req_rdata; waiting <= 0; state <= S_IRQ_FIFO_CONF; end
                        S_IRQ_FIFO_CONF: begin saved_fifo_conf <= req_rdata; start_seq_id(Q_DISABLE_IRQ); end
                        S_IRQ_AUX: begin
                            if (req_rdata[5]) start_seq_id(Q_CLEANUP);
                            else if (position >= rom_length) start_seq_id(Q_END_NOTIFY);
                            else begin waiting <= 0; state <= S_FIFO_CHECK; end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    // 防止综合工具把仿真接口误判为未使用；seq_id_read 与 req_read 的真值表一致。
    wire unused_seq_id_read = seq_id_read;
endmodule
