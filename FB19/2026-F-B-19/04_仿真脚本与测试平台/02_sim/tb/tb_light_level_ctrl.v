`timescale 1ns / 1ps
// 自检 testbench：3 档加减（关/中/亮）、0/2 边界饱和、复位、同时加减
module tb_light_level_ctrl;

    reg        sys_clk;
    reg        sys_rst_n;
    reg        inc_pulse;
    reg        dec_pulse;
    wire [1:0] level;

    integer errors;
    integer checks;

    always #10 sys_clk = ~sys_clk;   // 50MHz

    light_level_ctrl dut (
        .sys_clk   (sys_clk),
        .sys_rst_n (sys_rst_n),
        .inc_pulse (inc_pulse),
        .dec_pulse (dec_pulse),
        .level     (level)
    );

    task do_inc;
        begin
            @(negedge sys_clk);
            inc_pulse = 1'b1;
            @(negedge sys_clk);
            inc_pulse = 1'b0;
            repeat (2) @(negedge sys_clk);
        end
    endtask

    task do_dec;
        begin
            @(negedge sys_clk);
            dec_pulse = 1'b1;
            @(negedge sys_clk);
            dec_pulse = 1'b0;
            repeat (2) @(negedge sys_clk);
        end
    endtask

    task check_level;
        input [1:0] exp;
        input [255:0] tag;
        begin
            checks = checks + 1;
            if (level !== exp) begin
                errors = errors + 1;
                $display("ERROR %0s: level=%0d exp=%0d", tag, level, exp);
            end else begin
                $display("CHECK %0s: level=%0d", tag, level);
            end
        end
    endtask

    initial begin
        sys_clk   = 1'b0;
        sys_rst_n = 1'b0;
        inc_pulse = 1'b0;
        dec_pulse = 1'b0;
        errors    = 0;
        checks    = 0;

        repeat (5) @(negedge sys_clk);
        sys_rst_n = 1'b1;
        repeat (5) @(negedge sys_clk);
        check_level(2'd0, "reset");

        do_inc(); check_level(2'd1, "inc_to_mid");
        do_inc(); check_level(2'd2, "inc_to_bright");
        do_inc(); check_level(2'd2, "inc_at_max");

        do_dec(); check_level(2'd1, "dec_to_mid");
        do_dec(); check_level(2'd0, "dec_to_off");
        do_dec(); check_level(2'd0, "dec_at_min");

        do_inc(); check_level(2'd1, "inc_to_mid_again");

        // 同时加/减：保持原值
        @(negedge sys_clk);
        inc_pulse = 1'b1;
        dec_pulse = 1'b1;
        @(negedge sys_clk);
        inc_pulse = 1'b0;
        dec_pulse = 1'b0;
        repeat (2) @(negedge sys_clk);
        check_level(2'd1, "inc_dec_same_time");

        // 异步复位回 0
        sys_rst_n = 1'b0;
        repeat (2) @(negedge sys_clk);
        sys_rst_n = 1'b1;
        repeat (2) @(negedge sys_clk);
        check_level(2'd0, "reset_again");

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

endmodule
