// 无扬声器原生 SPI 测试：直接唤醒、连续命令、无需词库重装载、零 MP3/FIFO 帧。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module tb_voice_reject;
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

    panel_ld3320_top #(.CLK_HZ(100_000), .PWM_HZ(2_500), .SPI_HALF_CYCLES(2),
                       .WAKE_WINDOW_MS(100_000), .ENABLE_VOICE_PROMPTS(0), .USE_RUNTIME_TUNING(1)) dut (.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk), .rst(rst), .tune_values({8'd0, 8'h4C, 8'h18, 48'd0}), .voice_reconfigure(1'b0),
        .keypad_col_n(4'hF), .ld_irq_n(`PANEL_LD_USE_IRQ ? ld_irq_n : 1'b1), .ld_sdo(ld_sdo),
        .ld_rst_n(ld_rst_n), .ld_cs_n(ld_cs_n), .ld_sck(ld_sck), .ld_sdi(ld_sdi),
        .restore_valid(1'b0), .restore_scene(2'd0), .storage_ready(1'b1),
        .actuator_fault_valid(1'b0), .setup_active(1'b0), .scene_profiles(18'd0),
        .relay_enable(relay_enable), .voice_awake(voice_awake), .last_voice(last_voice)
    );

    integer diagnostic_samples=0;
    always @(negedge clk) if (!rst) begin
        if (dut.voice_diag[63:56] !== 8'd1 ||
            dut.voice_diag[39:32] !== 8'h4C ||
            dut.voice_diag[31:24] !== 8'h18)
            $fatal(1, "Diagnostic schema/effective parameters mismatch");
        if (dut.voice_diag[43] && dut.voice_diag[41] == 0) begin
            if (dut.voice_diag[15:0] !== dut.voice_rsp_result)
                $fatal(1, "Raw diagnostic snapshot mismatch");
            diagnostic_samples++;
        end
    end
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
                if (bit_index==15) begin #3; ld_sdo=answer[7]; end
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
            command_code=id; candidate_count=1; result_reads=0; ld_irq_n=0;
        end
    endtask

    initial begin
        repeat (4) @(negedge clk); rst=0;
        wait (arm_count==1);
        if (word_commits!=WORD_COUNT) $fatal(1, "Vocabulary load failed");
        present_result(8'd1);
        wait (voice_awake);
        repeat (12) @(posedge clk); #1;
        if (arm_count!=2 || word_commits!=WORD_COUNT || relay_enable || last_voice!=0)
            $fatal(1, "No-prompt wake reloaded words or executed a device action");

        present_result(8'd10);
        wait (relay_enable);
        if (last_voice!=`CMD_SOCKET_ON || result_reads!=2)
            $fatal(1, "First no-prompt command failed over native SPI");
        present_result(8'd11);
        wait (!relay_enable);
        if (last_voice!=`CMD_SOCKET_OFF || result_reads!=2)
            $fatal(1, "Consecutive no-prompt command failed over native SPI");
        repeat (12) @(posedge clk); #1;
        if (arm_count!=4 || word_commits!=WORD_COUNT)
            $fatal(1, "No-prompt commands did not re-arm ASR without reloading vocabulary");
        if (dut.voice_diag[7:0] !== 8'd11 || diagnostic_samples < 6)
            $fatal(1, "Diagnostic result stream missing");
        present_result(8'hFF);
        wait (dut.event_valid && dut.event_code==`CMD_UNRECOGNIZED);
        repeat (12) @(posedge clk); #1;
        if (dut.voice_diag[7:0] !== 8'hFF || relay_enable)
            $fatal(1, "Invalid raw ID was lost or executed");
        repeat (2) begin
            present_result(8'hFF);
            wait (dut.event_valid && dut.event_code==`CMD_UNRECOGNIZED);
            repeat (12) @(posedge clk); #1;
        end
        if (!dut.quiet_active || relay_enable || !voice_awake || word_commits!=WORD_COUNT)
            $fatal(1, "Three reject results must cause quiet mode without executing a device action");
        // No waiting for the 5-second reject timer: the next valid command must execute.
        present_result(8'd10);
        wait(relay_enable);
        repeat(12) @(posedge clk); #1;
        if(dut.quiet_active || word_commits!=WORD_COUNT)
            $fatal(1,"Previous rejects blocked the next command or reloaded ASR");
        repeat(3) begin
            present_result(8'hFF);
            wait(dut.event_valid && dut.event_code==`CMD_UNRECOGNIZED);
            repeat(12) @(posedge clk);
        end
        if(!dut.quiet_active) $fatal(1,"Reject backoff not entered");
        present_result(8'd1);
        wait(dut.event_valid && dut.event_code==`CMD_WAKE);
        repeat(12) @(posedge clk); #1;
        if(dut.quiet_active || dut.panel.ui_status!=`UI_HOME || !relay_enable)
            $fatal(1,"Wake did not clear stale reject state or changed an actuator");
        present_result(8'd11);
        wait(!relay_enable);
        if(word_commits!=WORD_COUNT) $fatal(1,"Failure recovery reloaded vocabulary");
        if (mp3_frames!=0) $fatal(1, "No-prompt mode generated MP3 traffic");
        $display("PASS: tb_voice_reject (schema, runtime gain/VAD, raw snapshots, ID255 rejected, three rejects enter quiet mode, no device execution, one vocabulary load)");
        $finish;
    end
    initial #20_000_000 $fatal(1, "No-prompt native SPI test timeout");
endmodule
