`timescale 1ns / 1ps
// 3 档 LED PWM 发生器（DEV-01：关 0% / 中 50% / 亮 100%）
// 默认：PWM 周期 50000 个 50MHz 时钟 = 1kHz（赛题未规定灯 PWM 频率）
// 说明：周期与三档占空比全部参数化，便于 M2 按实际灯具调整
module led_pwm #(
    parameter integer PWM_PERIOD = 50000,
    parameter integer DUTY_0     = 0,
    parameter integer DUTY_1     = 25000,
    parameter integer DUTY_2     = 50000
)(
    input  wire       sys_clk,
    input  wire       sys_rst_n,
    input  wire [1:0] level,
    output reg        pwm_out
);

    reg [15:0] pwm_cnt;
    reg [15:0] duty_sel;

    // 档位到比较值的组合选择：0=关，1=中，2=亮；越界按最亮处理
    always @(*) begin
        case (level)
            2'd0:    duty_sel = DUTY_0;
            2'd1:    duty_sel = DUTY_1;
            default: duty_sel = DUTY_2;
        endcase
    end

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            pwm_cnt <= 16'd0;
            pwm_out <= 1'b0;
        end else begin
            if (pwm_cnt >= (PWM_PERIOD - 1)) begin
                pwm_cnt <= 16'd0;
            end else begin
                pwm_cnt <= pwm_cnt + 16'd1;
            end
            pwm_out <= (pwm_cnt < duty_sel);
        end
    end

endmodule
