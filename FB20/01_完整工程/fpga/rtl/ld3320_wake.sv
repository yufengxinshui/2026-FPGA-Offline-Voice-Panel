// ============================================================================
// 唤醒与命令窗口控制：位于 voice_guard 之后、panel_core 之前。
// 唤醒词只控制状态，不进入设备命令核心；普通命令仅在唤醒窗口内转发。
// 播放期间窗口计时冻结；命令播放完成后继续原窗口，键盘仲裁不受此模块影响。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"

module ld3320_wake #(
    parameter integer WAKE_WINDOW_MS = 10000,
    parameter integer PROMPT_TIMEOUT_MS = 5_000,
    parameter bit ENABLE_PROMPTS = 0
) (
    input  wire       clk, rst, tick_ms,
    input  wire       wake_required,
    input  wire       event_valid,
    input  wire [6:0] event_code,
    output reg        core_voice_valid,
    output reg  [6:0] core_voice_code,
    output reg        prompt_start,
    output reg  [1:0] prompt_clip,
    input  wire       prompt_busy, prompt_done, prompt_error,
    output reg        awake,
    output wire       awake_led,
    output wire       voice_idle
);
    localparam [2:0] SLEEP=0, PLAY_WAKE=1, AWAKE=2, PLAY_COMMAND=3;
    localparam integer WINDOW_W = $clog2(WAKE_WINDOW_MS + 1);
    localparam integer TIMEOUT_W = $clog2(PROMPT_TIMEOUT_MS + 1);
    reg [2:0] state;
    reg prompts_disabled;
    wire prompts_enabled = ENABLE_PROMPTS && !prompts_disabled;
    reg [WINDOW_W-1:0] window_ms;
    reg [TIMEOUT_W-1:0] prompt_ms;
    // 常驻模式（wake_required=0）下不经过 SLEEP/AWAKE 窗口，唤醒词被吞掉，普通命令直通。
    wire always_on = !wake_required;
    reg always_on_d;
    wire event_in = event_valid && wake_required;

    assign awake_led = awake;
    assign voice_idle = (state == SLEEP || state == AWAKE) && !prompt_busy;

    always @(posedge clk) begin
        if (rst) begin
            prompts_disabled <= 0;
            state <= SLEEP;
            awake <= 0;
            window_ms <= 0;
            prompt_ms <= 0;
            core_voice_valid <= 0;
            core_voice_code <= 0;
            prompt_start <= 0;
            prompt_clip <= 0;
            always_on_d <= 0;
        end else begin
            always_on_d <= always_on;
            // Audio errors latch a circuit breaker until the system is reset.
            if (prompt_error || ((state == PLAY_WAKE || state == PLAY_COMMAND) &&
                !prompt_done && prompt_ms >= PROMPT_TIMEOUT_MS)) prompts_disabled <= 1;
            core_voice_valid <= 0;
            prompt_start <= 0;

            // Idle time advances independently of invalid/fault events. A valid
            // command below has priority over expiry on the same clock edge.
            if (state == AWAKE && tick_ms) begin
                if (window_ms >= WAKE_WINDOW_MS-1) begin
                    awake <= 0;
                    window_ms <= 0;
                    state <= SLEEP;
                end else window_ms <= window_ms + 1'b1;
            end

            // 通信故障不属于普通设备命令，保留原故障显示和芯片恢复路径。
            if (event_in && event_code == `CMD_VOICE_FAULT) begin
                core_voice_valid <= 1;
                core_voice_code <= event_code;
            end else begin
                case (state)
                    SLEEP: begin
                        awake <= 0;
                        window_ms <= 0;
                        if (event_in && event_code == `CMD_WAKE) begin
                            window_ms <= 0;
                            if (prompts_enabled) begin
                                prompt_start <= 1;
                                prompt_clip <= 0;
                                prompt_ms <= 0;
                                state <= PLAY_WAKE;
                            end else begin
                                // 无扬声器模式：识别成功立即开窗，不经过 MP3 状态。
                                awake <= 1;
                                state <= AWAKE;
                            end
                        end
                    end
                    PLAY_WAKE: begin
                        if (tick_ms && prompt_ms < PROMPT_TIMEOUT_MS) prompt_ms <= prompt_ms + 1'b1;
                        // 提示音只是反馈，不得成为唤醒成功的必要条件。
                        // 实板 MP3 中断或音频路径异常时也打开命令窗口，避免语音被永久锁死。
                        if (prompt_done || prompt_error || prompt_ms >= PROMPT_TIMEOUT_MS) begin
                            awake <= 1;
                            window_ms <= 0;
                            state <= AWAKE;
                        end
                    end
                    AWAKE: begin
                        if (event_in) begin
                            if (event_code == `CMD_WAKE) begin
                                awake <= 1;
                                state <= AWAKE;
                                window_ms <= 0;
                                if (prompts_enabled) begin
                                    prompt_start <= 1;
                                    prompt_clip <= 3;
                                    prompt_ms <= 0;
                                    state <= PLAY_WAKE;
                                end
                            end else begin
                                core_voice_valid <= 1;
                                core_voice_code <= event_code;
                                if (`VALID_VOICE_CODE(event_code) && event_code != `CMD_UNSUPPORTED) begin
                                    window_ms <= 0;
                                    awake <= 1;
                                    state <= AWAKE;
                                end
                                if (prompts_enabled && (`VALID_VOICE_CODE(event_code) ||
                                    !tick_ms || window_ms < WAKE_WINDOW_MS-1)) begin
                                    prompt_start <= 1;
                                    prompt_clip <= (event_code == `CMD_UNRECOGNIZED) ? 2 : 1;
                                    prompt_ms <= 0;
                                    state <= PLAY_COMMAND;
                                end
                            end
                        end
                    end
                    PLAY_COMMAND: begin
                        if (tick_ms && prompt_ms < PROMPT_TIMEOUT_MS) prompt_ms <= prompt_ms + 1'b1;
                        if (prompt_done || prompt_error || prompt_ms >= PROMPT_TIMEOUT_MS) begin
                            awake <= 1;
                            state <= AWAKE;
                        end
                    end
                    default: begin state <= SLEEP; awake <= 0; end
                endcase
            end
            // 常驻模式：保持“已就绪”供适配器常载完整词表，命令不再等唤醒窗口。
            // 唤醒词本身仍被吞掉，避免把“小智”当成设备命令或刷新提示文字。
            if (always_on) begin
                state <= SLEEP;
                awake <= 1'b1;
                window_ms <= 0;
                prompt_start <= 0;
                prompt_clip <= 0;
                core_voice_valid <= event_valid && event_code != `CMD_WAKE;
                core_voice_code <= event_code;
            end else if (always_on_d) begin
                // 切回“需要唤醒”：立即关窗，必须重新说唤醒词。
                awake <= 1'b0;
                state <= SLEEP;
                window_ms <= 0;
            end
        end
    end
endmodule
