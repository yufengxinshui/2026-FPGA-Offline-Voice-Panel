// 自检测试台：tb_ld3320_spi_modes，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps

module spi_mode_case #(parameter integer MODE = 0)(output logic complete = 0);
    localparam bit PHASE = MODE % 2;
    localparam bit POLARITY = MODE >= 2;
    logic clk = 0, rst = 1, req_valid = 0, sdo = 0;
    wire req_ready, rsp_valid, cs_n, sck, sdi;
    wire [7:0] rsp_data;
    localparam [7:0] REPLY = 8'hB3;
    localparam [23:0] REQUEST = 24'hA5_C5_00;
    always #5 clk = ~clk;

    ld3320_spi #(.HALF_CYCLES(3), .CPOL(POLARITY), .CPHA(PHASE),
                 .READ_BYTE(8'hA5), .WRITE_BYTE(8'hA4)) dut (
        .req_read(1'b1), .req_addr(8'hC5), .req_data(8'hD9),
        .stream_valid(1'b0), .stream_ready(), .stream_addr(8'd0), .stream_data(32'd0), .stream_len(3'd0), .stream_done(), .*
    );

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;
        req_valid = 1;
        @(negedge cs_n);
        @(negedge clk);
        req_valid = 0;
        for (int i = 23; i >= 0; i--) begin
            if (!PHASE && i < 8) sdo = REPLY[i];
            @(sck);
            #1;
            if (sck == POLARITY || cs_n) $fatal(1, "Mode %0d leading edge", MODE);
            if (PHASE && i < 8) sdo = REPLY[i];
            if (!PHASE && sdi !== REQUEST[i]) $fatal(1, "Mode %0d CPHA 0 SDI bit %0d", MODE, i);
            @(sck);
            #1;
            if (sck != POLARITY || cs_n) $fatal(1, "Mode %0d trailing edge", MODE);
            if (PHASE && sdi !== REQUEST[i]) $fatal(1, "Mode %0d CPHA 1 SDI bit %0d", MODE, i);
        end
        wait (rsp_valid);
        #1;
        if (rsp_data !== REPLY || !cs_n) $fatal(1, "Mode %0d readback", MODE);
        complete = 1;
    end
endmodule

module tb_ld3320_spi_modes;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] complete;
    for (genvar i = 0; i < 4; i++) begin : cases
        spi_mode_case #(.MODE(i)) run (.complete(complete[i]));
    end
    initial begin
        wait (&complete);
        $display("PASS: tb_ld3320_spi_modes (CPOL/CPHA 0..3, configurable command bytes)");
        $finish;
    end
    initial #10000 $fatal(1, "SPI mode tests did not finish");
endmodule
