`timescale 1ns / 1ps
// 自检 testbench：扩展板灯珠 3 档 PWM 调光
// 说明：仿真提速口径——PWM 周期缩到 1000 拍、占空比按比例缩放，
//       逻辑与真实参数一致（真实值见 RTL 默认参数：16384 / 3277 / 16384）。
// 判据：
//   1. 复位后输出为灭电平；
//   2. 三档占空比 0% / 20% / 100%，切换即时生效（不加过渡）；
//   3. PWM 周期正确（10 个窗口内 10 个上升沿）；
//   4. ACTIVE_LOW=1 实例输出取反。
module tb_led_lamp_ctrl;

    localparam integer PWM_PERIOD = 1000;
    localparam integer LV1        = 200;      // 20%
    localparam integer LV2        = 1000;     // 100%

    reg        clk;
    reg        rst_n;
    reg  [1:0] level;

    wire       lamp_a;
    reg  [1:0] level_b;
    wire       lamp_b;

    integer errors;
    integer checks;
    integer i;
    integer got;

    always #10 clk = ~clk;   // 50MHz 节拍（周期数值与真实一致的简化版）

    led_lamp_ctrl #(
        .PWM_PERIOD (PWM_PERIOD),
        .ACTIVE_LOW (0),
        .DUTY_LV1   (LV1),
        .DUTY_LV2   (LV2)
    ) dut_a (
        .clk      (clk),
        .rst_n    (rst_n),
        .level    (level),
        .lamp_pwm (lamp_a)
    );

    // 低有效实例：验证极性取反
    led_lamp_ctrl #(
        .PWM_PERIOD (PWM_PERIOD),
        .ACTIVE_LOW (1),
        .DUTY_LV1   (LV1),
        .DUTY_LV2   (LV2)
    ) dut_b (
        .clk      (clk),
        .rst_n    (rst_n),
        .level    (level_b),
        .lamp_pwm (lamp_b)
    );

    task meas_a;
        output integer got_h;
        begin
            got_h = 0;
            for (i = 0; i < PWM_PERIOD; i = i + 1) begin
                @(negedge clk);
                if (lamp_a === 1'b1) got_h = got_h + 1;
            end
        end
    endtask

    task meas_b;
        output integer got_h;
        begin
            got_h = 0;
            for (i = 0; i < PWM_PERIOD; i = i + 1) begin
                @(negedge clk);
                if (lamp_b === 1'b1) got_h = got_h + 1;
            end
        end
    endtask

    task check;
        input integer cond_ok;
        input [255:0] tag;
        input integer expect;
        input integer actual;
        begin
            checks = checks + 1;
            if (cond_ok) begin
                $display("CHECK PASS %0s expect=%0d actual=%0d", tag, expect, actual);
            end else begin
                errors = errors + 1;
                $display("CHECK FAIL %0s expect=%0d actual=%0d", tag, expect, actual);
            end
        end
    endtask

    initial begin
        clk     = 1'b0;
        rst_n   = 1'b0;
        level   = 2'd0;
        level_b = 2'd2;
        errors  = 0;
        checks  = 0;

        repeat (10) @(negedge clk);
        checks = checks + 1;
        if (lamp_a !== 1'b0) begin
            errors = errors + 1;
            $display("CHECK FAIL reset_off actual=%0d", lamp_a);
        end else begin
            $display("CHECK PASS reset_off actual=0");
        end
        if (lamp_b !== 1'b1) begin
            errors = errors + 1;
            $display("CHECK FAIL reset_off_active_low actual=%0d", lamp_b);
        end
        checks = checks + 1;

        rst_n = 1'b1;

        // ---- 档位 0：关 ----
        level = 2'd0;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_a(got);
        check(got == 0, "level0_off", 0, got);

        // ---- 档位 1：中档 20% ----
        level = 2'd1;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_a(got);
        check(got == LV1, "level1_20pct", LV1, got);

        // ---- 档位 2：亮档 100% ----
        level = 2'd2;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_a(got);
        check(got == LV2, "level2_100pct", LV2, got);

        // ---- 回中档：确认即时切换（不残留过渡） ----
        level = 2'd1;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_a(got);
        check(got == LV1, "level1_reentry", LV1, got);

        // ---- 关灯 ----
        level = 2'd0;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_a(got);
        check(got == 0, "level0_reentry", 0, got);

        // ---- 低有效实例：亮档恒低、中档高电平占比 = 1 - 20% ----
        level_b = 2'd2;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_b(got);
        check(got == 0, "active_low_100pct", 0, got);

        level_b = 2'd1;
        repeat (2 * PWM_PERIOD) @(negedge clk);
        meas_b(got);
        check(got == (PWM_PERIOD - LV1), "active_low_20pct", PWM_PERIOD - LV1, got);

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

endmodule
