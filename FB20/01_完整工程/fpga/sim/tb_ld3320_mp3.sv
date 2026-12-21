`timescale 1ns/1ps
`include "panel_defs.svh"
`include "ld3320_prompt_rom.svh"

module tb_ld3320_mp3;
    localparam integer CLK_HZ = 10_000;
    localparam integer CLIP_BYTES = PROMPT_WAKE_LENGTH;
    logic clk=0, rst=1, tick_ms=0, start=0;
    logic [1:0] clip_id=0;
    wire busy, done, error;
    wire [1:0] active_clip;
    wire req_valid, req_read, stream_valid;
    wire [7:0] req_addr, req_data, stream_addr;
    wire [31:0] stream_data;
    wire [2:0] stream_len;
    logic req_done=0, stream_done=0, irq_n=1;
    logic [7:0] req_rdata=0;
    logic [7:0] regs [0:255];
    integer data_count=0, stream_frames=0;
    logic started_play=0, end_notified=0, irq_flag=0;
    integer completed_clips=0;
    integer ms_div=0;

    always #5 clk=~clk;
    always @(posedge clk) begin
        if (ms_div == CLK_HZ/1000-1) begin ms_div<=0; tick_ms<=1; end
        else begin ms_div<=ms_div+1; tick_ms<=0; end
    end

    ld3320_mp3_play #(.CLK_HZ(CLK_HZ), .PROFILE_MHZ(24), .USE_IRQ(1),
                      .PLAY_TIMEOUT_MS(20), .POLL_MS(1)) dut (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .start(start), .clip_id(clip_id),
        .irq_n(irq_n), .busy(busy), .done(done), .error(error), .active_clip(active_clip),
        .req_valid(req_valid), .req_ready(1'b1), .req_read(req_read),
        .req_addr(req_addr), .req_data(req_data), .req_done(req_done), .req_rdata(req_rdata),
        .stream_valid(stream_valid), .stream_ready(1'b1), .stream_addr(stream_addr),
        .stream_data(stream_data), .stream_len(stream_len), .stream_done(stream_done)
    );

    // 仅用于参数静态核对，不驱动第二份播放流程。
    ld3320_mp3_play #(.CLK_HZ(CLK_HZ), .PROFILE_MHZ(22)) dut22 (
        .clk(clk), .rst(1'b1), .tick_ms(1'b0), .start(1'b0), .clip_id(2'd0),
        .irq_n(1'b1), .busy(), .done(), .error(), .active_clip(),
        .req_valid(), .req_ready(1'b0), .req_read(), .req_addr(), .req_data(),
        .req_done(1'b0), .req_rdata(8'd0), .stream_valid(), .stream_ready(1'b0),
        .stream_addr(), .stream_data(), .stream_len(), .stream_done(1'b0)
    );

    always @(posedge clk) begin
        req_done <= 0;
        stream_done <= 0;
        if (req_valid) begin
            req_done <= 1;
            if (req_read) begin
                case (req_addr)
                    8'h06: req_rdata <= (!started_play && data_count >= 4) ? 8'h08 : 8'h00;
                    8'h2B: begin req_rdata <= irq_flag ? 8'h04 : 8'h00; irq_flag <= 0; end
                    8'hBA: req_rdata <= end_notified ? 8'h20 : 8'h00;
                    default: req_rdata <= regs[req_addr];
                endcase
            end else begin
                regs[req_addr] <= req_data;
                if (req_addr == 8'h85 && req_data == 8'h5A) started_play <= 1;
                if (req_addr == 8'hBC) end_notified <= req_data == 8'h01;
            end
        end
        if (stream_valid) begin
            stream_done <= 1;
            if (stream_addr != 8'h01 || stream_len == 0 || stream_len > 4)
                $fatal(1, "Bad FIFO stream header/length");
            if (data_count == 0 && stream_data !== 32'hFFF348C4)
                $fatal(1, "First FIFO chunk is not the generated MP3 header: %h", stream_data);
            data_count <= data_count + stream_len;
            stream_frames <= stream_frames + 1;
        end
    end

    task automatic pulse_irq;
        begin
            @(negedge clk); irq_flag=1; irq_n=0;
            repeat (3) @(negedge clk);
            irq_n=1;
        end
    endtask

    task automatic run_clip(input integer clip);
        begin
            data_count=0; started_play=0; end_notified=0; irq_flag=0; irq_n=1;
            @(negedge clk); clip_id=clip[1:0]; start=1;
            @(negedge clk); start=0;
            wait (started_play);
            pulse_irq(); // 初次 FIFO 满后的播放中断：续装剩余音频。
            wait (data_count == CLIP_BYTES);
            wait (dut.state == 6);
            pulse_irq(); // 所有音频字节已写入：发送 BC=01。
            wait (end_notified);
            wait (dut.state == 6);
            pulse_irq(); // BA bit5：芯片已发现 MP3 结尾，进入清理。
            @(posedge done);
            @(posedge clk); #1;
            if (busy || error || active_clip !== clip[1:0])
                $fatal(1, "Clip %0d completion/status mismatch", clip);
            if (data_count != CLIP_BYTES || regs[8'h33] !== 0 || regs[8'hBC] !== 0 || regs[8'h08] !== 0)
                $fatal(1, "Clip %0d length or cleanup mismatch count=%0d", clip, data_count);
            if (regs[8'h11] !== 8'h0B || regs[8'h19] !== 8'h0F ||
                regs[8'h1B] !== 8'h18 || regs[8'h1D] !== 8'h2C)
                $fatal(1, "24 MHz MP3 PLL mismatch");
            completed_clips = completed_clips + 1;
        end
    endtask

    initial begin
        for (integer i=0;i<256;i++) regs[i]=0;
        if (PROMPT_TOTAL_BYTES != CLIP_BYTES*4) $fatal(1, "ROM total length mismatch");
        if (dut22.mp3_pll !== 32'h0A0F182B) $fatal(1, "22 MHz candidate PLL mismatch");
        repeat (4) @(negedge clk); rst=0;
        for (integer clip=0;clip<4;clip++) run_clip(clip);

        // 播放启动后不再给中断，必须在限时内走错误清理并释放 busy。
        data_count=0; started_play=0; end_notified=0; irq_n=1;
        @(negedge clk); clip_id=2; start=1;
        @(negedge clk); start=0;
        wait (started_play);
        @(posedge error);
        @(posedge clk); #1;
        if (busy || regs[8'h33] !== 0 || regs[8'h29] !== 0 || regs[8'h02] !== 0)
            $fatal(1, "Playback timeout did not clean up MP3 mode");
        if (completed_clips != 4) $fatal(1, "Not all clips completed");
        $display("PASS: tb_ld3320_mp3 (4 clips x %0d bytes, FIFO full/refill, BC/BA end, cleanup, timeout, 22/24 MHz PLL)", CLIP_BYTES);
        $finish;
    end

    initial begin
        #5_000_000;
        $fatal(1, "MP3 test timeout state=%0d seq=%0d step=%0d position=%0d count=%0d",
               dut.state, dut.seq_id, dut.step, dut.position, data_count);
    end
endmodule
