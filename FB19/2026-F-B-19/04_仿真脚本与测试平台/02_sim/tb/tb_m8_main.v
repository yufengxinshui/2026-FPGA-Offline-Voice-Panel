`timescale 1ns / 1ps
// M8 P2 主页面自检：ui_status_screen -> gfx_list -> gfx_engine -> framebuffer
// 输出 main_scene1.hex / main_scene2.hex，供离线逐字节比对与 PNG 还原
module tb_m8_main;

    reg clk;
    reg rst_n;

    reg [1:0] scene;
    reg [1:0] light_level;
    reg [1:0] fan_level;
    reg       socket_on;
    reg       mute;
    reg [7:0] hour_bcd, min_bcd, sec_bcd;
    reg       lock_on;
    reg       wake_mode;
    reg       voice_mode;
    reg [7:0] last_cmd;

    wire        glyph_we;
    wire [6:0]  glyph_waddr;
    wire [23:0] glyph_wdata;
    wire        rect_we;
    wire [4:0]  rect_waddr;
    wire [26:0] rect_wdata;
    wire        refresh_req;

    wire        engine_busy;
    wire        refresh_done;
    wire        fb_we;
    wire [9:0]  fb_waddr;
    wire [7:0]  fb_wdata;
    wire [6:0]  gl_raddr;
    wire [23:0] gl_rdata;
    wire [4:0]  rl_raddr;
    wire [26:0] rl_rdata;
    wire [9:0]  fb_raddr_eng;
    wire [7:0]  fb_rdata_eng;
    wire        eng_sel;

    reg [7:0] frame_mem [0:1023];
    integer errors;
    integer ink1, ink2;
    integer i, fd;

    always #10 clk = ~clk;

    ui_status_screen u_main (
        .clk          (clk),
        .rst_n        (rst_n),
        .scene        (scene),
        .light_level  (light_level),
        .fan_level    (fan_level),
        .socket_on    (socket_on),
        .mute         (mute),
        .rtc_hour_bcd (hour_bcd),
        .rtc_min_bcd  (min_bcd),
        .rtc_sec_bcd  (sec_bcd),
        .lock_on      (lock_on),
        .wake_mode    (wake_mode),
        .voice_mode   (voice_mode),
        .voice_off    (1'b0),
        .last_voice_cmd(last_cmd),
        .glyph_we     (glyph_we),
        .glyph_waddr  (glyph_waddr),
        .glyph_wdata  (glyph_wdata),
        .rect_we      (rect_we),
        .rect_waddr   (rect_waddr),
        .rect_wdata   (rect_wdata),
        .refresh_req  (refresh_req),
        .render_busy  (engine_busy),
        .render_done  (refresh_done),
        .display_busy (1'b0)
    );

    gfx_list u_list (
        .clk         (clk),
        .glyph_we    (glyph_we),
        .glyph_waddr (glyph_waddr),
        .glyph_wdata (glyph_wdata),
        .glyph_raddr (gl_raddr),
        .glyph_rdata (gl_rdata),
        .rect_we     (rect_we),
        .rect_waddr  (rect_waddr),
        .rect_wdata  (rect_wdata),
        .rect_raddr  (rl_raddr),
        .rect_rdata  (rl_rdata)
    );

    gfx_engine u_engine (
        .clk          (clk),
        .rst_n        (rst_n),
        .refresh_req  (refresh_req),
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

    task dump_frame;
        input [1023:0] path;
        begin
            fd = $fopen(path, "w");
            for (i = 0; i < 1024; i = i + 1) begin
                $fdisplay(fd, "%02x", frame_mem[i]);
            end
            $fclose(fd);
        end
    endtask

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        errors = 0;
        ink1 = 0;
        ink2 = 0;
        // 场景 1：睡眠 / 中档 / 高速 / 连通 / 静音 / 12:34:56 / 无锁 / 待机
        scene = 2'd1; light_level = 2'd1; fan_level = 2'd2;
        socket_on = 1'b1; mute = 1'b1;
        hour_bcd = 8'h12; min_bcd = 8'h34; sec_bcd = 8'h56;
        lock_on = 1'b0; wake_mode = 1'b1; voice_mode = 1'b1; last_cmd = 8'h01;
        for (i = 0; i < 1024; i = i + 1) frame_mem[i] = 8'h00;

        repeat (10) @(posedge clk);
        rst_n = 1'b1;

        wait (refresh_done);
        @(posedge clk);
        ink1 = count_ink(0);
        $display("INFO: main scene1 ink=%0d", ink1);
        dump_frame("main_scene1.hex");

        // 场景 2：离家 / 亮档 / 低速 / 断开 / 响铃 / 07:08:09 / 有锁 / 已执行
        @(negedge clk);
        scene = 2'd2; light_level = 2'd2; fan_level = 2'd1;
        socket_on = 1'b0; mute = 1'b0;
        hour_bcd = 8'h07; min_bcd = 8'h08; sec_bcd = 8'h09;
        lock_on = 1'b1; wake_mode = 1'b0; voice_mode = 1'b0; last_cmd = 8'h05;

        wait (refresh_done);
        @(posedge clk);
        ink2 = count_ink(0);
        $display("INFO: main scene2 ink=%0d", ink2);
        dump_frame("main_scene2.hex");

        if (ink1 < 400 || ink2 < 400) begin
            $display("FAIL: ink too low (%0d/%0d)", ink1, ink2);
            errors = errors + 1;
        end
        if (ink1 == ink2) begin
            $display("FAIL: two scenes identical");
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
