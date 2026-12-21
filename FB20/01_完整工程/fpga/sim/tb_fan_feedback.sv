// 自检测试台：tb_fan_feedback，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "device_feedback.svh"

module tb_fan_feedback;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    reg clk = 0;
    always #500 clk = ~clk;
    reg rst = 1, run_requested = 0, tach_in = 1;
    wire drive_permitted, value_valid, fault_event;
    wire [2:0] status;
    wire [3:0] reason;
    wire [15:0] value;
    integer fault_count = 0;

    fan_feedback #(.CLK_HZ(1_000_000), .FILTER_US(6), .MIN_PERIOD_US(1000),
                   .START_TIMEOUT_MS(40), .STALL_TIMEOUT_MS(30), .SAMPLE_MS(20)) dut (.*);

    always @(posedge clk)
        if (fault_event) fault_count <= fault_count + 1;

    task automatic set_request(input bit enable);
        @(negedge clk);
        run_requested = enable;
        @(negedge clk);
    endtask

    task automatic pulse(input integer low_us, input integer total_us);
        tach_in = 0;
        repeat (low_us) @(negedge clk);
        tach_in = 1;
        repeat (total_us - low_us) @(negedge clk);
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        pulse(100, 2000);
        if (status != `FB_OFF || drive_permitted || value_valid)
            $fatal(1, "Tach pulses with no run request should leave feedback off");

        set_request(1);
        if (status != `FB_STARTING || !drive_permitted)
            $fatal(1, "Start must permit drive before tach feedback is available");
        repeat (4) pulse(3, 2500);
        if (status != `FB_STARTING || value_valid)
            $fatal(1, "Short glitches must not confirm rotation");
        pulse(100, 500);
        pulse(100, 2000);
        if (status != `FB_STARTING)
            $fatal(1, "A second edge within the holdoff must not confirm rotation");
        wait (status == `FB_FAULT);
        #1;
        if (reason != `FB_NO_START || drive_permitted || value_valid || !fault_event)
            $fatal(1, "No-start timeout must remove drive and report an event");
        @(negedge clk);
        repeat (3) pulse(100, 5000);
        if (status != `FB_FAULT || drive_permitted || fault_count != 1)
            $fatal(1, "New tach edges must not cause an automatic restart or repeated events");

        set_request(0);
        if (status != `FB_OFF || reason != `FB_REASON_NONE || value != 0)
            $fatal(1, "Off command must clear the fault and old speed");
        set_request(1);
        repeat (10) pulse(100, 5000);
        if (status != `FB_RUNNING || !drive_permitted || !value_valid || value != 6000)
            $fatal(1, "5 ms pulses at 2 pulses/rev should report 6000 RPM");
        wait (status == `FB_FAULT);
        #1;
        if (reason != `FB_LOST_MOTION || drive_permitted || value_valid || value != 0 ||
            !fault_event)
            $fatal(1, "Running fan with lost feedback must remove drive and stale RPM");
        @(negedge clk);
        set_request(0);
        if (fault_count != 2 || status != `FB_OFF)
            $fatal(1, "Each fault should produce exactly one event");
        $display("PASS: tb_fan_feedback (tach filtering, measured RPM, latched no-start and stall)");
        $finish;
    end

    initial begin
        #250_000_000;
        $fatal(1, "Fan feedback test timed out");
    end
endmodule
