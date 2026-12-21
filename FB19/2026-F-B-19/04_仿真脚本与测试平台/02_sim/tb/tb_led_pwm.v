`timescale 1ns / 1ps
// 自检 testbench：3 档 PWM 占空比（闭/中/亮）、0%/100% 边界、PWM 周期（上升沿计数）
// 判据：每档在完整周期内的高电平采样数等于期望值，且 10 个周期内恰好 10 个上升沿
module tb_led_pwm;

    localparam integer PWM_PERIOD = 50000;

    reg        sys_clk;
    reg        sys_rst_n;
    reg  [1:0] level;
    wire       pwm_out;

    integer errors;
    integer checks;
    integer i;
    integer high_cnt;
    integer rise_cnt;
    reg     pwm_prev;

    always #10 sys_clk = ~sys_clk;   // 50MHz

    led_pwm #(
        .PWM_PERIOD (PWM_PERIOD)
    ) dut (
        .sys_clk   (sys_clk),
        .sys_rst_n (sys_rst_n),
        .level     (level),
        .pwm_out   (pwm_out)
    );

    // 在一个完整 PWM 周期内统计高电平采样数
    task measure_high;
        input  [1:0]   lvl;
        output integer got_high;
        begin
            level = lvl;
            repeat (2*PWM_PERIOD) @(negedge sys_clk);
            got_high = 0;
            for (i = 0; i < PWM_PERIOD; i = i + 1) begin
                @(negedge sys_clk);
                if (pwm_out === 1'b1) begin
                    got_high = got_high + 1;
                end
            end
        end
    endtask

    // 在指定窗口内统计上升沿个数
    task count_rises;
        input  integer cycles;
        output integer rises;
        begin
            rises    = 0;
            pwm_prev = pwm_out;
            for (i = 0; i < cycles; i = i + 1) begin
                @(negedge sys_clk);
                if (pwm_out === 1'b1 && pwm_prev === 1'b0) begin
                    rises = rises + 1;
                end
                pwm_prev = pwm_out;
            end
        end
    endtask

    initial begin
        sys_clk   = 1'b0;
        sys_rst_n = 1'b0;
        level     = 2'd0;
        errors    = 0;
        checks    = 0;

        repeat (10) @(negedge sys_clk);
        sys_rst_n = 1'b1;
        repeat (10) @(negedge sys_clk);

        // 档位 0：关 0%
        measure_high(2'd0, high_cnt);
        checks = checks + 1;
        $display("CHECK level0: high=%0d exp=0", high_cnt);
        if (high_cnt !== 0) begin
            errors = errors + 1;
            $display("ERROR level0 duty mismatch");
        end

        // 档位 1：中 50%
        measure_high(2'd1, high_cnt);
        checks = checks + 1;
        $display("CHECK level1: high=%0d exp=%0d", high_cnt, PWM_PERIOD/2);
        if (high_cnt !== (PWM_PERIOD/2)) begin
            errors = errors + 1;
            $display("ERROR level1 duty mismatch");
        end

        // 档位 2：亮 100%，同时核对 10 个周期内 10 个上升沿
        measure_high(2'd2, high_cnt);
        checks = checks + 1;
        $display("CHECK level2: high=%0d exp=%0d", high_cnt, PWM_PERIOD);
        if (high_cnt !== PWM_PERIOD) begin
            errors = errors + 1;
            $display("ERROR level2 duty mismatch");
        end

        // 周期核对：回到 50% 档（100% 档恒高，无上升沿）
        level = 2'd1;
        repeat (2*PWM_PERIOD) @(negedge sys_clk);
        count_rises(10*PWM_PERIOD, rise_cnt);
        checks = checks + 1;
        $display("CHECK period: rises=%0d exp=10 in %0d cycles", rise_cnt, 10*PWM_PERIOD);
        if (rise_cnt !== 10) begin
            errors = errors + 1;
            $display("ERROR period mismatch");
        end

        // 边界回落：2 -> 0 必须立即回到 0%
        measure_high(2'd0, high_cnt);
        checks = checks + 1;
        $display("CHECK level2->0: high=%0d exp=0", high_cnt);
        if (high_cnt !== 0) begin
            errors = errors + 1;
            $display("ERROR level2->0 fallback mismatch");
        end

        // 边界上升：0 -> 2 必须到达 100%
        measure_high(2'd2, high_cnt);
        checks = checks + 1;
        $display("CHECK level0->2: high=%0d exp=%0d", high_cnt, PWM_PERIOD);
        if (high_cnt !== PWM_PERIOD) begin
            errors = errors + 1;
            $display("ERROR level0->2 rise mismatch");
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

endmodule
