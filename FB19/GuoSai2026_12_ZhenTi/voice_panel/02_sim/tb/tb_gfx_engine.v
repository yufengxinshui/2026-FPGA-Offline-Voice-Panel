`timescale 1ns / 1ps
// M8 P1 引擎自检：清零 / 矩形 / 12x12 / 20x20 / 32x32 / 叠加 / display_busy 互锁
module tb_gfx_engine;

    reg clk;
    reg rst_n;
    reg refresh_req;
    reg display_busy;

    wire        engine_busy;
    wire        refresh_done;
    wire        fb_we;
    wire [9:0]  fb_waddr;
    wire [7:0]  fb_wdata;
    wire [9:0]  fb_raddr;
    wire [7:0]  fb_rdata;
    wire [9:0]  fb_raddr_eng;
    wire [7:0]  fb_rdata_eng;
    wire        eng_sel;

    wire [6:0]  gl_raddr;
    wire [23:0] gl_rdata;
    wire [4:0]  rl_raddr;
    wire [26:0] rl_rdata;

    reg         gl_we;
    reg  [6:0]  gl_waddr;
    reg  [23:0] gl_wdata;
    reg         rl_we;
    reg  [4:0]  rl_waddr;
    reg  [26:0] rl_wdata;

    reg [7:0] shadow [0:1023];
    integer errors;
    integer ink;
    integer i;
    integer cycles;
    integer busy_violation;

    always #10 clk = ~clk;   // 50MHz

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

    gfx_engine u_engine (
        .clk          (clk),
        .rst_n        (rst_n),
        .refresh_req  (refresh_req),
        .engine_busy  (engine_busy),
        .refresh_done (refresh_done),
        .display_busy (display_busy),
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
        .raddr     (fb_raddr),
        .rdata     (fb_rdata),
        .raddr_eng (fb_raddr_eng),
        .eng_sel   (eng_sel),
        .rdata_eng (fb_rdata_eng)
    );

    assign fb_raddr = 10'd0;

    always @(posedge clk) begin
        if (fb_we) begin
            shadow[fb_waddr] <= fb_wdata;
        end
    end

    // 统计当前帧墨迹
    function integer count_ink;
        input dummy;
        integer n, j, b;
        begin
            n = 0;
            for (j = 0; j < 1024; j = j + 1) begin
                for (b = 0; b < 8; b = b + 1) begin
                    if (shadow[j][b]) n = n + 1;
                end
            end
            count_ink = n;
        end
    endfunction

    task write_glyph;
        input [6:0] idx;
        input [23:0] data;
        begin
            @(negedge clk);
            gl_we    = 1'b1;
            gl_waddr = idx;
            gl_wdata = data;
            @(negedge clk);
            gl_we    = 1'b0;
        end
    endtask

    task write_rect;
        input [4:0] idx;
        input [26:0] data;
        begin
            @(negedge clk);
            rl_we    = 1'b1;
            rl_waddr = idx;
            rl_wdata = data;
            @(negedge clk);
            rl_we    = 1'b0;
        end
    endtask

    task clear_list;
        begin
            write_glyph(7'd0, {1'b1, 7'd0, 6'd0, 3'd7, 7'd0});   // 空字形，last=1
            write_rect (5'd0, {1'b1, 7'd0, 6'd0, 7'd0, 6'd0});   // 空矩形，last=1
        end
    endtask

    task do_refresh;
        begin
            @(negedge clk);
            refresh_req = 1'b1;
            @(negedge clk);
            refresh_req = 1'b0;
            wait (refresh_done);
            @(posedge clk);
        end
    endtask

    task check_eq;
        input [9:0] addr;
        input [7:0] exp;
        input [255:0] name;
        begin
            if (shadow[addr] !== exp) begin
                $display("FAIL: %0s addr=%0d act=%02X exp=%02X", name, addr, shadow[addr], exp);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        refresh_req = 1'b0;
        display_busy = 1'b0;
        gl_we = 1'b0; gl_waddr = 7'd0; gl_wdata = 24'd0;
        rl_we = 1'b0; rl_waddr = 5'd0; rl_wdata = 27'd0;
        errors = 0;
        cycles = 0;
        busy_violation = 0;

        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        // ---- 用例 1：清零 ----
        clear_list();
        do_refresh();
        ink = count_ink(0);
        if (ink != 0) begin
            $display("FAIL: clear ink=%0d", ink);
            errors = errors + 1;
        end else begin
            $display("INFO: clear PASS");
        end

        // ---- 用例 2：水平 + 竖直矩形 ----
        write_glyph(7'd0, {1'b1, 7'd0, 6'd0, 3'd7, 7'd0});
        write_rect(5'd0, {1'b0, 7'd0, 6'd0, 7'd127, 6'd2});
        write_rect(5'd1, {1'b1, 7'd126, 6'd0, 7'd2, 6'd63});
        do_refresh();
        check_eq(10'd0,   8'h03, "rect top-left");
        check_eq(10'd100, 8'h03, "rect top");
        check_eq(10'd126, 8'hFF, "rect right p0");
        check_eq(10'd127, 8'hFF, "rect right p0b");
        check_eq(10'd1022, 8'h7F, "rect right p7");
        $display("INFO: rect ink=%0d", count_ink(0));

        // ---- 用例 3：12x12 字形 ----
        write_rect(5'd0, {1'b1, 7'd0, 6'd0, 7'd0, 6'd0});
        write_glyph(7'd0, {1'b1, 7'd0, 6'd0, 3'd2, 7'h12});   // 睡 x=0 y=0
        do_refresh();
        ink = count_ink(0);
        if (ink < 40) begin
            $display("FAIL: 12x12 ink=%0d", ink);
            errors = errors + 1;
        end
        if (shadow[0][1] !== 1'b1 || shadow[8][1] !== 1'b1) begin
            $display("FAIL: 12x12 pixel row1");
            errors = errors + 1;
        end
        $display("INFO: 12x12 ink=%0d", ink);

        // ---- 用例 4：20x20 图标 ----
        write_glyph(7'd0, {1'b1, 7'd1, 6'd0, 3'd4, 7'd0});      // 灯泡
        do_refresh();
        ink = count_ink(0);
        if (ink < 40) begin
            $display("FAIL: 20x20 ink=%0d", ink);
            errors = errors + 1;
        end
        $display("INFO: 20x20 ink=%0d", ink);

        // ---- 用例 5：32x32 数字 8 ----
        write_glyph(7'd0, {1'b1, 7'd0, 6'd0, 3'd5, 7'd8});
        do_refresh();
        ink = count_ink(0);
        if (ink < 100) begin
            $display("FAIL: 32x32 ink=%0d", ink);
            errors = errors + 1;
        end
        if (shadow[6][2] !== 1'b1) begin
            $display("FAIL: 32x32 top bar pixel");
            errors = errors + 1;
        end
        $display("INFO: 32x32 ink=%0d", ink);

        // ---- 用例 6：矩形 + 字形叠加 ----
        write_glyph(7'd0, {1'b1, 7'd4, 6'd2, 3'd2, 7'h12});   // 睡 x=4 y=2
        write_rect(5'd0, {1'b1, 7'd0, 6'd0, 7'd8, 6'd8});       // 块 x=0..7 y=0..7
        do_refresh();
        if (shadow[0][3] !== 1'b1) begin                         // 矩形内
            $display("FAIL: overlay rect pixel");
            errors = errors + 1;
        end
        if (shadow[12][3] !== 1'b1) begin                        // 字形越出矩形
            $display("FAIL: overlay glyph outside pixel");
            errors = errors + 1;
        end
        $display("INFO: overlay ink=%0d", ink);

        // ---- 用例 7：display_busy 互锁 ----
        clear_list();
        @(negedge clk);
        display_busy = 1'b1;
        refresh_req  = 1'b1;
        repeat (80) @(posedge clk);
        if (engine_busy !== 1'b0) begin
            $display("FAIL: engine started during display_busy");
            errors = errors + 1;
        end
        if (busy_violation != 0) begin
            $display("FAIL: fb_we during display_busy count=%0d", busy_violation);
            errors = errors + 1;
        end
        @(negedge clk);
        display_busy = 1'b0;        // 释放后应启动（refresh_req 保持高）
        wait (engine_busy);
        @(negedge clk);
        refresh_req  = 1'b0;
        cycles = 0;
        while (!refresh_done && cycles < 100000) begin
            @(posedge clk);
            cycles = cycles + 1;
        end
        if (!refresh_done) begin
            $display("FAIL: engine did not complete after busy release");
            errors = errors + 1;
        end else begin
            $display("INFO: interlock PASS, refresh cycles=%0d", cycles);
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS");
        end else begin
            $display("SELFCHECK: FAIL errors=%0d", errors);
        end
        $finish;
    end

    // 互锁检查：display_busy 期间不得写帧缓冲
    always @(posedge clk) begin
        if (rst_n && fb_we && display_busy) begin
            busy_violation <= busy_violation + 1;
        end
    end

    initial begin
        #5_000_000;
        $display("FAIL: timeout state=%0d gidx=%0d gpage=%0d gpage_end=%0d gcol=%0d grow_k=%0d glast=%b",
                 u_engine.state, u_engine.gidx, u_engine.gpage, u_engine.gpage_end,
                 u_engine.gcol, u_engine.grow_k, u_engine.glast);
        $display("SELFCHECK: FAIL");
        $finish;
    end

endmodule
