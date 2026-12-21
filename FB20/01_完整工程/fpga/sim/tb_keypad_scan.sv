// 自检测试台：tb_keypad_scan，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"
`include "panel_config.svh"

module tb_keypad_scan;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1;
    logic [15:0] contacts = 0;
    logic [3:0] col_n;
    wire [3:0] row_drive_low;
    wire key_valid, key_long;
    wire [5:0] key_cmd;
    int events = 0;
    logic [5:0] last_cmd;
    logic [5:0] expected [0:15];
    int prior_events;
    localparam int SCAN_CYCLES = 20;
    localparam int BOUNCE_CYCLES = (`PANEL_KEY_DEBOUNCE_FRAMES - 1) * SCAN_CYCLES - 10;
    int delay_cycles, max_cycles = 0;
    keypad_scan #(.CLK_HZ(40_000)) dut (.tune_debounce(8'd0), .*);
    always #5 clk = ~clk;
    always_comb begin
        col_n = 4'hf;
        for (int r = 0; r < 4; r++)
            if (row_drive_low[r]) col_n = col_n & ~contacts[r*4 +: 4];
    end
    always @(posedge clk) if (key_valid) begin events <= events + 1; last_cmd <= key_cmd; end

    initial begin
        expected = '{`CMD_LIGHT_UP, `CMD_LIGHT_DOWN, `CMD_FAN_UP, `CMD_FAN_DOWN,
                     `CMD_SOCKET_TOGGLE, `CMD_LIGHT_OFF, `CMD_FAN_OFF, `CMD_SOCKET_OFF,
                     `CMD_NORMAL, `CMD_SLEEP, `CMD_AWAY, `CMD_MUTE_TOGGLE,
                     `CMD_LIGHT_ON, `CMD_FAN_ON, `CMD_SOCKET_ON, `CMD_CANCEL};
        repeat (3) @(negedge clk);
        rst = 0;
        contacts = 16'h0001;
        repeat (BOUNCE_CYCLES) @(negedge clk);
        contacts = 0;
        repeat (40) @(negedge clk);
        if (events != 0) $fatal(1, "Bounce was accepted");
        contacts = 16'h0001;
        repeat (200) @(negedge clk);
        if (events != 1 || last_cmd !== `CMD_LIGHT_UP) $fatal(1, "Press not accepted within 5 scans");
        repeat (200) @(negedge clk);
        if (events != 1) $fatal(1, "Held key must not repeat");
        contacts = 0;
        repeat (200) @(negedge clk);
        contacts = 16'h0011;
        repeat (200) @(negedge clk);
        if (events != 1) $fatal(1, "Multi-key frame must not actuate");
        contacts = 0;
        repeat (200) @(negedge clk);
        contacts = 16'h0200;
        repeat (200) @(negedge clk);
        if (events != 2 || last_cmd !== `CMD_SLEEP) $fatal(1, "Second key mapping failed");
        for (int k = 0; k < 16; k++) begin
            contacts = 0;
            repeat (200) @(negedge clk);
            prior_events = events;
            contacts = 16'd1 << k;
            // 本测试缩放时钟下，40 个周期代表一毫秒。
            repeat (200) @(negedge clk);
            if (events != prior_events + 1 || last_cmd !== expected[k])
                $fatal(1, "Key %0d must produce its mapped command within 5 ms", k);
        end
        for (int row_id = 0; row_id < 4; row_id++) begin
            for (int phase_id = 0; phase_id < SCAN_CYCLES; phase_id++) begin
                contacts = 0;
                repeat (120) @(negedge clk);
                while (row_drive_low != 4'b0001 || dut.cycle != 0) @(negedge clk);
                repeat (phase_id) @(negedge clk);
                prior_events = events;
                contacts = 16'd1 << (row_id * 4);
                delay_cycles = 0;
                while (events == prior_events && delay_cycles < 200) begin
                    @(negedge clk);
                    delay_cycles++;
                end
                if (events != prior_events + 1 || last_cmd !== expected[row_id * 4] || delay_cycles > 120)
                    $fatal(1, "Row %0d phase %0d exceeded 3 ms (%0d cycles)", row_id, phase_id, delay_cycles);
                if (delay_cycles > max_cycles) max_cycles = delay_cycles;
            end
        end
        $display("Keypad phase sweep: %0d phases per row, simulated maximum %0.3f ms",
                 SCAN_CYCLES, real'(max_cycles) / 40.0);
        $display("PASS: tb_keypad_scan (all 16 keys, <=5 ms, bounce, held key and multi-key rejection)");
        $finish;
    end
    initial #350000 $fatal(1, "Key matrix test timed out");
endmodule
