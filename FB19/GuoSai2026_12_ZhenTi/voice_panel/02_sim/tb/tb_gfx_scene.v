`timescale 1ns / 1ps
// M8 P1 静态场景导出：gfx_test_scene -> gfx_list -> gfx_engine -> framebuffer
// 输出 gfx_scene.hex（1024 字节 GDDRAM），供离线转 PNG 与逐字节比对
module tb_gfx_scene;

    reg clk;
    reg rst_n;

    wire        gl_we;
    wire [6:0]  gl_waddr;
    wire [23:0] gl_wdata;
    wire        rl_we;
    wire [4:0]  rl_waddr;
    wire [26:0] rl_wdata;

    wire [6:0]  gl_raddr;
    wire [23:0] gl_rdata;
    wire [4:0]  rl_raddr;
    wire [26:0] rl_rdata;

    wire        gfx_refresh_req;
    wire        engine_busy;
    wire        refresh_done;
    wire        fb_we;
    wire [9:0]  fb_waddr;
    wire [7:0]  fb_wdata;
    wire [9:0]  fb_raddr_eng;
    wire [7:0]  fb_rdata_eng;
    wire        eng_sel;

    reg [7:0] frame_mem [0:1023];
    reg [7:0] prev_frame [0:1023];
    integer errors;
    integer ink;
    integer i;
    integer fd;
    integer busy_cycles;
    integer last_cycles;
    integer frame_cnt;

    always #10 clk = ~clk;

    gfx_list u_list (
        .clk         (clk),
        .glyph_we    (gl_we),
        .glyph_waddr (gl_waddr),
        .glyph_wdata (gl_wdata),
        .glyph_raddr (gl_raddr),
        .glyph_rdata (gl_rdata),
        .rect_we     (rl_we),
        .rect_waddr  (rl_waddr),
        .rect_wdata  (rl_wdata),
        .rect_raddr  (rl_raddr),
        .rect_rdata  (rl_rdata)
    );

    gfx_test_scene #(
        .CLK_HZ    (1_000_000),
        .PERIOD_MS (1)
    ) u_scene (
        .clk         (clk),
        .rst_n       (rst_n),
        .glyph_we    (gl_we),
        .glyph_waddr (gl_waddr),
        .glyph_wdata (gl_wdata),
        .rect_we     (rl_we),
        .rect_waddr  (rl_waddr),
        .rect_wdata  (rl_wdata),
        .refresh_req (gfx_refresh_req),
        .engine_busy (engine_busy)
    );

    gfx_engine u_engine (
        .clk          (clk),
        .rst_n        (rst_n),
        .refresh_req  (gfx_refresh_req),
        .engine_busy  (engine_busy),
        .refresh_done (refresh_done),
        .display_busy (1'b0),
        .gl_raddr     (gl_raddr),
        .gl_rdata     (gl_rdata),
        .rl_raddr     (rl_raddr),
        .rl_rdata     (rl_rdata),
        .fb_we        (fb_we),
        .fb_waddr     (fb_waddr),
        .fb_wdata     (fb_wdata),
        .fb_raddr     (fb_raddr_eng),
        .fb_rdata     (fb_rdata_eng),
        .eng_sel      (eng_sel)
    );

    framebuffer_128x64 u_fb (
        .clk       (clk),
        .we        (fb_we),
        .waddr     (fb_waddr),
        .wdata     (fb_wdata),
        .raddr     (10'd0),
        .rdata     (),
        .raddr_eng (fb_raddr_eng),
        .eng_sel   (eng_sel),
        .rdata_eng (fb_rdata_eng)
    );

    always @(posedge clk) begin
        if (fb_we) frame_mem[fb_waddr] <= fb_wdata;
    end

    always @(posedge clk) begin
        if (engine_busy) begin
            busy_cycles <= busy_cycles + 1;
        end
        if (refresh_done) begin
            last_cycles <= busy_cycles;
            busy_cycles <= 0;
        end
    end

    function integer count_ink;
        input dummy;
        integer n, j, b;
        begin
            n = 0;
            for (j = 0; j < 1024; j = j + 1) begin
                for (b = 0; b < 8; b = b + 1) begin
                    if (frame_mem[j][b]) n = n + 1;
                end
            end
            count_ink = n;
        end
    endfunction

    initial begin
        errors = 0;
        busy_cycles = 0;
        last_cycles = 0;
        frame_cnt = 0;
        clk = 1'b0;
        rst_n = 1'b0;
        for (i = 0; i < 1024; i = i + 1) begin
            frame_mem[i] = 8'h00;
            prev_frame[i] = 8'h00;
        end
        repeat (10) @(posedge clk);
        rst_n = 1'b1;

        // 第一帧
        wait (refresh_done);
        @(posedge clk);
        ink = count_ink(0);
        $display("INFO: scene1 ink=%0d refresh_cycles=%0d", ink, last_cycles);
        fd = $fopen("gfx_scene.hex", "w");
        for (i = 0; i < 1024; i = i + 1) begin
            $fdisplay(fd, "%02x", frame_mem[i]);
        end
        $fclose(fd);

        // 第二帧：确认重复刷新稳定
        for (i = 0; i < 1024; i = i + 1) begin
            prev_frame[i] = frame_mem[i];
        end
        wait (refresh_done);
        @(posedge clk);
        $display("INFO: scene2 ink=%0d refresh_cycles=%0d", count_ink(0), last_cycles);
        for (i = 0; i < 1024; i = i + 1) begin
            if (prev_frame[i] !== frame_mem[i]) begin
                $display("FAIL: frame unstable at %0d", i);
                errors = errors + 1;
            end
        end

        if (ink < 500) begin
            $display("FAIL: scene ink=%0d (<500)", ink);
            errors = errors + 1;
        end

        if (errors == 0) $display("SELFCHECK: PASS");
        else             $display("SELFCHECK: FAIL errors=%0d", errors);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("FAIL: timeout");
        $display("SELFCHECK: FAIL");
        $finish;
    end

endmodule
