`timescale 1ns / 1ps
// 4x4 键盘自检：
//   1. 全 16 键逐键扫描，事件 ID 正确、每次按下只产生 1 个事件
//   2. 0/3/5ms 抖动注入，抖动量 ≤5ms 不产生额外事件
//   3. 长按 50ms 只产生 1 个事件
//   4. 释放后重新按下产生新事件
//   5. 多键同时按下按最小键号上报一次
//   6. 消抖延迟 4~5ms（3ms 时不得产生事件，5ms 内必须产生事件）
module tb_key_matrix_scan;

    reg         clk;
    reg         rst_n;
    reg  [15:0] pressed;

    wire [3:0]  row;
    wire [3:0]  col;
    wire        key_valid;
    wire [3:0]  key_id;
    wire [15:0] matrix_stable;
    wire [15:0] matrix_raw;

    integer errors;
    integer checks;
    integer event_count;
    reg [3:0] last_key;
    integer exp_count;
    integer k;
    integer t;
    time    press_time;
    time    event_time;

    always #10 clk = ~clk;   // 50MHz

    key_matrix_scan #(
        .CLK_HZ           (50_000_000),
        .SETTLE_US        (20),
        .DEBOUNCE_SAMPLES (9)
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .row           (row),
        .col           (col),
        .key_valid     (key_valid),
        .key_id        (key_id),
        .matrix_stable (matrix_stable),
        .matrix_raw    (matrix_raw)
    );

    model_keypad_4x4 u_pad (
        .row     (row),
        .pressed (pressed),
        .col     (col)
    );

    always @(posedge clk) begin
        if (key_valid) begin
            event_count <= event_count + 1;
            last_key    <= key_id;
            event_time  <= $time;
            $display("EVENT key=%0d at %0t", key_id, $time);
        end
    end

    // 稳定按住 hold_ms，然后释放并等待消抖
    task press_clean;
        input [3:0] kid;
        input integer hold_ms;
        begin
            press_time = $time;
            pressed = (16'h0001 << kid);
            repeat (hold_ms * 50000) @(negedge clk);
            pressed = 16'h0000;
            repeat (6 * 50000) @(negedge clk);
        end
    endtask

    // 抖动 bounce_us（100us 周期翻转），随后稳定按住 hold_ms
    task press_bounce;
        input [3:0] kid;
        input integer bounce_us;
        input integer hold_ms;
        integer bt;
        begin
            press_time = $time;
            for (bt = 0; bt < bounce_us; bt = bt + 100) begin
                if ((bt % 200) == 0) begin
                    pressed = (16'h0001 << kid);
                end else begin
                    pressed = 16'h0000;
                end
                repeat (5000) @(negedge clk);   // 100us
            end
            pressed = (16'h0001 << kid);
            repeat (hold_ms * 50000) @(negedge clk);
            pressed = 16'h0000;
            repeat (6 * 50000) @(negedge clk);
        end
    endtask

    task check_event;
        input [3:0] exp_id;
        begin
            checks = checks + 1;
            if (event_count !== exp_count) begin
                errors = errors + 1;
                $display("ERROR event_count=%0d exp=%0d (last key=%0d)",
                         event_count, exp_count, last_key);
            end
            checks = checks + 1;
            if (last_key !== exp_id) begin
                errors = errors + 1;
                $display("ERROR last_key=%0d exp=%0d", last_key, exp_id);
            end
        end
    endtask

    initial begin
        clk         = 1'b0;
        rst_n       = 1'b0;
        pressed     = 16'h0000;
        errors      = 0;
        checks      = 0;
        event_count = 0;
        last_key    = 4'd0;
        exp_count   = 0;
        event_time  = 0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;
        repeat (10) @(negedge clk);

        // 1) 全 16 键
        for (k = 0; k < 16; k = k + 1) begin
            exp_count = exp_count + 1;
            press_clean(k[3:0], 12);
            check_event(k[3:0]);
        end

        // 2) 消抖延迟：按下 3ms 时不得有事件，5ms 内必须产生事件（判稳 4ms + 扫描/采样相位）
        exp_count = exp_count + 1;
        press_time = $time;
        pressed = 16'h0001;   // key 0
        repeat (3 * 50000) @(negedge clk);
        checks = checks + 1;
        if (event_count !== (exp_count - 1)) begin
            errors = errors + 1;
            $display("ERROR event before 4ms debounce: count=%0d", event_count);
        end
        repeat (2 * 50000) @(negedge clk);
        checks = checks + 1;
        if (event_count !== exp_count) begin
            errors = errors + 1;
            $display("ERROR no event within 5ms: count=%0d", event_count);
        end
        checks = checks + 1;
        if (event_time < (press_time + 4_000_000) || event_time > (press_time + 5_000_000)) begin
            errors = errors + 1;
            $display("ERROR debounce latency out of range: %0d ns", event_time - press_time);
        end
        pressed = 16'h0000;
        repeat (6 * 50000) @(negedge clk);

        // 3) 0/3/5ms 抖动
        exp_count = exp_count + 1;
        press_bounce(4'd5, 0, 12);
        check_event(4'd5);

        exp_count = exp_count + 1;
        press_bounce(4'd6, 3000, 12);
        check_event(4'd6);

        exp_count = exp_count + 1;
        press_bounce(4'd7, 5000, 12);
        check_event(4'd7);

        // 4) 长按 50ms 只一次
        exp_count = exp_count + 1;
        press_clean(4'd8, 50);
        check_event(4'd8);

        // 5) 多键：3 与 7 同时按下，应上报 3
        exp_count = exp_count + 1;
        press_time = $time;
        pressed = (16'h0001 << 3) | (16'h0001 << 7);
        repeat (15 * 50000) @(negedge clk);
        pressed = 16'h0000;
        repeat (6 * 50000) @(negedge clk);
        check_event(4'd3);

        // 6) 释放后重新按下 key 7
        exp_count = exp_count + 1;
        press_clean(4'd7, 12);
        check_event(4'd7);

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0 events=%0d", checks, event_count);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d events=%0d", checks, errors, event_count);
        end
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
