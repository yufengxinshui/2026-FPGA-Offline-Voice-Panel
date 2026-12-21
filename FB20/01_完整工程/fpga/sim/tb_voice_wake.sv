`timescale 1ns/1ps
`include "panel_defs.svh"

module tb_voice_wake;
    logic clk=0, rst=1, tick_ms=0, event_valid=0;
    logic wake_required=1;
    logic [5:0] event_code=0;
    wire core_voice_valid, prompt_start, awake, awake_led, voice_idle;
    wire [5:0] core_voice_code;
    wire [1:0] prompt_clip;
    logic prompt_busy=0, prompt_done=0, prompt_error=0;
    integer prompt_count=0, core_count=0;
    logic [1:0] last_clip=0;
    logic [5:0] last_core=0;

    always #5 clk=~clk;
    ld3320_wake #(.WAKE_WINDOW_MS(8), .PROMPT_TIMEOUT_MS(20), .ENABLE_PROMPTS(1)) dut (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .wake_required(wake_required), .event_valid(event_valid), .event_code(event_code),
        .core_voice_valid(core_voice_valid), .core_voice_code(core_voice_code),
        .prompt_start(prompt_start), .prompt_clip(prompt_clip),
        .prompt_busy(prompt_busy), .prompt_done(prompt_done), .prompt_error(prompt_error),
        .awake(awake), .awake_led(awake_led), .voice_idle(voice_idle)
    );

    always @(posedge clk) begin
        if (prompt_start) begin prompt_count<=prompt_count+1; last_clip<=prompt_clip; end
        if (core_voice_valid) begin core_count<=core_count+1; last_core<=core_voice_code; end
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
    task automatic finish_prompt(input bit failed=0);
        begin
            @(negedge clk); prompt_busy=0; prompt_done=!failed; prompt_error=failed;
            @(negedge clk); prompt_done=0; prompt_error=0; #1;
        end
    endtask
    task automatic expect_prompt(input [1:0] clip, input integer old_count);
        begin
            if (prompt_count != old_count+1 || last_clip !== clip)
                $fatal(1, "Prompt mismatch got clip=%0d count=%0d expected clip=%0d count=%0d",
                       last_clip,prompt_count,clip,old_count+1);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk); rst=0;
        emit(`CMD_SOCKET_ON);
        if (awake || prompt_count != 0 || core_count != 0) $fatal(1, "Pre-wake command was not blocked");
        emit(`CMD_VOICE_FAULT);
        if (core_count != 1 || last_core != `CMD_VOICE_FAULT || awake)
            $fatal(1, "Voice fault must retain the original fault path");

        emit(`CMD_WAKE);
        expect_prompt(0,0);
        if (core_count != 1 || awake_led) $fatal(1, "Wake word leaked into core or finished too early");
        prompt_busy=1;
        repeat (5) ms_tick();
        if (awake) $fatal(1, "Wake completed while prompt was busy");
        finish_prompt();
        if (!awake || !awake_led) $fatal(1, "Wake prompt did not open command window");
        repeat (3) ms_tick();

        emit(`CMD_SOCKET_ON);
        expect_prompt(1,1);
        if (core_count != 2 || last_core != `CMD_SOCKET_ON) $fatal(1, "Valid command not forwarded");
        prompt_busy=1;
        repeat (6) ms_tick();
        if (!awake) $fatal(1, "Window ran during command prompt");
        finish_prompt();
        repeat (7) ms_tick();
        if (!awake) $fatal(1, "Command did not renew the idle window before prompt");
        ms_tick();
        if (awake) $fatal(1, "Renewed idle window did not resume after prompt");
        emit(`CMD_LIGHT_ON);
        if (core_count != 2 || prompt_count != 2) $fatal(1, "Command accepted after timeout");

        // 再次唤醒后覆盖未识别、重复唤醒和命令提示错误恢复。
        emit(`CMD_WAKE); prompt_busy=1; finish_prompt();
        emit(`CMD_UNRECOGNIZED);
        expect_prompt(2,3);
        if (core_count != 3 || last_core != `CMD_UNRECOGNIZED) $fatal(1, "Unknown command not forwarded");
        prompt_busy=1; finish_prompt(1);
        if (!awake) $fatal(1, "Command prompt error did not restore awake state");
        emit(`CMD_WAKE);
        if (prompt_count != 4) $fatal(1,"Failed audio was retried");
        if (core_count != 3) $fatal(1, "Repeated wake leaked into core");
        prompt_busy=1; finish_prompt();
        repeat (7) ms_tick(); if (!awake) $fatal(1, "Repeated wake window early timeout");
        ms_tick(); if (awake) $fatal(1, "Repeated wake window missing timeout");

        emit(`CMD_WAKE); prompt_busy=1; finish_prompt(1);
        if (!awake) $fatal(1, "Initial prompt error must not lock out voice wake");
        emit(`CMD_LIGHT_ON);
        if (core_count != 4 || last_core != `CMD_LIGHT_ON)
            $fatal(1, "Command path did not recover after initial prompt error");
        prompt_busy=1; finish_prompt(1);
        repeat (8) ms_tick();
        if (awake) $fatal(1, "Fail-open wake window did not time out");

        // Reset only for the independent first-prompt timeout scenario.
        @(negedge clk); rst=1; prompt_busy=0;
        @(negedge clk); rst=0;
        emit(`CMD_WAKE); prompt_busy=1;
        repeat (21) ms_tick();
        if (!awake) $fatal(1, "Initial prompt timeout must fail open to awake state");
        prompt_busy=0;
        emit(`CMD_LIGHT_ON);
        if (!core_voice_valid && last_core != `CMD_LIGHT_ON) $fatal(1,"Timeout blocked command");
        if (!dut.prompts_disabled) $fatal(1,"Timeout did not disable audio");
        $display("PASS: tb_voice_wake (sleep gating, wake/command/repeat/error clips, freeze/resume, fail-open error/timeout, fault path)");
        $finish;
    end
    initial #100000 $fatal(1,"Wake test timeout");
endmodule
