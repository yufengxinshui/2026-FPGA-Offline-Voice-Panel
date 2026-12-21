`timescale 1ns / 1ps
// 风扇 PWM + TB6612 方向控制
// 指标：PWM 25kHz（50MHz / 2000，≥20kHz 留听觉余量），2 档 25%/45%（低速 25% 测试起转稳定性，高速 45% 降机械噪声），100ms 软启动（每 1ms 增加 1%）
// 安全态：level=0 时 PWM=0、AIN1=AIN2=0；TB6612 STBY 由扩展板固定接 3.3V
module fan_ctrl #(
    parameter integer CLK_HZ        = 50_000_000,
    parameter integer PWM_HZ        = 25_000,
    parameter integer SOFT_START_MS = 100
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire [1:0]  level,       // 0 停 / 1 低速 / 2 高速

    output reg         fan_pwm,
    output reg         fan_in1,
    output reg         fan_in2,
    output reg         active
);

    localparam integer PERIOD = CLK_HZ / PWM_HZ;          // 2000
    localparam integer DUTY_1 = PERIOD * 25 / 100;        // 500（25%，低速起转稳定性测试）
    localparam integer DUTY_2 = PERIOD * 45 / 100;        // 900（45%，降机械噪声）
    localparam integer STEP   = (PERIOD + SOFT_START_MS - 1) / SOFT_START_MS; // 20

    wire tick_1ms;

    reg [11:0] pwm_cnt;
    reg [12:0] duty_cur;
    reg [12:0] target_duty;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    always @(*) begin
        case (level)
            2'd1:    target_duty = DUTY_1;
            2'd2:    target_duty = DUTY_2;
            default: target_duty = 13'd0;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pwm_cnt  <= 12'd0;
            duty_cur <= 13'd0;
            fan_pwm  <= 1'b0;
            fan_in1  <= 1'b0;
            fan_in2  <= 1'b0;
            active   <= 1'b0;
        end else begin
            // PWM 周期计数
            if (pwm_cnt >= (PERIOD - 1)) begin
                pwm_cnt <= 12'd0;
            end else begin
                pwm_cnt <= pwm_cnt + 12'd1;
            end

            // 100ms 软启动；降档/停止立即生效
            if (tick_1ms) begin
                if (level == 2'd0) begin
                    duty_cur <= 13'd0;
                end else if (duty_cur < target_duty) begin
                    if ((duty_cur + STEP) >= target_duty) begin
                        duty_cur <= target_duty;
                    end else begin
                        duty_cur <= duty_cur + STEP;
                    end
                end else if (duty_cur > target_duty) begin
                    duty_cur <= target_duty;
                end
            end

            fan_pwm <= (pwm_cnt < duty_cur);
            fan_in1 <= (level != 2'd0) && (duty_cur != 13'd0);
            fan_in2 <= 1'b0;
            active  <= (level != 2'd0);
        end
    end

endmodule
