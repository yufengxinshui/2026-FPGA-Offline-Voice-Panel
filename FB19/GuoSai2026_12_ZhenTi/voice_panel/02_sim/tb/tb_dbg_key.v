`timescale 1ns / 1ps
// 自检 testbench：调试按键消抖
// 参数：1MHz 等效时钟 + 5ms 门限，保持毫秒语义同时缩短仿真时间
// 覆盖：抖动串被抑制、稳定按下产生一次事件、长按不重复、释放不产生事件、再次按下再产生一次
module tb_dbg_key;

    localparam integer CLK_HZ      = 1_000_000;
    localparam integer DEBOUNCE_MS = 5;
    localparam integer CYC_PER_MS  = CLK_HZ / 1000;

    reg  sys_clk;
    reg  sys_rst_n;
    reg  key_in;
    wire press_pulse;

    integer errors;
    integer checks;
    integer press_cnt;
    integer i;
    time    t_start;
    time    t_pulse;

    always #500 sys_clk = ~sys_clk;   // 1MHz

    dbg_key_filter #(
        .DEBOUNCE_MS (DEBOUNCE_MS),
        .CLK_HZ      (CLK_HZ)
    ) dut (
        .sys_clk     (sys_clk),
        .sys_rst_n   (sys_rst_n),
        .key_in      (key_in),
        .press_pulse (press_pulse)
    );

    always @(posedge press_pulse) begin
        press_cnt = press_cnt + 1;
    end

    task wait_ms;
        input integer ms;
        integer n;
        begin
            n = ms * CYC_PER_MS;
            repeat (n) @(negedge sys_clk);
        end
    endtask

    initial begin
        sys_clk   = 1'b0;
        sys_rst_n = 1'b0;
        key_in    = 1'b1;
        errors    = 0;
        checks    = 0;
        press_cnt = 0;

        repeat (5) @(negedge sys_clk);
        sys_rst_n = 1'b1;
        repeat (5) @(negedge sys_clk);

        // 1) 抖动串：每段低 4ms + 高 1ms，均短于 5ms 门限
        for (i = 0; i < 4; i = i + 1) begin
            key_in = 1'b0;
            wait_ms(4);
            key_in = 1'b1;
            wait_ms(1);
        end
        key_in = 1'b1;
        wait_ms(2);
        checks = checks + 1;
        $display("CHECK bounce: press_cnt=%0d exp=0", press_cnt);
        if (press_cnt !== 0) begin
            errors = errors + 1;
            $display("ERROR bounce not rejected");
        end

        // 2) 稳定按下 6ms：应产生 1 次，延迟约 5ms
        t_start = $time;
        key_in  = 1'b0;
        i = 0;
        while (press_cnt == 0 && i < (8*CYC_PER_MS)) begin
            @(negedge sys_clk);
            i = i + 1;
        end
        t_pulse = $time;

        checks = checks + 1;
        $display("CHECK press_once: press_cnt=%0d exp=1", press_cnt);
        if (press_cnt !== 1) begin
            errors = errors + 1;
            $display("ERROR stable press not detected exactly once");
        end

        checks = checks + 1;
        $display("CHECK press_latency: %0d ns exp 4500000~5500000 ns", t_pulse - t_start);
        if ((t_pulse - t_start) < 4500000 || (t_pulse - t_start) > 5500000) begin
            errors = errors + 1;
            $display("ERROR debounce latency out of range");
        end

        // 3) 长按 20ms：不重复触发
        wait_ms(20);
        checks = checks + 1;
        $display("CHECK long_hold: press_cnt=%0d exp=1", press_cnt);
        if (press_cnt !== 1) begin
            errors = errors + 1;
            $display("ERROR long hold retriggered");
        end

        // 4) 释放 6ms：不产生事件
        key_in = 1'b1;
        wait_ms(6);
        checks = checks + 1;
        $display("CHECK release: press_cnt=%0d exp=1", press_cnt);
        if (press_cnt !== 1) begin
            errors = errors + 1;
            $display("ERROR release generated event");
        end

        // 5) 再次按下 6ms：产生第 2 次
        key_in = 1'b0;
        i = 0;
        while (press_cnt == 1 && i < (8*CYC_PER_MS)) begin
            @(negedge sys_clk);
            i = i + 1;
        end
        checks = checks + 1;
        $display("CHECK press_again: press_cnt=%0d exp=2", press_cnt);
        if (press_cnt !== 2) begin
            errors = errors + 1;
            $display("ERROR second press not detected");
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

endmodule
