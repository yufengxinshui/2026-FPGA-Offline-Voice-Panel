// 自检测试台：tb_panel_setup，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_panel_setup;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    logic clk = 0, rst = 1;
    logic [15:0] contacts = 0;
    logic [3:0] col_n;
    wire [3:0] row_drive_low;
    wire key_valid, key_long;
    wire [5:0] key_cmd;
    logic time_valid = 1, clock_done = 0, clock_ok = 0;
    logic [23:0] time_bcd = 24'h12_34_56;
    logic [56:0] timer_table = 0;
    wire [1:0] setup_mode, setup_slot, setup_field, setup_scene;
    wire [23:0] setup_time, clock_edit;
    wire setup_enabled, table_save, clock_save, review_enter;
    wire [56:0] table_edit;

    integer long_events = 0, writes = 0, clock_writes = 0, review_enters = 0;
    always #5 clk = ~clk;
    always_comb begin
        col_n = 4'hF;
        for (integer i = 0; i < 4; i++)
            if (row_drive_low[i]) col_n = col_n & ~contacts[4*i +: 4];
    end
    always @(posedge clk) begin
        if (key_long) long_events <= long_events + 1;
        if (table_save) begin
            writes <= writes + 1;
            timer_table <= table_edit;
        end
        if (clock_save) clock_writes <= clock_writes + 1;
        if (review_enter) review_enters <= review_enters + 1;
    end

    // 默认长按为 4000 帧即两秒；测试只压缩长按计数。
    keypad_scan #(.CLK_HZ(40_000), .HOLD_FRAMES(12)) scanner (.tune_debounce(8'd0), .*);
    panel_setup editor (.*);

    task automatic press(input int index, input int cycles = 105);
        contacts = 16'd1 << index;
        repeat (cycles) @(negedge clk);
        contacts = 0;
        repeat (105) @(negedge clk);
    endtask

    initial begin
        repeat (5) @(negedge clk);
        rst = 0;
        press(15);
        if (setup_mode != 0 || long_events) $fatal(1, "Short cancel must not open the setup page");
        press(15, 500);
        if (setup_mode != 1 || setup_slot != 0 || long_events != 1)
            $fatal(1, "Long press must open setup exactly once");

        press(5);  // 选择下一条定时记录。
        press(2);  // 小时加一。
        press(1);  // 选择下一字段，即分钟。
        press(2);
        press(6);  // 切换使能。
        press(7);  // 选择下一场景。
        if (setup_slot != 1 || setup_field != 1 || setup_time != 24'h01_01_00 ||
            !setup_enabled || setup_scene != `SCENE_SLEEP)
            $fatal(1, "Timer editing keys did not update the selected record");
        press(10);
        if (setup_mode != 0 || writes != 1 ||
            timer_table !== {19'd0, 1'b1, `SCENE_SLEEP, 16'h01_01, 19'd0})
            $fatal(1, "Save must update only the edited slot");

        press(15, 500);
        press(9); // 进入 RTC 校时页。
        if (setup_mode != 2 || setup_time != 24'h12_34_56) $fatal(1, "Clock setup seed");
        press(1);
        press(1);
        press(2);
        press(10);
        if (setup_mode != 3 || clock_writes != 1 || clock_edit != 24'h12_34_57)
            $fatal(1, "Clock setup must submit the edited time");
        clock_done = 1;
        clock_ok = 1;
        @(negedge clk);
        clock_done = 0;
        if (setup_time != 1) $fatal(1, "Clock result must show readback success");
        press(15);
        if (setup_mode != 0) $fatal(1, "Clock confirmation must close after a key");
        press(15, 500);
        press(14);
        if (setup_mode != 0 || review_enters != 1) $fatal(1, "Review entry mapping");
        $display("PASS: tb_panel_setup (matrix short/long press, timer editor, clock readback and review entry)");
        $finish;
    end
    initial #100_000 $fatal(1, "Setup key test timed out");
endmodule
