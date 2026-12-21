// ============================================================================
// ASR-PRO UART 适配器 + voice_guard 联调测试。
// 覆盖：初始化、正常命令双读、唤醒命令、校验错误、未知命令、释放清 pending。
// UART 帧：0xA5 + CMD + (0xA5 ^ CMD)，115200 8N1。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_uart_voice_adapter;
    localparam integer CLK_HZ = 50_000_000;
    localparam integer BAUD = 115_200;
    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;
    localparam [7:0] SOF = 8'hA5;

    reg clk = 0;
    reg rst = 1;
    reg tick_ms = 0;
    reg uart_rx = 1;
    integer tick_count = 0;

    wire module_rst_n;
    wire req_valid, req_ready;
    wire [1:0] req_op;
    wire rsp_valid, rsp_ok;
    wire [15:0] rsp_result;
    wire [5:0] rsp_cmd;
    wire result_pending;
    wire [63:0] voice_diag;
    wire event_valid, compare_valid;
    wire [5:0] event_code, compare_code;
    wire chip_reset;
    integer event_count = 0;
    integer base = 0;
    reg [5:0] last_event_code = 0;

    always #5 clk = ~clk;
    always @(posedge clk) begin
        if (event_valid) begin
            event_count <= event_count + 1;
            last_event_code <= event_code;
        end
    end
    always @(posedge clk) begin
        if (rst) begin
            tick_count <= 0;
            tick_ms <= 0;
        end else if (tick_count == CLK_HZ / 1000 - 1) begin
            tick_count <= 0;
            tick_ms <= 1;
        end else begin
            tick_count <= tick_count + 1;
            tick_ms <= 0;
        end
    end

    uart_voice_adapter #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .INIT_MS(1)) dut (
        .clk(clk), .chip_reset(chip_reset), .tick_ms(tick_ms),
        .uart_rx(uart_rx), .module_rst_n(module_rst_n),
        .req_valid(req_valid), .req_ready(req_ready), .req_op(req_op),
        .rsp_valid(rsp_valid), .rsp_ok(rsp_ok), .rsp_result(rsp_result),
        .rsp_cmd(rsp_cmd), .result_pending(result_pending), .voice_diag(voice_diag)
    );

    voice_guard #(
        .RESPONSE_TIMEOUT_MS(20), .RESET_MS(2),
        .INIT_TIMEOUT_MS(20), .RELEASE_TIMEOUT_MS(20)
    ) guard (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .result_pending(result_pending),
        .chip_reset(chip_reset), .req_valid(req_valid), .req_ready(req_ready), .req_op(req_op),
        .rsp_valid(rsp_valid), .rsp_ok(rsp_ok), .rsp_result(rsp_result), .rsp_cmd(rsp_cmd),
        .event_valid(event_valid), .event_code(event_code),
        .compare_valid(compare_valid), .compare_code(compare_code)
    );

    task fail(input string message);
        begin
            $display("FAIL: %0s", message);
            $finish;
        end
    endtask

    task send_byte(input [7:0] value);
        integer i;
        begin
            uart_rx = 0; // start
            repeat (CLKS_PER_BIT) @(posedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                uart_rx = value[i];
                repeat (CLKS_PER_BIT) @(posedge clk);
            end
            uart_rx = 1; // stop
            repeat (CLKS_PER_BIT) @(posedge clk);
        end
    endtask

    task send_frame(input [7:0] cmd);
        begin
            send_byte(SOF);
            send_byte(cmd);
            send_byte(SOF ^ cmd);
            repeat (8) @(posedge clk);
        end
    endtask

    task send_and_expect(input [7:0] cmd, input [5:0] expected, input string name);
        integer base;
        begin
            base = event_count;
            send_frame(cmd);
            wait (event_count != base);
            if (last_event_code !== expected) begin
                $display("FAIL: %0s expected=%0d got=%0d", name, expected, last_event_code);
                $finish;
            end
            $display("INFO: %0s -> %0d", name, last_event_code);
            repeat (8) @(posedge clk);
        end
    endtask

    initial begin
        repeat (2) @(posedge clk);
        rst = 1;
        repeat (2 * CLK_HZ / 1000) @(posedge clk);
        rst = 0;
        // 等 voice_guard 完成 RESET_CHIP 和适配器 INIT_MS。
        repeat (4 * CLK_HZ / 1000) @(posedge clk);
        if (!module_rst_n) fail("module_rst_n stayed low after init");

        // 1) 正常命令：必须双读一致并释放。
        send_and_expect(8'd2, `CMD_LIGHT_ON, "light_on");
        wait (!result_pending);

        // 2) 唤醒词：ld3320_wake 依赖 CMD_WAKE 打开窗口。
        send_and_expect(8'd1, `CMD_WAKE, "wake");
        wait (!result_pending);

        // 3) 校验错误：不能产生事件，bad_count 必须增加。
        base = event_count;
        send_byte(SOF);
        send_byte(8'd3);
        send_byte(8'h00);
        repeat (32) @(posedge clk);
        if (event_count != base) fail("bad checksum produced an event");
        if (dut.bad_count == 0) fail("bad checksum was not counted");

        // 4) 未知命令：校验正确但不在 1..33，统一作为 UNRECOGNIZED。
        send_and_expect(8'd60, 6'd60, "speech_toggle");
        send_and_expect(8'd64, `CMD_UNRECOGNIZED, "unknown");
        wait (!result_pending);

        // 5) 再发一次正常命令，确认释放后仍可接收。
        send_and_expect(8'd6, `CMD_FAN_ON, "fan_on");
        wait (!result_pending);

        // A missing checksum must not swallow the next complete command.
        send_byte(SOF);
        send_byte(8'd3);
        send_and_expect(8'd2, `CMD_LIGHT_ON, "recover_missing_checksum");
        wait (!result_pending);
        // A lone/repeated header must not shift the following packet.
        send_byte(SOF);
        send_and_expect(8'd6, `CMD_FAN_ON, "recover_repeated_header");
        wait (!result_pending);

        $display("PASS: tb_uart_voice_adapter");
        $finish;
    end

    initial begin
        #6_000_000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
