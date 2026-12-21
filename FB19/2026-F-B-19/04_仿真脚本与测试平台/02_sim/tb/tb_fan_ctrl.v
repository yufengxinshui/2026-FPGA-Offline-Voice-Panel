`timescale 1ns / 1ps
// 自检 testbench：风扇 PWM + TB6612 方向控制
//   1. 复位安全态：PWM=0、AIN1=AIN2=0
//   2. PWM 频率 25kHz（2000 周期 @50MHz，满足 ≥20kHz）
//   3. 2 档占空比：低速 15% / 高速 45%
//   4. 100ms 软启动：2ms 约 2%、20ms 约 20%，45ms 到 45% 后保持
//   5. 降档立即生效；停止后 PWM=0、AIN1=AIN2=0
module tb_fan_ctrl;

    reg        clk;
    reg        rst_n;
    reg  [1:0] level;

    wire       fan_pwm;
    wire       fan_in1;
    wire       fan_in2;
    wire       active;

    integer errors;
    integer checks;
    integer high_cnt;
    integer i;
    integer cyc;
    time    t0;
    time    t1;

    always #10 clk = ~clk;   // 50MHz

    fan_ctrl #(
        .CLK_HZ        (50_000_000),
        .PWM_HZ        (25_000),
        .SOFT_START_MS (100)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .level    (level),
        .fan_pwm  (fan_pwm),
        .fan_in1  (fan_in1),
        .fan_in2  (fan_in2),
        .active   (active)
    );

    // 在一个 PWM 周期内统计高电平拍数
    task measure_duty;
        output integer high;
        begin
            @(posedge fan_pwm);
            high = 0;
            for (i = 0; i < 2000; i = i + 1) begin
                @(negedge clk);
                if (fan_pwm) begin
                    high = high + 1;
                end
            end
        end
    endtask

    task measure_zero;
        output integer high;
        begin
            high = 0;
            for (i = 0; i < 2000; i = i + 1) begin
                @(negedge clk);
                if (fan_pwm) begin
                    high = high + 1;
                end
            end
        end
    endtask

    task check_duty;
        input integer exp_high;
        input integer tol;
        begin
            checks = checks + 1;
            if ((high_cnt < (exp_high - tol)) || (high_cnt > (exp_high + tol))) begin
                errors = errors + 1;
                $display("ERROR duty high=%0d exp=%0d tol=%0d", high_cnt, exp_high, tol);
            end else begin
                $display("CHECK duty high=%0d exp=%0d", high_cnt, exp_high);
            end
        end
    endtask

    initial begin
        clk     = 1'b0;
        rst_n   = 1'b0;
        level   = 2'd0;
        errors  = 0;
        checks  = 0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;
        repeat (10) @(negedge clk);

        // 复位安全态
        checks = checks + 1;
        if (fan_pwm !== 1'b0 || fan_in1 !== 1'b0 || fan_in2 !== 1'b0 || active !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR reset state pwm=%b in1=%b in2=%b active=%b",
                     fan_pwm, fan_in1, fan_in2, active);
        end

        // 高速档（45%）
        level = 2'd2;
        repeat (2 * 50000) @(negedge clk);   // 2ms
        checks = checks + 1;
        if (fan_in1 !== 1'b1 || fan_in2 !== 1'b0 || active !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR run direction in1=%b in2=%b active=%b", fan_in1, fan_in2, active);
        end
        measure_duty(high_cnt);
        check_duty(40, 60);   // 2ms 软启动约 2%

        // 软启动中段：20ms 约 20%
        repeat (18 * 50000) @(negedge clk);
        measure_duty(high_cnt);
        check_duty(400, 80);

        // 45ms 到达高速档 45% 后保持
        repeat (30 * 50000) @(negedge clk);
        measure_duty(high_cnt);
        check_duty(900, 30);

        // 切低速档（15%）：降档立即生效，频率不变
        level = 2'd1;
        repeat (3 * 50000) @(negedge clk);
        @(posedge fan_pwm);
        t0 = $time;
        @(posedge fan_pwm);
        t1 = $time;
        cyc = (t1 - t0) / 20;
        checks = checks + 1;
        if (cyc !== 2000) begin
            errors = errors + 1;
            $display("ERROR pwm period = %0d cycles, exp 2000 (25kHz)", cyc);
        end else begin
            $display("CHECK pwm period = %0d cycles (25kHz)", cyc);
        end

        measure_duty(high_cnt);
        check_duty(300, 30);

        // 停止：输出全零
        level = 2'd0;
        repeat (2 * 50000) @(negedge clk);
        measure_zero(high_cnt);
        check_duty(0, 0);
        checks = checks + 1;
        if (fan_in1 !== 1'b0 || fan_in2 !== 1'b0 || active !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR stop state in1=%b in2=%b active=%b", fan_in1, fan_in2, active);
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #500_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
