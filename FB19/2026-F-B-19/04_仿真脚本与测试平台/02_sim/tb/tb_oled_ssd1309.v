`timescale 1ns / 1ps
// OLED 链路自检（M8 P4 重写）：UI 显示列表 -> gfx_engine -> 帧缓冲 -> SSD1309 4 线 SPI -> 器件模型
// 覆盖：
//   1. 24 条初始化命令序列、显示开
//   2. 首帧 1024 字节完整上传（初始化期间到达的帧请求不丢失）
//   3. 器件模型 GDDRAM 与帧缓冲 1024 字节逐字节一致
//   4. 主页面时间/场景字形列表坐标与编码正确
//   5. 灯/场景/风扇/插座/静音/时间变化后整屏更新且逐字节正确
module tb_oled_ssd1309;

    reg clk;
    reg rst_n;

    reg  [1:0] scene;
    reg  [1:0] light_level;
    reg  [1:0] fan_level;
    reg        socket_on;
    reg        mute;
    reg  [7:0] hour_bcd;
    reg  [7:0] min_bcd;
    reg  [7:0] sec_bcd;
    reg        lock_on;
    reg        wake_mode;
    reg  [7:0] last_cmd;

    wire        glyph_we;
    wire [6:0]  glyph_waddr;
    wire [23:0] glyph_wdata;
    wire        rect_we;
    wire [4:0]  rect_waddr;
    wire [26:0] rect_wdata;
    wire        refresh_req;

    wire        engine_busy;
    wire        refresh_done;

    wire [6:0]  gl_raddr;
    wire [23:0] gl_rdata;
    wire [4:0]  rl_raddr;
    wire [26:0] rl_rdata;

    wire        fb_we;
    wire [9:0]  fb_waddr;
    wire [7:0]  fb_wdata;
    wire [9:0]  fb_raddr_eng;
    wire [7:0]  fb_rdata_eng;
    wire        eng_sel;

    wire [9:0]  fb_raddr;
    wire [7:0]  fb_rdata;

    wire        frame_busy;
    wire        frame_done;
    wire        init_done;
    wire        oled_cs_n;
    wire        oled_sclk;
    wire        oled_sdin;
    wire        oled_dc;
    wire        oled_res_n;

    wire        display_on;

    reg [7:0] frame_mem [0:1023];

    integer errors;
    integer checks;
    integer i;
    integer t;
    integer data_before;

    always #10 clk = ~clk;   // 50MHz

    ui_status_screen u_ui (
        .clk            (clk),
        .rst_n          (rst_n),
        .scene          (scene),
        .light_level    (light_level),
        .fan_level      (fan_level),
        .socket_on      (socket_on),
        .mute           (mute),
        .rtc_hour_bcd   (hour_bcd),
        .rtc_min_bcd    (min_bcd),
        .rtc_sec_bcd    (sec_bcd),
        .lock_on        (lock_on),
        .wake_mode      (wake_mode),
        .voice_mode     (1'b1),
        .voice_off      (1'b0),
        .last_voice_cmd (last_cmd),
        .glyph_we       (glyph_we),
        .glyph_waddr    (glyph_waddr),
        .glyph_wdata    (glyph_wdata),
        .rect_we        (rect_we),
        .rect_waddr     (rect_waddr),
        .rect_wdata     (rect_wdata),
        .refresh_req    (refresh_req),
        .render_busy    (engine_busy),
        .render_done    (refresh_done),
        .display_busy   (frame_busy)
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
        .display_busy (frame_busy),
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

    oled_ssd1309_spi #(
        .CLK_HZ   (50_000_000),
        .CLK_DIV  (8),
        .RESET_MS (1)
    ) u_oled (
        .clk        (clk),
        .rst_n      (rst_n),
        .frame_req  (refresh_done),
        .frame_busy (frame_busy),
        .frame_done (frame_done),
        .fb_addr    (fb_raddr),
        .fb_data    (fb_rdata),
        .oled_cs_n  (oled_cs_n),
        .oled_sclk  (oled_sclk),
        .oled_sdin  (oled_sdin),
        .oled_dc    (oled_dc),
        .oled_res_n (oled_res_n),
        .init_done  (init_done)
    );

    model_ssd1309 u_model (
        .cs_n       (oled_cs_n),
        .sclk       (oled_sclk),
        .sdin       (oled_sdin),
        .dc         (oled_dc),
        .res_n      (oled_res_n),
        .display_on (display_on)
    );

    // 帧缓冲写镜像
    always @(posedge clk) begin
        if (fb_we) frame_mem[fb_waddr] <= fb_wdata;
    end

    // 与 ui_status_screen 一致的 5x7 编码
    localparam [6:0] C0  = 7'h01;
    localparam [6:0] COL = 7'h0B;

    task check_model_frame;
        input integer tag;
        integer k;
        begin
            checks = checks + 1;
            for (k = 0; k < 1024; k = k + 1) begin
                if (u_model.mem[k] !== frame_mem[k]) begin
                    errors = errors + 1;
                    checks = checks + 1;
                    $display("ERROR tag=%0d model/fb mismatch addr=%0d model=%02X fb=%02X",
                             tag, k, u_model.mem[k], frame_mem[k]);
                end
            end
        end
    endtask

    task check_glyph;
        input [4:0] idx;
        input [6:0] exp_x;
        input [5:0] exp_y;
        input [2:0] exp_size;
        input [6:0] exp_code;
        reg [23:0] it;
        begin
            checks = checks + 1;
            it = u_list.glyphs[idx];
            if ((it[22:16] !== exp_x) || (it[15:10] !== exp_y) ||
                (it[9:7] !== exp_size) || (it[6:0] !== exp_code)) begin
                errors = errors + 1;
                $display("ERROR glyph[%0d]=%06X exp x=%0d y=%0d size=%0d code=%02X",
                         idx, it, exp_x, exp_y, exp_size, exp_code);
            end
        end
    endtask

    task wait_init_done;
        begin
            t = 0;
            while (!init_done && t < 500000) begin
                @(negedge clk);
                t = t + 1;
            end
            checks = checks + 1;
            if (!init_done) begin
                errors = errors + 1;
                $display("ERROR timeout waiting init_done");
            end
        end
    endtask

    task wait_next_frame;
        begin
            t = 0;
            @(negedge clk);
            while (!frame_done && t < 5000000) begin
                @(negedge clk);
                t = t + 1;
            end
            checks = checks + 1;
            if (!frame_done) begin
                errors = errors + 1;
                $display("ERROR timeout waiting frame_done (engine_busy=%b frame_busy=%b)",
                         engine_busy, frame_busy);
            end
            repeat (10) @(negedge clk);
        end
    endtask

    task check_init_cmds;
        begin
            checks = checks + 1;
            if (u_model.cmd_count < 24) begin
                errors = errors + 1;
                $display("ERROR init command count = %0d, exp >= 24", u_model.cmd_count);
            end else begin
                if ((u_model.cmd_log[0]  !== 8'hAE) || (u_model.cmd_log[1]  !== 8'hD5) ||
                    (u_model.cmd_log[2]  !== 8'h80) || (u_model.cmd_log[3]  !== 8'hA8) ||
                    (u_model.cmd_log[4]  !== 8'h3F) || (u_model.cmd_log[5]  !== 8'hD3) ||
                    (u_model.cmd_log[6]  !== 8'h00) || (u_model.cmd_log[7]  !== 8'h40) ||
                    (u_model.cmd_log[8]  !== 8'hA1) || (u_model.cmd_log[9]  !== 8'hC8) ||
                    (u_model.cmd_log[10] !== 8'hDA) || (u_model.cmd_log[11] !== 8'h12) ||
                    (u_model.cmd_log[12] !== 8'h81) || (u_model.cmd_log[13] !== 8'hCF) ||
                    (u_model.cmd_log[14] !== 8'hD9) || (u_model.cmd_log[15] !== 8'hF1) ||
                    (u_model.cmd_log[16] !== 8'hDB) || (u_model.cmd_log[17] !== 8'h34) ||
                    (u_model.cmd_log[18] !== 8'h20) || (u_model.cmd_log[19] !== 8'h00) ||
                    (u_model.cmd_log[20] !== 8'h2E) || (u_model.cmd_log[21] !== 8'hA4) ||
                    (u_model.cmd_log[22] !== 8'hA6) || (u_model.cmd_log[23] !== 8'hAF)) begin
                    errors = errors + 1;
                    $display("ERROR init command sequence mismatch");
                end
            end
        end
    endtask

    initial begin
        clk        = 1'b0;
        rst_n      = 1'b0;
        scene      = 2'd0;
        light_level= 2'd1;
        fan_level  = 2'd1;
        socket_on  = 1'b0;
        mute       = 1'b0;
        hour_bcd   = 8'h12;
        min_bcd    = 8'h34;
        sec_bcd    = 8'h56;
        lock_on    = 1'b0;
        wake_mode  = 1'b0;
        last_cmd   = 8'h01;
        errors     = 0;
        checks     = 0;
        for (i = 0; i < 1024; i = i + 1) frame_mem[i] = 8'h00;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;

        wait_init_done();

        checks = checks + 1;
        if (!display_on) begin
            errors = errors + 1;
            $display("ERROR display not on after init");
        end

        check_init_cmds();

        // 首帧（初始化期间由 pending 锁存，不丢失）
        wait_next_frame();
        checks = checks + 1;
        if (u_model.data_count !== 1024) begin
            errors = errors + 1;
            $display("ERROR first frame data bytes = %0d, exp 1024", u_model.data_count);
        end
        check_model_frame(1);

        // 主页面字形列表：时间数字/冒号、场景文字
        check_glyph(5'd0,  7'd3,   6'd2,  3'd0, C0 + 7'd1);   // 时十位 1
        check_glyph(5'd1,  7'd9,   6'd2,  3'd0, C0 + 7'd2);   // 时个位 2
        check_glyph(5'd2,  7'd15,  6'd2,  3'd0, COL);         // 冒号
        check_glyph(5'd3,  7'd17,  6'd2,  3'd0, C0 + 7'd3);   // 分十位 3
        check_glyph(5'd4,  7'd23,  6'd2,  3'd0, C0 + 7'd4);   // 分个位 4
        check_glyph(5'd5,  7'd29,  6'd2,  3'd0, COL);         // 冒号
        check_glyph(5'd6,  7'd31,  6'd2,  3'd0, C0 + 7'd5);   // 秒十位 5
        check_glyph(5'd7,  7'd37,  6'd2,  3'd0, C0 + 7'd6);   // 秒个位 6
        // 场景「普通」x=102/114（普通 0x10/0x11）
        check_glyph(5'd8,  7'd102, 6'd0,  3'd2, 7'h10);
        check_glyph(5'd9,  7'd114, 6'd0,  3'd2, 7'h11);

        // 变化：灯亮、风扇停、插座通、静音、场景睡眠、时间 23:59:59
        @(negedge clk);
        data_before = u_model.data_count;
        light_level = 2'd2;
        fan_level   = 2'd0;
        socket_on   = 1'b1;
        mute        = 1'b1;
        scene       = 2'd1;
        hour_bcd    = 8'h23;
        min_bcd     = 8'h59;
        sec_bcd     = 8'h59;
        wait_next_frame();

        checks = checks + 1;
        if ((u_model.data_count - data_before) !== 1024) begin
            errors = errors + 1;
            $display("ERROR second frame data bytes = %0d, exp 1024", u_model.data_count - data_before);
        end
        check_model_frame(2);

        check_glyph(5'd0,  7'd3,   6'd2,  3'd0, C0 + 7'd2);   // 2
        check_glyph(5'd1,  7'd9,   6'd2,  3'd0, C0 + 7'd3);   // 3
        check_glyph(5'd6,  7'd31,  6'd2,  3'd0, C0 + 7'd5);   // 5
        check_glyph(5'd7,  7'd37,  6'd2,  3'd0, C0 + 7'd9);   // 9
        check_glyph(5'd8,  7'd102, 6'd0,  3'd2, 7'h12);       // 睡
        check_glyph(5'd9,  7'd114, 6'd0,  3'd2, 7'h13);       // 眠

        // 第三帧：仅时间变化
        @(negedge clk);
        data_before = u_model.data_count;
        hour_bcd = 8'h07;
        min_bcd  = 8'h08;
        sec_bcd  = 8'h09;
        wait_next_frame();
        checks = checks + 1;
        if ((u_model.data_count - data_before) !== 1024) begin
            errors = errors + 1;
            $display("ERROR third frame data bytes = %0d, exp 1024", u_model.data_count - data_before);
        end
        check_model_frame(3);
        check_glyph(5'd0,  7'd3,   6'd2,  3'd0, C0 + 7'd0);   // 0
        check_glyph(5'd1,  7'd9,   6'd2,  3'd0, C0 + 7'd7);   // 7

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #300_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
