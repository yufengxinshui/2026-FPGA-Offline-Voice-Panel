// 无扬声器原生 SPI 测试：直接唤醒、连续命令、无需词库重装载、零 MP3/FIFO 帧。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module tb_voice_wake_recovery;
    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    `include "ld3320_vocab.svh"
    localparam int WORD_COUNT = LAST_WORD;
    reg clk=0, rst=1, ld_irq_n=1, ld_sdo=0;
    always #10 clk=~clk;
    wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi;
    wire relay_enable, voice_awake;
    wire [5:0] last_voice;
    reg [7:0] command_code=0, candidate_count=0;
    integer result_reads=0, word_commits=0, arm_count=0, mp3_frames=0;
    reg enable_seen=0;
    time result_mark;

    panel_ld3320_top #(.CLK_HZ(100_000), .PWM_HZ(2_500), .SPI_HALF_CYCLES(2),
                       .WAKE_WINDOW_MS(100), .ENABLE_VOICE_PROMPTS(0)) dut (.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk), .rst(rst), .tune_values(72'd0), .voice_reconfigure(1'b0),
        .keypad_col_n(4'hF), .ld_irq_n(`PANEL_LD_USE_IRQ ? ld_irq_n : 1'b1), .ld_sdo(ld_sdo),
        .ld_rst_n(ld_rst_n), .ld_cs_n(ld_cs_n), .ld_sck(ld_sck), .ld_sdi(ld_sdi),
        .restore_valid(1'b0), .restore_scene(2'd0), .storage_ready(1'b1),
        .actuator_fault_valid(1'b0), .setup_active(1'b0), .scene_profiles(18'd0),
        .relay_enable(relay_enable), .voice_awake(voice_awake), .last_voice(last_voice)
    );

    task automatic chip_transaction;
        reg [47:0] request;
        reg [7:0] answer;
        integer bit_index, total_bits;
        begin
            request=0; answer=0; total_bits=24;
            @(negedge ld_cs_n);
            for (bit_index=0; bit_index<48; bit_index++) begin
                if (bit_index>=total_bits) break;
                @(negedge ld_sck);
                request[47-bit_index]=ld_sdi;
                if (bit_index==15) begin
                    if (request[47:32]==16'h0401) total_bits=48;
                    else if (request[47:40]==8'h05) begin
                        case (request[39:32])
                            8'h2B: answer=ld_irq_n ? 8'h00 : 8'h10;
                            8'hB2: answer=8'h21;
                            8'hBF: answer=8'h35;
                            8'hBA: answer=candidate_count;
                            8'hC5: begin answer=command_code; result_reads++; end
                            default: answer=0;
                        endcase
                    end
                end
                @(posedge ld_sck);
                if (bit_index>=16 && bit_index<23) begin #3; ld_sdo=answer[22-bit_index]; end
            end
            @(posedge ld_cs_n);
            request=request>>(48-total_bits);
            ld_sdo=0;
            if (total_bits!=24) begin
                mp3_frames++;
                $fatal(1, "No-prompt mode emitted an MP3/FIFO frame");
            end else if (request[23:16]==8'h04) begin
                case (request[15:0])
                    16'h3704: word_commits++;
                    16'h2910: enable_seen=1;
                    16'hBD00: if (enable_seen) begin enable_seen=0; arm_count++; end
                    16'h2900,16'h2B00: ld_irq_n=1;
                    16'hBD02: $fatal(1, "No-prompt mode entered MP3 mode");
                    default: ;
                endcase
            end
        end
    endtask
    initial forever chip_transaction();

    task automatic present_result(input [7:0] id);
        begin
            repeat (8) @(negedge clk);
            command_code=id; candidate_count=1; result_reads=0; ld_irq_n=0; result_mark=$time;
        end
    endtask

    initial begin
        repeat (4) @(negedge clk); rst=0;
        wait (arm_count==1);
        if (word_commits!=WORD_COUNT) $fatal(1, "Vocabulary load failed");
        force dut.panel.core.ui_status=`UI_VOICE_FAULT;
        repeat(2) @(negedge clk);
        release dut.panel.core.ui_status;
        present_result(8'd1);
        wait (voice_awake);
        $display("WAKE_RESULT_LATENCY_NS %0d POLL_MS %0d", $time-result_mark, `PANEL_LD_POLL_MS);
        if ($time-result_mark > 120000) $fatal(1,"Wake result exceeded 60 emulated ms including ASR restart");
        repeat (12) @(posedge clk); #1;
        if(dut.panel.ui_status != `UI_HOME || dut.panel.core.voice_apply != 0)
            $fatal(1,"Confirmed wake failed to clear stale result or applied device action");
        if (arm_count!=2 || word_commits!=WORD_COUNT || relay_enable || last_voice!=0)
            $fatal(1, "No-prompt wake reloaded words or executed a device action");

        repeat (3000) @(posedge clk); // 30 emulated ms since wake (reserve restart time); next result is inside 100-ms idle limit.
        present_result(8'd10);
        wait (relay_enable);
        $display("COMMAND_RESULT_LATENCY_NS %0d POLL_MS %0d",$time-result_mark,`PANEL_LD_POLL_MS);
        if (last_voice!=`CMD_SOCKET_ON || result_reads!=2)
            $fatal(1, "First no-prompt command failed over native SPI");
        repeat (3000) @(posedge clk); // Total conversation exceeds the original 100-ms absolute window.
        present_result(8'd11);
        wait (!relay_enable);
        if (last_voice!=`CMD_SOCKET_OFF || result_reads!=2)
            $fatal(1, "Consecutive no-prompt command failed over native SPI");
        repeat (12) @(posedge clk); #1;
        if (arm_count!=4 || word_commits!=WORD_COUNT)
            $fatal(1, "No-prompt commands did not re-arm ASR without reloading vocabulary");
        repeat (11000) @(posedge clk);
        if (voice_awake) $fatal(1, "Idle native-SPI dialogue failed to return to standby");
        present_result(8'd10);
        wait (dut.event_valid && dut.event_code==`CMD_SOCKET_ON);
        repeat (12) @(posedge clk); #1;
        if (relay_enable || last_voice!=`CMD_SOCKET_OFF)
            $fatal(1, "Device command executed after standby without a new wake");
        if (mp3_frames!=0) $fatal(1, "No-prompt mode generated MP3 traffic");
        // Standby zero-candidate results must re-arm without blocking the next wake.
        for (integer trial=0; trial<10; trial++) begin
            wait(dut.asr.state == dut.asr.LISTEN && !dut.asr.irq_pending);
            repeat(3000) @(posedge clk);
            present_result(8'd0); candidate_count=0;
            wait(dut.event_valid && dut.event_code==`CMD_UNRECOGNIZED);
            if(voice_awake || relay_enable) $fatal(1,"Standby reject woke or actuated device");
            wait(dut.asr.state == dut.asr.LISTEN && !dut.asr.irq_pending);
            repeat(3000) @(posedge clk);
            present_result(8'd1);
            wait(dut.event_valid && dut.event_code==`CMD_WAKE);
            repeat(12) @(posedge clk); #1;
            if(!voice_awake || relay_enable) $fatal(1,"Wake lost after standby reject");
            repeat(11000) @(posedge clk);
            if(voice_awake) $fatal(1,"Repeated trial failed to return to sleep");
        end
        if(word_commits!=WORD_COUNT || mp3_frames!=0) $fatal(1,"Recovery reloaded words or used MP3");
        $display("PASS: tb_voice_wake_recovery (stale fault cleared on confirmed wake, rolling dialogue, 10 standby reject/wake cycles, one vocabulary load)");
        $finish;
    end
    initial #20_000_000 $fatal(1, "No-prompt native SPI test timeout");
endmodule
