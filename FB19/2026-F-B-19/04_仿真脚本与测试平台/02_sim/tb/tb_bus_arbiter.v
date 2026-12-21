`timescale 1ns / 1ps
// I2C 总线仲裁自检：EEPROM(A) 优先，B 在 A 结束后获得授权；无请求时全部释放
module tb_bus_arbiter;

    reg clk;
    reg rst_n;
    reg req_a, req_b;
    reg done_a, done_b;
    wire grant_a, grant_b;

    integer errors;
    integer checks;

    always #10 clk = ~clk;

    bus_arbiter dut (
        .clk     (clk),
        .rst_n   (rst_n),
        .req_a   (req_a),
        .done_a  (done_a),
        .req_b   (req_b),
        .done_b  (done_b),
        .grant_a (grant_a),
        .grant_b (grant_b)
    );

    task check_grants;
        input exp_a;
        input exp_b;
        begin
            checks = checks + 1;
            if ((grant_a !== exp_a) || (grant_b !== exp_b)) begin
                errors = errors + 1;
                $display("ERROR grant_a=%b grant_b=%b exp %b/%b", grant_a, grant_b, exp_a, exp_b);
            end
        end
    endtask

    initial begin
        clk    = 1'b0;
        rst_n  = 1'b0;
        req_a  = 1'b0;
        req_b  = 1'b0;
        done_a = 1'b0;
        done_b = 1'b0;
        errors = 0;
        checks = 0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;
        repeat (5) @(negedge clk);

        // 同时请求：A 优先
        req_a = 1'b1;
        req_b = 1'b1;
        repeat (2) @(negedge clk);
        check_grants(1'b1, 1'b0);

        // A 完成：A 撤销请求，B 获得授权
        done_a = 1'b1;
        req_a  = 1'b0;
        repeat (2) @(negedge clk);
        check_grants(1'b0, 1'b1);
        done_a = 1'b0;

        // B 完成：全部释放
        done_b = 1'b1;
        req_b  = 1'b0;
        repeat (2) @(negedge clk);
        check_grants(1'b0, 1'b0);
        done_b = 1'b0;
        req_a  = 1'b0;
        req_b  = 1'b0;

        // 单独 B 请求
        req_b = 1'b1;
        repeat (2) @(negedge clk);
        check_grants(1'b0, 1'b1);
        done_b = 1'b1;
        req_b  = 1'b0;
        repeat (2) @(negedge clk);
        check_grants(1'b0, 1'b0);
        done_b = 1'b0;
        req_b  = 1'b0;

        // A 单独请求
        req_a = 1'b1;
        repeat (2) @(negedge clk);
        check_grants(1'b1, 1'b0);
        done_a = 1'b1;
        req_a  = 1'b0;
        repeat (2) @(negedge clk);
        check_grants(1'b0, 1'b0);

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #1_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
