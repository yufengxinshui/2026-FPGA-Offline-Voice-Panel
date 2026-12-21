`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_voice_wake_nomp3;
    logic clk=0, rst=1, tick_ms=0, event_valid=0;
    logic wake_required=1;
    logic [5:0] event_code=0;
    wire core_voice_valid, prompt_start, awake;
    wire [5:0] core_voice_code;
    wire [1:0] prompt_clip;
    integer prompt_count=0, core_count=0;
    logic [5:0] last_core=0;

    always #5 clk=~clk;
    ld3320_wake #(.WAKE_WINDOW_MS(4), .ENABLE_PROMPTS(0)) dut (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .wake_required(wake_required), .event_valid(event_valid), .event_code(event_code),
        .core_voice_valid(core_voice_valid), .core_voice_code(core_voice_code),
        .prompt_start(prompt_start), .prompt_clip(prompt_clip),
        .prompt_busy(1'b0), .prompt_done(1'b0), .prompt_error(1'b0),
        .awake(awake), .awake_led(), .voice_idle()
    );
    always @(posedge clk) begin
        if (prompt_start) prompt_count <= prompt_count+1;
        if (core_voice_valid) begin core_count <= core_count+1; last_core <= core_voice_code; end
    end
    task automatic emit(input [5:0] code);
        begin
            @(negedge clk); event_code=code; event_valid=1;
            @(negedge clk); event_valid=0;
            @(negedge clk); #1;
        end
    endtask
    task automatic ms_tick;
        begin @(negedge clk); tick_ms=1; @(negedge clk); tick_ms=0; #1; end
    endtask

    initial begin
        repeat (3) @(negedge clk); rst=0;
        emit(`CMD_SOCKET_ON);
        if (awake || core_count != 0) $fatal(1, "No-prompt mode failed to block sleep command");
        emit(`CMD_WAKE);
        if (!awake || prompt_count != 0 || core_count != 0)
            $fatal(1, "No-prompt wake was not immediate and silent");
        emit(`CMD_SOCKET_ON);
        if (core_count != 1 || last_core != `CMD_SOCKET_ON || prompt_count != 0)
            $fatal(1, "No-prompt command did not reach core without MP3");
        repeat (3) ms_tick();
        emit(`CMD_WAKE);
        if (!awake || prompt_count != 0 || core_count != 1)
            $fatal(1, "No-prompt repeated wake emitted a prompt or command");
        repeat (3) ms_tick();
        if (!awake) $fatal(1, "Repeated wake did not restart no-prompt window");
        ms_tick();
        if (awake) $fatal(1, "No-prompt window did not expire");
        emit(`CMD_LIGHT_ON);
        if (core_count != 1) $fatal(1, "No-prompt command accepted after timeout");
        // 常驻模式：命令不许先唤醒，唤醒词本身必须被吞掉；切回需唤醒后窗口立即关闭。
        wake_required = 0;
        @(negedge clk);
        emit(`CMD_WAKE);
        if (!awake || core_count != 1 || prompt_count != 0)
            $fatal(1, "Always-on mode forwarded the wake word or dropped awake");
        emit(`CMD_FAN_ON);
        if (core_count != 2 || last_core != `CMD_FAN_ON)
            $fatal(1, "Always-on command did not reach core");
        wake_required = 1;
        @(negedge clk); @(negedge clk);
        if (awake) $fatal(1, "Returning to wake mode did not close the window");
        emit(`CMD_LIGHT_ON);
        if (core_count != 2) $fatal(1, "Wake mode accepted a command without wake word");
        $display("PASS: tb_voice_wake_nomp3 (immediate wake, direct commands, repeat reset, timeout, zero prompts, always-on bypass)");
        $finish;
    end
    initial #30000 $fatal(1, "No-prompt wake test timeout");
endmodule
