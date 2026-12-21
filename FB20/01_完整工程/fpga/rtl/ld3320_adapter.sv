// ============================================================================
// LD3320 事务适配器：ASR 与 MP3 共用唯一 ld3320_spi。
// voice_guard 完成双读并释放结果后进入 REARM 短等待；唤醒控制器可选择播放提示音。
// MP3 状态期间 ASR 序列完全暂停，播放结束/失败后重新执行完整 ASR 初始化和词条装载。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"
`include "panel_config.svh"

module ld3320_adapter #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer SPI_HALF_CYCLES = CLK_HZ / (2 * `PANEL_LD_SPI_HZ),
    parameter integer PROFILE_MHZ = `PANEL_LD_PROFILE_MHZ,
    parameter bit USE_RUNTIME_TUNING = 0,
    parameter bit USE_IRQ = `PANEL_LD_USE_IRQ,
    parameter integer POLL_MS = `PANEL_LD_POLL_MS,
    parameter integer AUDIO_TIMEOUT_MS = 5000,
    parameter bit ENABLE_MP3 = 0,
    parameter bit DYNAMIC_WAKE_VOCAB = 0
) (
    input  wire        clk, chip_reset, tick_ms,
    input  wire [7:0]  gain, sensitivity,
    input  wire        voice_awake,
    input  wire        req_valid,
    output wire        req_ready,
    input  wire [1:0]  req_op,
    output reg         rsp_valid, rsp_ok,
    output reg  [15:0] rsp_result,
    output reg  [5:0]  rsp_cmd,
    output wire        result_pending,
    output wire [63:0] voice_diag,
    input  wire        mp3_start,
    input  wire [1:0]  mp3_clip,
    output wire        mp3_busy, mp3_done, mp3_error,
    output wire [1:0]  mp3_active_clip,
    input  wire        irq_n, sdo,
    output wire        rst_n, cs_n, sck, sdi
);
    localparam integer MS_CYCLES = CLK_HZ / 1000;
    localparam integer WAIT_WIDTH = $clog2(20 * MS_CYCLES + 1);
    localparam [4:0] INIT_LAST = 5'd25, START_LAST = 5'd12, BUSY_POLL = 5'd6;
    localparam [4:0] READ_LAST = 5'd4, CLEAR_LAST = 5'd5;
    typedef enum logic [3:0] {
        IDLE, INIT_ASR, WORD_START, WORD_LOAD, START_ASR,
        LISTEN, READ_RESULT, CLEAR_RESULT, POLL_IRQ, FAULT, REARM, MP3, AUDIO_RESET
    } state_t;
    state_t state;
    reg [4:0] step;
    reg audio_session, audio_failed, audio_disabled;
    reg audio_done_pulse, audio_error_pulse;
    reg [$clog2(AUDIO_TIMEOUT_MS+1)-1:0] audio_elapsed;
    wire audio_reset = state == AUDIO_RESET;
    wire raw_mp3_busy, raw_mp3_done, raw_mp3_error;
    assign mp3_busy = ENABLE_MP3 && audio_session;
    assign mp3_done = audio_done_pulse;
    assign mp3_error = audio_error_pulse;
    reg [WAIT_WIDTH-1:0] delay_left;
    reg waiting, init_requested, irq_pending;
    reg release_requested; // No-prompt release completes only after ASR is listening.
    reg load_mode, loaded_mode; // 0=wake only, 1=all command entries.
    reg mode_reply_pending; // Hold full vocabulary until wake/prompt state observes the response.
    (* ASYNC_REG = "TRUE" *) reg [1:0] irq_sync;
    reg [2:0] polls;
    reg [1:0] rearm_wait;
    localparam integer POLL_CYCLES = POLL_MS * MS_CYCLES;
    reg [$clog2(POLL_CYCLES + 1)-1:0] poll_count;
    `include "profile_ld3320_24m.svh"
    `include "profile_ld3320_22m.svh"
    wire [31:0] pll = PROFILE_MHZ == 22 ? LD_PLL_22 : LD_PLL_24;
    reg asr_done, asr_ready, asr_result;
    reg [7:0] candidates;
    reg sequence_read;
    reg [7:0] sequence_addr, sequence_data;
    reg [3:0] delay_ms;

    wire words_valid, words_read, words_done, words_ok;
    wire [7:0] words_addr, words_data;
    wire spi_ready, spi_rsp;
    wire [7:0] spi_data;
    wire word_bus = state == WORD_LOAD;
    wire mp3_bus = state == MP3;
    wire sequence_active = state == INIT_ASR || state == START_ASR ||
                           state == READ_RESULT || state == CLEAR_RESULT || state == POLL_IRQ;
    wire sequence_valid = sequence_active && delay_left == 0 && !waiting;
    wire recognized = asr_done && asr_ready && asr_result &&
                      candidates >= 8'd1 && candidates <= 8'd4;
    wire result_command_mode = !DYNAMIC_WAKE_VOCAB || voice_awake || rsp_cmd == `CMD_WAKE;

    // Passive diagnostic bus; no control feedback. Raw C5 remains in rsp_result[7:0].
    assign voice_diag = {8'd1, state, step, waiting, init_requested,
                         irq_pending, rsp_valid, rsp_ok, req_valid, req_ready,
                         (USE_RUNTIME_TUNING ? gain : `PANEL_LD_GAIN),
                         (USE_RUNTIME_TUNING ? sensitivity : `PANEL_LD_SENSITIVITY),
                         candidates, rsp_result};
    assign rst_n = !(chip_reset || audio_reset);
    assign result_pending = irq_pending || state == FAULT;
    assign req_ready = !chip_reset && !mp3_busy &&
                       ((state == IDLE && req_op == 0) ||
                        (state == LISTEN && irq_pending && (req_op == 1 || req_op == 2)) ||
                        (state == FAULT && req_op == 1));

    wire mp3_req_valid, mp3_req_read;
    wire [7:0] mp3_req_addr, mp3_req_data;
    wire mp3_stream_valid, mp3_stream_ready, mp3_stream_done;
    wire [7:0] mp3_stream_addr;
    wire [31:0] mp3_stream_data;
    wire [2:0] mp3_stream_len;

    ld3320_words #(.CLK_HZ(CLK_HZ)) vocabulary (
        .clk(clk), .rst(chip_reset), .start(state == WORD_START && delay_left == 0),
        .command_mode(DYNAMIC_WAKE_VOCAB ? load_mode : 1'b1), .busy(),
        .done(words_done), .ok(words_ok), .reg_valid(words_valid),
        .reg_ready(word_bus && spi_ready), .reg_read(words_read),
        .reg_addr(words_addr), .reg_data(words_data),
        .reg_rsp(word_bus && spi_rsp), .reg_result(spi_data)
    );

    generate if (ENABLE_MP3) begin : optional_prompt_playback
        ld3320_mp3_play #(.CLK_HZ(CLK_HZ), .PROFILE_MHZ(PROFILE_MHZ),
                          .USE_IRQ(USE_IRQ), .POLL_MS(POLL_MS)) mp3 (
            .clk(clk), .rst(chip_reset || audio_reset), .tick_ms(tick_ms),
            .start(state == REARM && mp3_start), .clip_id(mp3_clip),
            .busy(raw_mp3_busy), .done(raw_mp3_done), .error(raw_mp3_error), .active_clip(mp3_active_clip),
            .irq_n(irq_n), .req_valid(mp3_req_valid), .req_ready(mp3_bus && spi_ready),
            .req_read(mp3_req_read), .req_addr(mp3_req_addr), .req_data(mp3_req_data),
            .req_done(mp3_bus && spi_rsp), .req_rdata(spi_data),
            .stream_valid(mp3_stream_valid), .stream_ready(mp3_stream_ready),
            .stream_addr(mp3_stream_addr), .stream_data(mp3_stream_data),
            .stream_len(mp3_stream_len), .stream_done(mp3_stream_done)
        );
    end else begin : no_prompt_playback
        // 默认不接扬声器：综合时彻底排除 MP3 状态机和提示音 ROM。
        assign raw_mp3_busy = 1'b0;
        assign raw_mp3_done = 1'b0;
        assign raw_mp3_error = 1'b0;
        assign mp3_active_clip = 2'd0;
        assign mp3_req_valid = 1'b0;
        assign mp3_req_read = 1'b0;
        assign mp3_req_addr = 8'd0;
        assign mp3_req_data = 8'd0;
        assign mp3_stream_valid = 1'b0;
        assign mp3_stream_addr = 8'd0;
        assign mp3_stream_data = 32'd0;
        assign mp3_stream_len = 3'd0;
    end endgenerate

    ld3320_spi #(.HALF_CYCLES(SPI_HALF_CYCLES)) spi (
        .clk(clk), .rst(chip_reset || audio_reset),
        .req_valid(mp3_bus ? mp3_req_valid : (word_bus ? words_valid : sequence_valid)),
        .req_ready(spi_ready),
        .req_read(mp3_bus ? mp3_req_read : (word_bus ? words_read : sequence_read)),
        .req_addr(mp3_bus ? mp3_req_addr : (word_bus ? words_addr : sequence_addr)),
        .req_data(mp3_bus ? mp3_req_data : (word_bus ? words_data : sequence_data)),
        .rsp_valid(spi_rsp), .rsp_data(spi_data),
        .stream_valid(mp3_bus && mp3_stream_valid), .stream_ready(mp3_stream_ready),
        .stream_addr(mp3_stream_addr), .stream_data(mp3_stream_data),
        .stream_len(mp3_stream_len), .stream_done(mp3_stream_done),
        .cs_n(cs_n), .sck(sck), .sdi(sdi), .sdo(sdo)
    );

    `include "profile_ld3320_common.svh"

    task automatic reply(input success);
        rsp_valid <= 1;
        rsp_ok <= success;
    endtask

    task automatic fail_startup;
        state <= FAULT;
        mode_reply_pending <= 0;
        if (init_requested || release_requested) reply(1'b0);
        release_requested <= 0;
    endtask

    always @(posedge clk) begin
        if (chip_reset) begin
            state <= IDLE;
            audio_session <= 0;
            audio_failed <= 0;
            audio_disabled <= 0;
            audio_done_pulse <= 0;
            audio_error_pulse <= 0;
            audio_elapsed <= 0;
            step <= 0;
            delay_left <= 0;
            waiting <= 0;
            init_requested <= 0;
            release_requested <= 0;
            load_mode <= 0;
            loaded_mode <= 0;
            mode_reply_pending <= 0;
            irq_pending <= 0;
            irq_sync <= 2'b11;
            polls <= 0;
            rearm_wait <= 0;
            poll_count <= 0;
            asr_done <= 0;
            asr_ready <= 0;
            asr_result <= 0;
            candidates <= 0;
            rsp_valid <= 0;
            rsp_ok <= 0;
            rsp_result <= 0;
            rsp_cmd <= 0;
        end else begin
            irq_sync <= {irq_sync[0], irq_n};
            rsp_valid <= 0;
            audio_done_pulse <= 0;
            audio_error_pulse <= 0;
            // Completion means ASR is listening again, not merely MP3 has ended.
            if (audio_session && (state == LISTEN || state == FAULT)) begin
                audio_session <= 0;
                audio_error_pulse <= audio_failed || state == FAULT;
                audio_done_pulse <= !audio_failed && state != FAULT;
            end
            if (voice_awake && loaded_mode) mode_reply_pending <= 0;
            case (state)
                IDLE: if (req_valid && req_ready) begin
                    init_requested <= 1;
                    load_mode <= DYNAMIC_WAKE_VOCAB ? voice_awake : 1'b1;
                    delay_left <= WAIT_WIDTH'(5 * MS_CYCLES);
                    state <= INIT_ASR;
                end
                WORD_START: if (delay_left == 0) state <= WORD_LOAD;
                            else delay_left <= delay_left - 1'b1;
                WORD_LOAD: if (words_done) begin
                    if (words_ok) begin
                        loaded_mode <= DYNAMIC_WAKE_VOCAB ? load_mode : 1'b1;
                        state <= START_ASR;
                    end else fail_startup();
                end
                LISTEN: begin
                    if (DYNAMIC_WAKE_VOCAB && voice_awake != loaded_mode &&
                        !rsp_valid && !mode_reply_pending && !req_valid && !irq_pending &&
                        (!USE_IRQ || irq_sync[1])) begin
                        // Window expiry returns the chip to a one-entry wake vocabulary.
                        load_mode <= voice_awake;
                        mode_reply_pending <= 0;
                        irq_pending <= 0;
                        waiting <= 0;
                        step <= 0;
                        delay_left <= WAIT_WIDTH'(5 * MS_CYCLES);
                        state <= INIT_ASR;
                    end else begin
                        if (USE_IRQ && !irq_sync[1]) irq_pending <= 1;
                        if (req_valid && req_ready) begin
                            if (req_op == 1) state <= READ_RESULT;
                            else begin
                                irq_pending <= 0;
                                state <= CLEAR_RESULT;
                            end
                        end else if (!USE_IRQ && !irq_pending) begin
                            if (poll_count == POLL_CYCLES - 1) begin
                                poll_count <= 0;
                                state <= POLL_IRQ;
                            end else poll_count <= poll_count + 1'b1;
                        end else rsp_valid <= 0;
                    end
                end
                FAULT: if (req_valid && req_ready) reply(1'b0);
                REARM: begin
                    if (mp3_start) begin
                        state <= MP3;
                        audio_session <= 1;
                        audio_failed <= 0;
                        audio_elapsed <= 0;
                    end
                    else if (rearm_wait == 0) state <= INIT_ASR;
                    else rearm_wait <= rearm_wait - 1'b1;
                end
                MP3: begin
                    // Covers initialization, FIFO loading and unacknowledged SPI as well.
                    if (tick_ms && audio_elapsed < AUDIO_TIMEOUT_MS)
                        audio_elapsed <= audio_elapsed + 1'b1;
                    if (raw_mp3_error || audio_elapsed >= AUDIO_TIMEOUT_MS) begin
                        audio_failed <= 1;
                        audio_disabled <= 1;
                        waiting <= 0;
                        step <= 0;
                        delay_left <= WAIT_WIDTH'(5 * MS_CYCLES);
                        state <= AUDIO_RESET;
                    end else if (raw_mp3_done) begin
                        step <= 0;
                        state <= INIT_ASR;
                    end
                end
                AUDIO_RESET: begin
                    if (delay_left != 0) delay_left <= delay_left - 1'b1;
                    else begin
                        delay_left <= WAIT_WIDTH'(5 * MS_CYCLES);
                        state <= INIT_ASR;
                    end
                end
                default: ;
            endcase

            if (sequence_active) begin
                if (delay_left != 0) delay_left <= delay_left - 1'b1;
                else if (sequence_valid && spi_ready) waiting <= 1;
                else if (waiting && spi_rsp) begin
                    waiting <= 0;
                    delay_left <= WAIT_WIDTH'(delay_ms * MS_CYCLES);
                    step <= step + 1'b1;
                    case (state)
                        INIT_ASR: if (step == INIT_LAST) begin
                            state <= WORD_START;
                            step <= 0;
                        end
                        START_ASR: begin
                            if (step == BUSY_POLL && spi_data != 8'h21) begin
                                if (polls == 4) fail_startup();
                                else begin
                                    step <= BUSY_POLL;
                                    polls <= polls + 1'b1;
                                    delay_left <= WAIT_WIDTH'(20 * MS_CYCLES);
                                end
                            end else if (step == START_LAST) begin
                                if (init_requested || release_requested) reply(1'b1);
                                release_requested <= 0;
                                init_requested <= 0;
                                polls <= 0;
                                step <= 0;
                                state <= LISTEN;
                            end
                        end
                        POLL_IRQ: begin
                            irq_pending <= spi_data[4];
                            step <= 0;
                            state <= LISTEN;
                        end
                        READ_RESULT: case (step)
                            5'd0: asr_done <= spi_data[4];
                            5'd1: asr_ready <= spi_data == 8'h21;
                            5'd2: asr_result <= spi_data == 8'h35;
                            5'd3: candidates <= spi_data;
                            READ_LAST: begin
                                rsp_result <= {asr_done, asr_ready, asr_result,
                                               candidates[7:4] != 0, candidates[3:0], spi_data};
                                rsp_cmd <= recognized && spi_data[7:6] == 0 && `VALID_VOICE_CODE(spi_data[5:0]) ?
                                           spi_data[5:0] : 6'd0;
                                reply(1'b1);
                                step <= 0;
                                state <= LISTEN;
                            end
                            default: ;
                        endcase
                        CLEAR_RESULT: if (step == CLEAR_LAST) begin
                            step <= 0;
                            load_mode <= result_command_mode;
                            if (DYNAMIC_WAKE_VOCAB && result_command_mode != loaded_mode)
                                mode_reply_pending <= rsp_cmd == `CMD_WAKE;
                            if (ENABLE_MP3 && !audio_disabled) begin
                                reply(1'b1); // Prompt mode needs the event to select its clip.
                                rearm_wait <= 3;
                                state <= REARM;
                            end else begin
                                // RunASR is required after every result. A wake result additionally
                                // expands the one-entry standby list before advertising wake success.
                                release_requested <= 1;
                                polls <= 0;
                                if (DYNAMIC_WAKE_VOCAB && result_command_mode != loaded_mode) begin
                                    delay_left <= WAIT_WIDTH'(5 * MS_CYCLES);
                                    state <= INIT_ASR;
                                end else state <= START_ASR;
                            end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
