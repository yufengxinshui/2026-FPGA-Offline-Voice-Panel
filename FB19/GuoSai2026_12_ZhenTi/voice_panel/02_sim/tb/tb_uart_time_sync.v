`timescale 1ns / 1ps
// UART 授时自检：9600 8N1，"T"+HHMMSS+换行
//   1. 合法帧输出 set_req 且时分秒正确
//   2. 非法时分秒静默丢弃
//   3. 垃圾字节后仍可重新同步
module tb_uart_time_sync;

    localparam integer CLK_HZ = 1_000_000;
    localparam integer BIT_NS = 1_000_000_000 / 9600;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg rx = 1'b1;

    wire       rx_valid;
    wire [7:0] rx_data;
    wire       set_req;
    wire [7:0] set_hour, set_min, set_sec;

    integer checks = 0;
    integer errors = 0;
    integer set_cnt = 0;
    reg     set_req_d = 1'b0;
    reg [7:0] cap_h, cap_m, cap_s;

    always #500 clk = ~clk;

    uart_rx #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (9600)
    ) u_rx (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx       (rx),
        .rx_valid (rx_valid),
        .rx_data  (rx_data)
    );

    uart_time_sync #(
        .CLK_HZ (CLK_HZ)
    ) u_parse (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx_valid (rx_valid),
        .rx_data  (rx_data),
        .set_req  (set_req),
        .set_hour (set_hour),
        .set_min  (set_min),
        .set_sec  (set_sec)
    );

    always @(posedge clk) begin
        if (set_req && !set_req_d) begin
            set_cnt = set_cnt + 1;
            cap_h = set_hour;
            cap_m = set_min;
            cap_s = set_sec;
        end
        set_req_d <= set_req;
    end

    task check;
        input cond;
        input [8*64-1:0] msg;
        begin
            checks = checks + 1;
            if (!cond) begin
                errors = errors + 1;
                $display("ERROR %0s", msg);
            end
        end
    endtask

    task send_byte;
        input [7:0] b;
        integer i;
        begin
            rx = 1'b0;
            #(BIT_NS);
            for (i = 0; i < 8; i = i + 1) begin
                rx = b[i];
                #(BIT_NS);
            end
            rx = 1'b1;
            #(BIT_NS);
        end
    endtask

    task send_time;
        input [7:0] h0, h1, m0, m1, s0, s1;
        begin
            send_byte(8'h54);          // 'T'
            send_byte(8'h30 + h0);
            send_byte(8'h30 + h1);
            send_byte(8'h30 + m0);
            send_byte(8'h30 + m1);
            send_byte(8'h30 + s0);
            send_byte(8'h30 + s1);
            send_byte(8'h0A);          // \n
            #(BIT_NS * 4);
        end
    endtask

    initial begin
        repeat (10) @(negedge clk);
        rst_n = 1'b1;
        repeat (10) @(negedge clk);

        // 1) 合法帧 12:34:56
        send_time(4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd6);
        check(set_cnt == 1, "valid frame pulses set_req");
        check((cap_h === 8'd12) && (cap_m === 8'd34) && (cap_s === 8'd56),
              "valid frame time values");

        // 2) 非法小时 24:00:00
        send_time(4'd2, 4'd4, 4'd0, 4'd0, 4'd0, 4'd0);
        check(set_cnt == 1, "invalid hour ignored");

        // 3) 非法分钟 12:60:00
        send_time(4'd1, 4'd2, 4'd6, 4'd0, 4'd0, 4'd0);
        check(set_cnt == 1, "invalid minute ignored");

        // 4) 垃圾字节后重新同步 23:59:58
        send_byte(8'h00);
        send_byte(8'hFF);
        send_time(4'd2, 4'd3, 4'd5, 4'd9, 4'd5, 4'd8);
        check(set_cnt == 2, "resync after garbage");
        check((cap_h === 8'd23) && (cap_m === 8'd59) && (cap_s === 8'd58),
              "resync time values");

        // 5) 半帧后超时复位，再收完整帧
        send_byte(8'h54);
        send_byte(8'h31);
        #(1_100_000_000);          // >1s 无字节，帧解析复位
        send_time(4'd0, 4'd1, 4'd0, 4'd2, 4'd0, 4'd3);
        check(set_cnt == 3, "timeout resets partial frame");
        check((cap_h === 8'd1) && (cap_m === 8'd2) && (cap_s === 8'd3),
              "post-timeout frame values");

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #2_000_000_000;   // 2s（含 1.1s 超时用例；32 位延迟上限内）
        $display("SELFCHECK: FAIL timeout");
        $finish;
    end

endmodule
