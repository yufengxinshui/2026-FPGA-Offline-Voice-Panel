`timescale 1ns/1ps
`include "panel_defs.svh"
module tb_voice_dialogue;
    reg clk=0, rst=1, tick_ms=0, event_valid=0;
    reg wake_required=1;
    reg [5:0] event_code=0;
    wire awake, default_awake, core_valid, prompt_start;
    wire [5:0] core_code;
    integer core_count=0;
    always #5 clk=~clk;
    ld3320_wake #(.WAKE_WINDOW_MS(8)) dut (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .wake_required(wake_required), .event_valid(event_valid), .event_code(event_code),
        .core_voice_valid(core_valid), .core_voice_code(core_code), .awake(awake),
        .prompt_start(prompt_start), .prompt_busy(1'b0), .prompt_done(1'b0), .prompt_error(1'b0)
    );
    ld3320_wake defaults (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .wake_required(wake_required), .event_valid(event_valid), .event_code(event_code),
        .awake(default_awake), .prompt_busy(1'b0), .prompt_done(1'b0), .prompt_error(1'b0)
    );
    always @(posedge clk) begin
        if (core_valid) core_count <= core_count+1;
        if (prompt_start) $fatal(1,"No-prompt dialogue emitted an MP3 request");
    end
    task automatic send(input [5:0] code, input bit with_tick=0);
        @(negedge clk); event_valid=1; event_code=code; tick_ms=with_tick;
        @(negedge clk); event_valid=0; tick_ms=0;
        @(negedge clk); #1;
    endtask
    task automatic ms_tick;
        @(negedge clk); tick_ms=1;
        @(negedge clk); tick_ms=0; #1;
    endtask
    initial begin
        repeat(3) @(negedge clk); rst=0;
        send(`CMD_LIGHT_ON);
        if (awake || core_count) $fatal(1,"Standby accepted a device command");
        send(`CMD_WAKE);
        repeat(4) begin
            repeat(7) ms_tick();
            if (!awake) $fatal(1,"Dialogue ended despite renewed commands");
            send(`CMD_LIGHT_ON);
        end
        if (core_count!=4) $fatal(1,"Long dialogue lost commands");
        repeat(7) ms_tick();
        send(`CMD_UNRECOGNIZED,1);
        if (awake) $fatal(1,"Reject on expiry must not renew or stall idle time");
        send(`CMD_WAKE);
        repeat(7) ms_tick();
        send(`CMD_LIGHT_OFF,1);
        if (!awake) $fatal(1,"Valid command at expiry must renew dialogue");
        repeat(7) ms_tick();
        if (!awake) $fatal(1,"Renewed dialogue expired early");
        ms_tick();
        if (awake) $fatal(1,"Idle dialogue did not return to standby");
        send(`CMD_WAKE);
        repeat(7) ms_tick();
        send(`CMD_VOICE_FAULT,1);
        if (awake || core_code!=`CMD_VOICE_FAULT) $fatal(1,"Fault extended idle time or lost fault reporting");
        // Real default count: tick_ms is accelerated, not the 10000-tick limit.
        @(negedge clk); rst=1;
        repeat(3) @(negedge clk); rst=0;
        if (defaults.WAKE_WINDOW_MS!=10000) $fatal(1,"Default idle time must be 10 seconds");
        send(`CMD_WAKE);
        repeat(9999) ms_tick();
        if (!default_awake) $fatal(1,"Default dialogue expired before 10000 ms ticks");
        ms_tick();
        if (default_awake) $fatal(1,"Default dialogue failed to expire at 10000 ms ticks");
        $display("PASS: tb_voice_dialogue (rolling commands, exact idle expiry, reject/fault no renewal, expiry-edge command, 10000-tick default)");
        $finish;
    end
    initial #2000000 $fatal(1,"Dialogue test timeout");
endmodule
