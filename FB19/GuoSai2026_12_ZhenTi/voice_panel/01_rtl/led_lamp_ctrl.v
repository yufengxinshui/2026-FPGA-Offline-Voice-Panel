`timescale 1ns / 1ps
// 扩展板灯珠 3 档 PWM 调光（单路 PWM，接核心板 L16）
//
// 口径：
//   1. 档位：0=关、1=中(20% 占空比)、2=亮(100%)。中档刻意压低：亮档受
//      100Ω 与 IO 内阻限制已到物理上限，只有压低中档才能拉开肉眼可辨的差距
//      （2026-12-05 灯珠实测后由用户定为 100% / 20%）；
//   2. 分辨率 14bit（50MHz 下 PWM 3.05kHz），档位切换即时生效，不加任何过渡；
//   3. ACTIVE_LOW 适配共阳/反相驱动；复位后输出恒为"灭"电平；
//   4. 只做调光，不产生事件闪动、呼吸或上电自检等附加效果。
module led_lamp_ctrl #(
    parameter integer PWM_PERIOD = 16384,          // 14bit，3.05kHz @50MHz
    parameter         ACTIVE_LOW = 0,              // 1=低有效（共阳/反相驱动）
    parameter integer DUTY_LV1   = 3277,           // 中档 20%（16384 x 0.2）
    parameter integer DUTY_LV2   = PWM_PERIOD      // 亮档 100%
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire [1:0] level,          // 档位：0 关 / 1 中 / 2 亮
    output reg        lamp_pwm        // 灯珠 PWM 输出
);

    localparam integer PWM_MAX = PWM_PERIOD - 1;
    localparam [15:0]  LV1     = DUTY_LV1;
    localparam [15:0]  LV2     = DUTY_LV2;
    localparam         OFF_LVL = (ACTIVE_LOW != 0) ? 1'b1 : 1'b0;

    // 档位到占空比（0/3 一律按关灯处理）
    wire [15:0] duty = (level == 2'd1) ? LV1 :
                       (level == 2'd2) ? LV2 : 16'd0;

    // PWM 计数器
    reg [15:0] pwm_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pwm_cnt <= 16'd0;
        end else if (pwm_cnt >= PWM_MAX) begin
            pwm_cnt <= 16'd0;
        end else begin
            pwm_cnt <= pwm_cnt + 16'd1;
        end
    end

    // 输出寄存器（复位为灭电平）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lamp_pwm <= OFF_LVL;
        end else begin
            lamp_pwm <= ((pwm_cnt < duty) ? 1'b1 : 1'b0) ^ OFF_LVL;
        end
    end

endmodule
