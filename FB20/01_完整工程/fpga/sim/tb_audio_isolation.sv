// 原生 SPI 集成测试：唤醒、提示音、ASR 重装载、双读校验和故障恢复。
// 仿真通过不等同于实板音频、电气或识别率通过。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module tb_audio_isolation;
    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    defparam dut.asr.AUDIO_TIMEOUT_MS = 200;
    wire confirm_open;
    `include "ld3320_vocab.svh"
    localparam [7:0] TEST_GAIN = 8'd66, TEST_VAD = 8'd17;
    wire [71:0] tune_values = {8'd4, TEST_GAIN, TEST_VAD, 48'd0};
    localparam int WORD_COUNT = LAST_WORD;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg ld_irq_n = 1, ld_sdo = 0;
    wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi;
    wire relay_enable, voice_awake;
    wire [1:0] light_level, fan_level;
    wire [3:0] ui_status;
    wire [5:0] last_voice;
    reg [7:0] command_code = 0, candidate_count = 0;
    reg corrupt_alternate_reads = 0;
    integer result_reads = 0, word_commits = 0, arm_count = 0;
    integer mp3_fifo_bytes = 0, mp3_sessions = 0;
    reg enable_seen = 0, mp3_active = 0, mp3_end_notified = 0;
    reg pll_seen = 0, vad_seen = 0, gain_seen = 0;
    reg [7:0] reg29 = 0, reg02 = 0;
    integer status_polls = 0;

    panel_ld3320_top #(.CLK_HZ(100_000), .PWM_HZ(2_500), .SPI_HALF_CYCLES(2),
                       .WAKE_WINDOW_MS(100_000), .USE_RUNTIME_TUNING(1), .ENABLE_VOICE_PROMPTS(1)) dut (.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk), .rst(rst), .tune_values(tune_values), .voice_reconfigure(1'b0),
        .keypad_col_n(4'hF), .ld_irq_n(`PANEL_LD_USE_IRQ ? ld_irq_n : 1'b1), .ld_sdo(ld_sdo),
        .ld_rst_n(ld_rst_n), .ld_cs_n(ld_cs_n), .ld_sck(ld_sck), .ld_sdi(ld_sdi),
        .restore_valid(1'b0), .restore_scene(2'd0), .storage_ready(1'b1),
        .actuator_fault_valid(1'b0), .setup_active(1'b0),
        .scene_profiles(18'd0), .relay_enable(relay_enable), .voice_awake(voice_awake),
        .ui_status(ui_status), .last_voice(last_voice), .light_level(light_level), .fan_level(fan_level)
    );

    task automatic delayed_irq;
        begin
            repeat (6) @(negedge clk);
            ld_irq_n = 0;
        end
    endtask

    // 从物理 CS/SCK/SDI/SDO 模拟 LD3320；04 01 为最长 48 位 FIFO 写，其余保持 24 位。
    task automatic chip_transaction;
        reg [47:0] request;
        reg [7:0] answer;
        integer bit_index, total_bits;
        begin
            request = 0;
            answer = 0;
            total_bits = 24;
            @(negedge ld_cs_n);
            for (bit_index = 0; bit_index < 48; bit_index++) begin
                if (bit_index >= total_bits) break;
                @(negedge ld_sck);
                request[47-bit_index] = ld_sdi;
                if (bit_index == 15) begin
                    if (request[47:32] == 16'h0401) total_bits = 48;
                    else if (request[47:40] == 8'h05) begin
                        case (request[39:32])
                            8'h06: answer = 0; // 本集成测试让 FIFO 连续接收，满路径由 tb_ld3320_mp3 覆盖。
                            8'h2B: begin
                                answer = ld_irq_n ? 8'h00 : 8'h10;
                                status_polls++;
                            end
                            8'h29: answer = reg29;
                            8'h02: answer = reg02;
                            8'hB2: answer = 8'h21;
                            8'hBF: answer = 8'h35;
                            8'hBA: answer = mp3_active ? (mp3_end_notified ? 8'h20 : 8'h00) : candidate_count;
                            8'hC5: begin
                                answer = command_code;
                                if (corrupt_alternate_reads && result_reads % 2 == 1)
                                    answer = command_code ^ 8'h01;
                                result_reads++;
                            end
                            default: answer = 0;
                        endcase
                    end
                end
                @(posedge ld_sck);
                if (bit_index >= 16 && bit_index < 23) begin
                    #3;
                    ld_sdo = answer[22-bit_index];
                end
            end
            @(posedge ld_cs_n);
            request = request >> (48-total_bits);
            ld_sdo = 0;

            if (total_bits == 48) begin
                if (request[47:32] != 16'h0401) $fatal(1, "Invalid long SPI frame");
                mp3_fifo_bytes += 4;
                if (request[31:0] === 32'bx) $fatal(1, "Unknown FIFO payload");
            end else if (request[23:16] == 8'h04) begin
                if (request[15:8] == 8'h11) begin
                    if (request[7:0] !== (`PANEL_LD_PROFILE_MHZ == 22 ? 8'h0A : 8'h0B))
                        $fatal(1, "PLL profile mismatch");
                    pll_seen = 1;
                end
                if (request[15:0] == {8'hB3, TEST_VAD}) vad_seen = 1;
                if (request[15:0] == {8'h35, TEST_GAIN}) gain_seen = 1;
                if (request[15:8] == 8'h29) reg29 = request[7:0];
                if (request[15:8] == 8'h02) reg02 = request[7:0];
                case (request[15:0])
                    16'h3704: word_commits++;
                    16'h2910: if (!mp3_active) enable_seen = 1;
                    16'hBD00: if (enable_seen && !mp3_active) begin
                        enable_seen = 0;
                        arm_count++;
                    end
                    16'hBD02: mp3_active = 1;
                    16'h2900: ld_irq_n = 1;
                    16'h2B00: ld_irq_n = 1;
                    16'hBC00: mp3_end_notified = 0;
                    default: ;
                endcase
                if (request[15:0] == 16'hBD00) mp3_active = 0;
                if (request[15:0] == 16'hBC01) begin
                    mp3_end_notified = 1;
                    fork delayed_irq(); join_none
                end
                if (request[15:0] == 16'h855A) begin
                    mp3_sessions++;
                    if (mp3_fifo_bytes != 1296) $fatal(1, "Prompt started before 1296 audio bytes: %0d", mp3_fifo_bytes);
                    mp3_fifo_bytes = 0;
                    fork delayed_irq(); join_none
                end
            end
        end
    endtask

    initial forever begin
        fork
            chip_transaction();
            begin @(negedge ld_rst_n); end
        join_any
        disable fork;
    end

    task automatic present_result(input [7:0] id, input [7:0] count);
        begin
            repeat (8) @(negedge clk);
            command_code = id;
            candidate_count = count;
            result_reads = 0;
            ld_irq_n = 0;
        end
    endtask

    initial begin
        for (integer scenario=0; scenario<3; scenario++) begin
            rst=1; ld_irq_n=1; command_code=0; candidate_count=0;
            word_commits=0; arm_count=0; mp3_sessions=0; mp3_fifo_bytes=0;
            enable_seen=0; mp3_active=0; mp3_end_notified=0;
            repeat(8) @(negedge clk); rst=0;
            wait(arm_count==1);
            present_result(1,1);
            wait(dut.asr.state == dut.asr.MP3);
            case(scenario)
                0: force dut.asr.mp3_req_valid=0; // Audio register bus never accepts.
                1: force dut.asr.mp3_stream_valid=0; // FIFO transfer stalls.
                2: force dut.asr.optional_prompt_playback.mp3.req_rdata=0; // No end/IRQ.
            endcase
            wait(!ld_rst_n); // Bounded watchdog forces physical reset and cancels SPI.
            release dut.asr.mp3_req_valid;
            release dut.asr.mp3_stream_valid;
            release dut.asr.optional_prompt_playback.mp3.req_rdata;
            mp3_active=0; ld_irq_n=1;
            wait(arm_count==2);
            wait(voice_awake && !dut.mp3_busy);
            repeat(8) @(negedge clk);
            if(!dut.panel.wake_control.prompts_disabled || !dut.asr.audio_disabled)
                $fatal(1,"Audio failure must disable subsequent attempts");
            present_result(10,1); wait(relay_enable); wait(arm_count==3);
            present_result(11,1); wait(!relay_enable); wait(arm_count==4);
            if(word_commits != 2*WORD_COUNT || mp3_sessions != 0)
                $fatal(1,"Degraded ASR reloaded vocabulary or retried audio");
            $display("ISOLATION_CASE_PASS %0d",scenario);
        end
        $display("PASS: tb_audio_isolation (register stall, FIFO stall, missing end; reset, ASR recovery, two commands, no audio retries)");
        $finish;
    end

    initial begin
        #200_000_000;
        $fatal(1, "Test timed out. Armed %0d times, reads %0d, MP3 sessions %0d", arm_count, result_reads, mp3_sessions);
    end
endmodule
