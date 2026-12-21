// ============================================================================
// 答辩导读：板载 KEY0 输入处理器，将异步机械按键变成单周期 pressed 事件。
// 处理链路：pin_level -> 双触发同步 -> 毫秒级稳定计数 -> 去抖状态 -> 按下沿事件。
// 极性配置：ACTIVE_LOW 同时用于同步寄存器复位值和按下判定，兼容不同开发板按键接法。
// 时间基准：age 只在 tick_ms 有效时变化，因此去抖时间由毫秒使能决定，与主时钟计数宽度解耦。
// 事件特性：持续按住不会重复触发 pressed，只有电平变化并再次稳定后才可能产生下一次事件。
// 验证入口：由调参与板级集成测试覆盖短按、抖动和持续按住场景。
// ============================================================================
`timescale 1ns/1ps

// 将异步板载按键同步到主时钟，确认电平持续稳定后，只产生一次按下事件。
module board_button #(
    parameter bit ACTIVE_LOW = 1,
    parameter integer STABLE_MS = 8
) (
    input logic clk, rst, tick_ms, pin_level,
    output logic pressed
);
    (* ASYNC_REG = "TRUE" *) logic [1:0] sync;
    logic debounced;
    logic [$clog2(STABLE_MS + 1)-1:0] age;
    wire down = sync[1] != ACTIVE_LOW;
    always_ff @(posedge clk) begin
        if (rst) begin
            sync <= {2{ACTIVE_LOW}};
            age <= 0;
            debounced <= 0;
            pressed <= 0;
        end else begin
            sync <= {sync[0], pin_level};
            pressed <= 0;
            if (tick_ms) begin
                if (down == debounced) age <= 0;
                else if (age == STABLE_MS - 1) begin
                    debounced <= down;
                    pressed <= down;
                    age <= 0;
                end else age <= age + 1'b1;
            end
        end
    end
endmodule

