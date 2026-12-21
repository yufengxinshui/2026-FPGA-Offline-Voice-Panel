// 动态词表原生 SPI 测试：休眠仅“小智”，唤醒后50词，连续命令不重装，超时回到单词。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
module tb_voice_dynamic_vocab;
    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    `include "ld3320_vocab.svh"
    reg clk=0, rst=1, ld_irq_n=1, ld_sdo=0;
    always #10 clk=~clk;
    wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi;
    wire relay_enable, voice_awake;
    wire [5:0] last_voice;
    reg [7:0] command_code=0, candidate_count=0;
    integer result_reads=0, word_commits=0, arm_count=0, mp3_frames=0;
    reg enable_seen=0;

    panel_ld3320_top #(.CLK_HZ(100_000), .PWM_HZ(2_500), .SPI_HALF_CYCLES(2),
                       .WAKE_WINDOW_MS(10000), .ENABLE_VOICE_PROMPTS(0), .DYNAMIC_WAKE_VOCAB(1)) dut (.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk), .rst(rst), .tune_values(72'd0), .voice_reconfigure(1'b0),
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
                @(negedge ld_sck); request[47-bit_index]=ld_sdi;
                if (bit_index==15) begin
                    if (request[47:32]==16'h0401) total_bits=48;
                    else if (request[47:40]==8'h05) case (request[39:32])
                        8'h2B: answer=ld_irq_n ? 8'h00 : 8'h10;
                        8'hB2: answer=8'h21;
                        8'hBF: answer=8'h35;
                        8'hBA: answer=candidate_count;
                        8'hC5: begin answer=command_code; result_reads++; end
                        default: answer=0;
                    endcase
                end
                @(posedge ld_sck);
                if (bit_index>=16 && bit_index<23) begin #3; ld_sdo=answer[22-bit_index]; end
            end
            @(posedge ld_cs_n); request=request>>(48-total_bits); ld_sdo=0;
            if (total_bits!=24) begin mp3_frames++; $fatal(1,"Dynamic mode emitted MP3/FIFO"); end
            else if (request[23:16]==8'h04) case (request[15:0])
                16'h3704: word_commits++;
                16'h2910: enable_seen=1;
                16'hBD00: if(enable_seen) begin enable_seen=0; arm_count++; end
                16'h2900,16'h2B00: ld_irq_n=1;
                16'hBD02: $fatal(1,"Dynamic mode entered MP3");
                default: ;
            endcase
        end
    endtask
    initial forever chip_transaction();
    task automatic present_result(input [7:0] id);
        begin
            repeat(8) @(negedge clk);
            command_code=id; candidate_count=1; result_reads=0; ld_irq_n=0;
        end
    endtask

    initial begin
        repeat(4) @(negedge clk); rst=0;
        wait(arm_count==1);
        if(word_commits!=1) $fatal(1,"Standby must load only Xiao Zhi, got %0d",word_commits);
        present_result(8'd1); wait(voice_awake);
        if(arm_count!=2 || word_commits!=1+LAST_WORD || relay_enable || last_voice!=0)
            $fatal(1,"Wake was advertised before full command vocabulary was ready");
        present_result(8'd10); wait(relay_enable);
        if(arm_count!=3) $fatal(1,"Socket-on re-arm count %0d, expected 3",arm_count);
        present_result(8'd11); wait(!relay_enable);
        if(arm_count!=4) $fatal(1,"Socket-off did not complete exactly one ASR re-arm");
        if(word_commits!=1+LAST_WORD) $fatal(1,"Continuous commands reloaded vocabulary");
        wait(!voice_awake); wait(arm_count==5);
        if(word_commits!=2+LAST_WORD) $fatal(1,"Timeout did not restore one-entry wake list");
        present_result(8'd1); wait(voice_awake);
        if(arm_count!=6) $fatal(1,"Second wake did not complete exactly one ASR re-arm");
        if(word_commits!=2+2*LAST_WORD) $fatal(1,"Second wake did not reload full command list");
        if(mp3_frames!=0) $fatal(1,"Dynamic mode generated MP3 traffic");
        $display("PASS: tb_voice_dynamic_vocab (1 wake entry, full commands before wake UI, no per-command reload, timeout restore)");
        $finish;
    end
    initial #100_000_000 $fatal(1,"Dynamic vocabulary timeout: arms=%0d words=%0d",arm_count,word_commits);
endmodule
