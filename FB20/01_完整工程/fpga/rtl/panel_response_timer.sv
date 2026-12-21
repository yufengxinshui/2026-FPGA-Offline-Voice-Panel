// ============================================================================
// 答辩导读：设备响应时间测量器，为答辩提供“识别确认到负载动作”的量化证据。
// 计时起点：voice_guard 两次回读一致并发出 compare_valid 时锁存当前主时钟计数和毫秒计数。
// 捕获条件：目标档位确实发生变化后，才记录对应 PWM/继电器引脚的首次变化，避免把旧波形误算为响应。
// 分组结果：灯、风扇、插座分别保存 25 位周期数和 9 位毫秒数，result_mask 标记哪些设备已捕获。
// 结束条件：全部观察窗口结束、被新识别打断或被外部事件中断时发布 result_valid。
// 设计价值：同时保留周期级原始值和毫秒显示值，既可用于精确分析，也可用于屏幕与串口展示。
// 验证入口：由 panel_review 与整机测试覆盖，串口记录可进一步复核。
// ============================================================================
`timescale 1ns/1ps

// 所有输入边沿均由 sys_clk 采样；只有目标档位改变后才观察 PWM，
// 避免把原本就在运行的 PWM 翻转误记为新命令的响应。
module panel_response_timer #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer WINDOW_CYCLES = CLK_HZ / 2
) (
    input logic clk, rst, tick_ms,
    input logic compare_valid,
    input logic [5:0] compare_code,
    input logic [2:0] voice_apply,
    input logic interrupted,
    input logic [1:0] light_level, fan_level,
    input logic socket_on, light_pwm, fan_pwm, relay_enable,
    output logic result_valid, result_interrupted,
    output logic [5:0] result_code,
    output logic [2:0] result_mask,
    output logic [74:0] result_cycles,
    output logic [26:0] result_ms
);
    logic [31:0] counter, start_cycle;
    logic [8:0] ms_count, start_ms;
    logic active;
    logic [5:0] measured_code;
    logic [2:0] allowed, armed, seen;
    logic [74:0] captured_cycles;
    logic [26:0] captured_ms;
    logic [4:0] previous_levels;
    logic [2:0] previous_pins;
    wire [4:0] levels = {socket_on, fan_level, light_level};
    wire [2:0] pins = {relay_enable, fan_pwm, light_pwm};
    wire [2:0] changed_level = {levels[4] != previous_levels[4],
                                levels[3:2] != previous_levels[3:2],
                                levels[1:0] != previous_levels[1:0]};
    wire [2:0] pending_edges = armed | (changed_level & (allowed | voice_apply));
    // 只记录已允许、目标档位已改变且此前未记录的设备输出边沿。
    wire [2:0] first_edges = pending_edges & (pins ^ previous_pins) & ~seen;
    wire [31:0] elapsed = counter - start_cycle;
    wire [8:0] elapsed_ms = ms_count - start_ms;
    wire end_window = elapsed == WINDOW_CYCLES;

    always_ff @(posedge clk) begin
        if (rst) begin
            counter <= 0;
            ms_count <= 0;
            start_cycle <= 0;
            start_ms <= 0;
            active <= 0;
            measured_code <= 0;
            allowed <= 0;
            armed <= 0;
            seen <= 0;
            captured_cycles <= 0;
            captured_ms <= 0;
            previous_levels <= 0;
            previous_pins <= 0;
            result_valid <= 0;
            result_interrupted <= 0;
            result_code <= 0;
            result_mask <= 0;
            result_cycles <= 0;
            result_ms <= 0;
        end else begin
            counter <= counter + 1'b1;
            if (tick_ms) ms_count <= ms_count + 1'b1;
            previous_levels <= levels;
            previous_pins <= pins;
            result_valid <= 0;
            if (active && (end_window || interrupted || compare_valid)) begin
                result_valid <= 1;
                result_interrupted <= interrupted || compare_valid;
                result_code <= measured_code;
                result_mask <= seen | (end_window && !interrupted && !compare_valid ? first_edges : 3'd0);
                result_cycles <= captured_cycles;
                result_ms <= captured_ms;
                if (end_window && !interrupted && !compare_valid) begin
                    for (integer d = 0; d < 3; d++) if (first_edges[d]) begin
                        result_cycles[25*d +: 25] <= elapsed[24:0];
                        result_ms[9*d +: 9] <= elapsed_ms;
                    end
                end
                active <= 0;
            end else if (active) begin
                allowed <= allowed | voice_apply;
                armed <= pending_edges;
                seen <= seen | first_edges;
                for (integer d = 0; d < 3; d++) if (first_edges[d]) begin
                    captured_cycles[25*d +: 25] <= elapsed[24:0];
                    captured_ms[9*d +: 9] <= elapsed_ms;
                end
            end
            // 以第二次结果回读比对通过为计时起点；遇到新结果时重新开启本次测量。
            if (compare_valid) begin
                start_cycle <= counter;
                start_ms <= ms_count;
                measured_code <= compare_code;
                active <= 1;
                allowed <= 0;
                armed <= 0;
                seen <= 0;
                captured_cycles <= 0;
                captured_ms <= 0;
            end
        end
    end
endmodule
