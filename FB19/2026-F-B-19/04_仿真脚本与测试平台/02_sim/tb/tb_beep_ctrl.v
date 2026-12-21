`timescale 1ns / 1ps
// 蜂鸣器自检（BEEP_MS=20 缩放验证模式与静音；RTL 默认 100ms）：
//   1. 一短鸣：1 个脉冲
//   2. 两短鸣：脉冲-间隔-脉冲
//   3. 三短鸣：3 个脉冲
//   4. 静音：请求被屏蔽，busy=0
//   5. 静音中途生效：立即停止并清 busy
module tb_beep_ctrl;

    localparam integer BEEP_MS = 20;

    reg        clk;
    reg        rst_n;
    reg        beep_valid;
    reg  [1:0] beep_mode;
    reg        mute;

    wire       beep;
    wire       busy;

    integer errors;
    integer checks;
    integer pulse_cnt;
    time    t0;
    time    t1;

    always #10 clk = ~clk;   // 50MHz

    beep_ctrl #(
        .CLK_HZ  (50_000_000),
        .BEEP_MS (BEEP_MS)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .beep_valid (beep_valid),
        .beep_mode  (beep_mode),
        .mute       (mute),
        .beep       (beep),
        .busy       (busy)
    );

    task issue;
        input [1:0] mode;
        begin
            beep_mode  = mode;
            beep_valid = 1'b1;
            @(negedge clk);
            beep_valid = 1'b0;
        end
    endtask

    task check_pulse;
        input integer exp_ms;
        begin
            if (beep) begin
                t0 = $time;
            end else begin
                @(posedge beep);
                t0 = $time;
            end
            @(negedge beep);
            t1 = $time;
            checks = checks + 1;
            if ((t1 - t0) < (exp_ms * 1_000_000 - 100_000) ||
                (t1 - t0) > (exp_ms * 1_000_000 + 100_000)) begin
                errors = errors + 1;
                $display("ERROR pulse width = %0d ns, exp %0d ms", t1 - t0, exp_ms);
            end else begin
                $display("CHECK pulse width = %0d ns (%0d ms)", t1 - t0, exp_ms);
            end
            pulse_cnt = pulse_cnt + 1;
        end
    endtask

    task check_gap;
        input integer exp_ms;
        begin
            // 当前处于低电平
            t0 = $time;
            @(posedge beep);
            t1 = $time;
            checks = checks + 1;
            if ((t1 - t0) < (exp_ms * 1_000_000 - 200_000) ||
                (t1 - t0) > (exp_ms * 1_000_000 + 200_000)) begin
                errors = errors + 1;
                $display("ERROR gap = %0d ns, exp %0d ms", t1 - t0, exp_ms);
            end else begin
                $display("CHECK gap = %0d ns (%0d ms)", t1 - t0, exp_ms);
            end
        end
    endtask

    task wait_idle;
        begin
            while (busy) begin
                @(negedge clk);
            end
            repeat (5) @(negedge clk);
        end
    endtask

    initial begin
        clk        = 1'b0;
        rst_n      = 1'b0;
        beep_valid = 1'b0;
        beep_mode  = 2'd0;
        mute       = 1'b0;
        errors     = 0;
        checks     = 0;
        pulse_cnt  = 0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;
        repeat (10) @(negedge clk);

        // 1) 一短鸣
        issue(2'd1);
        check_pulse(BEEP_MS);
        wait_idle();
        checks = checks + 1;
        if (pulse_cnt !== 1 || busy !== 1'b0 || beep !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR single beep end pulse_cnt=%0d busy=%b beep=%b", pulse_cnt, busy, beep);
        end

        // 2) 两短鸣
        pulse_cnt = 0;
        issue(2'd2);
        check_pulse(BEEP_MS);
        check_gap(BEEP_MS);
        check_pulse(BEEP_MS);
        wait_idle();
        checks = checks + 1;
        if (pulse_cnt !== 2) begin
            errors = errors + 1;
            $display("ERROR double beep pulse_cnt=%0d exp 2", pulse_cnt);
        end

        // 3) 三短鸣
        pulse_cnt = 0;
        issue(2'd3);
        check_pulse(BEEP_MS);
        check_gap(BEEP_MS);
        check_pulse(BEEP_MS);
        check_gap(BEEP_MS);
        check_pulse(BEEP_MS);
        wait_idle();
        checks = checks + 1;
        if (pulse_cnt !== 3) begin
            errors = errors + 1;
            $display("ERROR triple beep pulse_cnt=%0d exp 3", pulse_cnt);
        end

        // 4) 静音时请求被屏蔽
        mute = 1'b1;
        issue(2'd1);
        repeat (5 * 50000) @(negedge clk);
        checks = checks + 1;
        if (beep !== 1'b0 || busy !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR muted request beep=%b busy=%b", beep, busy);
        end
        mute = 1'b0;

        // 5) 鸣叫中途静音
        issue(2'd3);
        @(posedge beep);
        repeat (5 * 50000) @(negedge clk);   // 5ms 后置静音
        mute = 1'b1;
        repeat (2) @(negedge clk);
        checks = checks + 1;
        if (beep !== 1'b0 || busy !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR mute abort beep=%b busy=%b", beep, busy);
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
