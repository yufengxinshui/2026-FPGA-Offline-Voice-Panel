// ============================================================================
// 答辩导读：执行器输出级，将逻辑档位转换为灯光/风扇 PWM、继电器电平和蜂鸣提示。
// PWM 原理：自由运行计数器与 duty_ticks 比较，百分比先换算为周期计数，复位期间输出强制关闭。
// 档位来源：固定模式读取参数表，调参模式读取 tune_values；比较值只在 PWM 周期边界更新，避免占空比毛刺。
// 继电器：socket_on 直接映射为使能电平，实际有效高低由板级顶层统一适配。
// 蜂鸣状态机：支持短声、双短声和长声，BEEP/GAP 控制节奏，静音或复位立即终止提示。
// 器件兼容：有源蜂鸣器输出持续使能，无源蜂鸣器再叠加 TONE_HZ 方波。
// 验证入口：tb_panel_outputs 检查档位边界、周期更新、提示音和静音行为。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
module panel_outputs #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer PWM_HZ = `PANEL_PWM_HZ,
    parameter integer LONG_BEEP_MS = `PANEL_BEEP_LONG_MS,
    parameter integer SHORT_BEEP_MS = `PANEL_BEEP_SHORT_MS,
    parameter bit PASSIVE_BUZZER = `PANEL_BUZZER_PASSIVE,
    parameter integer TONE_HZ = `PANEL_TONE_HZ,
    parameter logic [31:0] LIGHT_DUTY = `PANEL_LIGHT_DUTY,
    parameter logic [31:0] FAN2_DUTY = `PANEL_FAN2_DUTY,
    parameter logic [31:0] FAN3_DUTY = `PANEL_FAN3_DUTY,
    parameter bit USE_RUNTIME_TUNING = 0,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS
) (
    input logic clk, rst, tick_ms,
    input logic [1:0] light_level, fan_level,
    input logic socket_on, muted,
    input logic [1:0] beep_request,
    input logic [71:0] tune_values,
    output logic light_pwm, fan_pwm, relay_enable, buzzer_enable
);
    localparam integer PERIOD = CLK_HZ / PWM_HZ;
    localparam integer WIDTH = PERIOD <= 1 ? 1 : $clog2(PERIOD);
    logic [WIDTH-1:0] counter;
    logic [WIDTH:0] light_compare, fan_compare;

    always_ff @(posedge clk) begin
        if (rst || counter == PERIOD - 1) counter <= 0;
        else counter <= counter + 1'b1;
    end

    localparam logic [31:0] FAN_DUTY = FAN_LEVELS == 3 ? FAN3_DUTY : FAN2_DUTY;
    function automatic [WIDTH:0] duty_ticks(input logic [7:0] pct);
        duty_ticks = (PERIOD / 100) * pct + ((PERIOD % 100) * pct) / 100;
    endfunction
    if (USE_RUNTIME_TUNING) begin : live_duty
        logic [7:0] light_percent, fan_percent;
        always_comb begin
            case (light_level)
                1: light_percent = tune_values[7:0];
                2: light_percent = tune_values[15:8];
                3: light_percent = tune_values[23:16];
                default: light_percent = 0;
            endcase
            case (fan_level)
                1: fan_percent = tune_values[31:24];
                2: fan_percent = tune_values[39:32];
                3: fan_percent = FAN_LEVELS == 3 ? tune_values[47:40] : 0;
                default: fan_percent = 0;
            endcase
        end
        always_ff @(posedge clk) begin
            if (rst) begin
                light_compare <= 0;
                fan_compare <= 0;
            end else if (counter == PERIOD - 1) begin
                light_compare <= duty_ticks(light_percent);
                fan_compare <= duty_ticks(fan_percent);
            end
        end
    end else begin : static_duty
        always_comb begin
            case (light_level)
                1: light_compare = duty_ticks(LIGHT_DUTY[15:8]);
                2: light_compare = duty_ticks(LIGHT_DUTY[23:16]);
                3: light_compare = duty_ticks(LIGHT_DUTY[31:24]);
                default: light_compare = 0;
            endcase
            case (fan_level)
                1: fan_compare = duty_ticks(FAN_DUTY[15:8]);
                2: fan_compare = duty_ticks(FAN_DUTY[23:16]);
                3: fan_compare = duty_ticks(FAN_DUTY[31:24]);
                default: fan_compare = 0;
            endcase
        end
    end

    assign light_pwm = !rst && counter < light_compare;
    assign fan_pwm = !rst && counter < fan_compare;
    assign relay_enable = !rst && socket_on;

    // 发一声或两声，每声 80 毫秒，间隔 80 毫秒；新请求从头开始提示。
    typedef enum logic [1:0] {IDLE, BEEP, GAP} beep_state_t;
    beep_state_t state;
    logic [$clog2((LONG_BEEP_MS > SHORT_BEEP_MS ? LONG_BEEP_MS : SHORT_BEEP_MS) + 1)-1:0] remaining_ms;
    logic second_beep;
    always_ff @(posedge clk) begin
        if (rst || muted) begin
            state <= IDLE;
            remaining_ms <= 0;
            second_beep <= 0;
        end else if (beep_request != 0) begin
            state <= BEEP;
            remaining_ms <= beep_request == 3 ? LONG_BEEP_MS : SHORT_BEEP_MS;
            second_beep <= beep_request == 2;
        end else if (tick_ms && state != IDLE) begin
            remaining_ms <= remaining_ms - 1'b1;
            if (remaining_ms == 1) begin
                case (state)
                    BEEP: if (second_beep) begin
                        state <= GAP;
                        remaining_ms <= SHORT_BEEP_MS;
                        second_beep <= 0;
                    end else state <= IDLE;
                    GAP: begin
                        state <= BEEP;
                        remaining_ms <= SHORT_BEEP_MS;
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
    wire beep_on = !rst && !muted && state == BEEP;
    if (PASSIVE_BUZZER) begin : passive_tone
        localparam integer HALF = CLK_HZ / (2 * TONE_HZ) > 0 ? CLK_HZ / (2 * TONE_HZ) : 1;
        logic [$clog2(HALF + 1)-1:0] tone_count;
        logic tone;
        always_ff @(posedge clk) begin
            if (!beep_on) begin
                tone <= 0;
                tone_count <= 0;
            end else if (tone_count == HALF - 1) begin
                tone <= !tone;
                tone_count <= 0;
            end else tone_count <= tone_count + 1'b1;
        end
        assign buzzer_enable = beep_on && tone;
    end else begin : active_buzzer
        assign buzzer_enable = beep_on;
    end
endmodule
