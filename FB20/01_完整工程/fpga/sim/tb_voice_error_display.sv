// 无扬声器原生 SPI 测试：直接唤醒、连续命令、无需词库重装载、零 MP3/FIFO 帧。
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module tb_voice_error_display;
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
    reg enable_seen=0, fail_rearm=0;

    panel_ld3320_top #(.CLK_HZ(100_000), .PWM_HZ(2_500), .SPI_HALF_CYCLES(2),
                       .WAKE_WINDOW_MS(100_000), .ENABLE_VOICE_PROMPTS(0)) dut (.oled_key_valid(1'b0),.oled_key_command(6'd0),.clk(clk), .rst(rst), .tune_values(72'd0), .voice_reconfigure(1'b0),
        .keypad_col_n(4'hF), .ld_irq_n(`PANEL_LD_USE_IRQ ? ld_irq_n : 1'b1), .ld_sdo(ld_sdo),
        .ld_rst_n(ld_rst_n), .ld_cs_n(ld_cs_n), .ld_sck(ld_sck), .ld_sdi(ld_sdi),
        .restore_valid(1'b0), .restore_scene(2'd0), .storage_ready(1'b1),
        .actuator_fault_valid(1'b0), .setup_active(1'b0), .scene_profiles(18'd0),
        .relay_enable(relay_enable), .voice_awake(voice_awake), .last_voice(last_voice)
    );

    wire lcd_cs,lcd_sck,lcd_sid,lcd_rst_n;
    wire [7:0] lcd_db;
    wire [5:0] oled_nav = {scene,3'd0};
    wire [1:0] speech_phase=0;
    panel_lcd #(.CLK_HZ(100_000),.LCD_SCK_HZ(50_000),.LCD_MODE(2),.REFRESH_MS(2)) display (
        .clk(clk),.rst(rst),.scene(dut.panel.core.scene),
        .light_level(dut.panel.core.light_level),.fan_level(dut.panel.core.fan_level),
        .socket_on(dut.panel.core.socket_on),.muted(dut.panel.core.muted),
        .scene_busy(dut.panel.core.scene_busy),.ui_status(dut.panel.core.ui_status),
        .last_voice(last_voice),.confirm_mask(dut.panel.core.confirm_mask),
        .confirm_open(dut.panel.core.confirm_open),.confirm_pending(dut.panel.core.confirm_pending),
        .quiet_active(dut.panel.core.quiet_active),.store_error(1'b0),.time_valid(1'b0),
        .voice_awake(voice_awake),.wake_required(1'b1),.time_bcd(24'd0),.fan_feedback_status(3'd0),
        .fan_feedback_reason(4'd0),.fan_rpm_valid(1'b0),.fan_rpm(16'd0),
        .calendar_valid(1'b0),.setup_mode(2'd0),.setup_slot(2'd0),.setup_field(2'd0),
        .setup_scene(2'd0),.scheduled_scene(2'd0),.setup_time(24'd0),.setup_enabled(1'b0),
        .seconds_left(4'd0),.review_mode(2'd0),.review_device(2'd0),.review_number_valid(1'b0),
        .review_number(9'd0),.review_word(6'd0),.review_trials(7'd0),.review_attempts(7'd0),
        .review_noisy(1'b0),.review_listening(1'b0),.tune_active(1'b0),.tune_field(4'd0),
        .tune_value(8'd0),.tune_status(2'd0),.lcd_cs(lcd_cs),.lcd_sck(lcd_sck),
        .lcd_sid(lcd_sid),.lcd_rst_n(lcd_rst_n),.lcd_db(lcd_db)
    );
    integer double_beeps=0;
    always @(negedge clk) if(!rst && dut.panel.beep_request==2) double_beeps++;
    task automatic check_error(input [3:0] status, input [63:0] caption);
        reg [7:0] glyph;
        reg [15:0] rowbits;
        reg expected_pixel;
        integer ink;
        begin
            wait(display.snapshot.status==status && display.state==display.SET_Y && display.y==0);
            ink=0;
            for(integer yy=48;yy<64;yy++) for(integer xx=0;xx<128;xx++) begin
                glyph=caption[63-8*(xx/16) -: 8];
                rowbits=display.panel_glyphs[{glyph,4'(yy%16)}];
                expected_pixel=rowbits[15-(xx%16)];
                if(display.ui_fb[yy*16+xx/8][7-xx%8] !== expected_pixel)
                    $fatal(1,"Missing error glyph: state=%0d x=%0d y=%0d",status,xx,yy);
                ink+=expected_pixel;
            end
            if(ink==0) $fatal(1,"Empty error caption");
        end
    endtask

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
                            8'hB2: answer=(fail_rearm && dut.asr.state == dut.asr.START_ASR) ? 8'h00 : 8'h21;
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
            if (dut.asr.state != dut.asr.LISTEN)
                $fatal(1, "Next result injected while ASR was not ready");
            command_code=id; candidate_count=1; result_reads=0; ld_irq_n=0;
        end
    endtask

    initial begin
        repeat(4) @(negedge clk); rst=0;
        wait(arm_count==1); present_result(8'd1); wait(voice_awake);
        present_result(8'd255);
        wait(double_beeps==1);
        check_error(`UI_UNKNOWN,display.TEXT_UNKNOWN);
        if(relay_enable || dut.panel.core.light_level || dut.panel.core.fan_level)
            $fatal(1,"Reject changed device");
        present_result(8'd255); wait(double_beeps==2);
        present_result(8'd255); wait(double_beeps==3);
        check_error(`UI_QUIET,display.TEXT_QUIET);
        present_result(8'd2); wait(dut.panel.core.light_level==1);
        if(dut.panel.core.ui_status!=`UI_OK) $fatal(1,"Valid command blocked after error");
        $display("PASS: tb_voice_error_display (native SPI reject, double beep, OLED framebuffer error text, quiet and recovery)");
        $finish;
    end
    initial #40_000_000 $fatal(1,"Error display timeout");
endmodule
