`timescale 1ns / 1ps
// M8 P3 自检：ui_ctrl（主/消息双列表）+ gfx_list + gfx_engine + framebuffer
// 覆盖：P1~P9 逐页列表条目/坐标、P3 选中与动作词、P4 倒计时、P5 进度条、
//       2s 临时页回主页面、主页面无重绘循环；每页导出帧与显示列表供离线逐字节比对
module tb_m8_p3;

    localparam integer CLK_HZ = 1_000_000;

    reg clk;
    reg rst_n;
    wire tick_1ms;

    reg        ui_msg_valid;
    reg [3:0]  ui_msg;
    reg [1:0]  manual_kind;
    reg        activity;
    reg [7:0]  last_voice_cmd;
    reg        silent_active;
    reg [3:0]  silent_sec;
    reg        confirm_pending;
    reg [2:0]  confirm_sel;
    reg        confirm_kind;
    reg        scene_busy;
    reg        scene_start;
    reg        scene_done;
    reg [3:0]  lock_status;
    reg [1:0]  scene;
    reg [1:0]  light_level;
    reg [1:0]  fan_level;
    reg        socket_on;
    reg        mute;
    reg [7:0]  rtc_hour_bcd;
    reg [7:0]  rtc_min_bcd;
    reg [7:0]  rtc_sec_bcd;
    reg        rtc_settings_active;
    reg        rtc_edit_enable;
    reg [7:0]  rtc_edit_hour;
    reg [7:0]  rtc_edit_min;
    reg [7:0]  rtc_edit_sec;
    reg [1:0]  rtc_edit_scene;
    reg        rtc_cal_active;
    reg [7:0]  rtc_cal_hour;
    reg [7:0]  rtc_cal_min;
    reg [7:0]  rtc_cal_sec;
    reg        display_busy;

    wire [4:0] screen_id;
    wire       main_active;

    wire        m_glyph_we;
    wire [6:0]  m_glyph_waddr;
    wire [23:0] m_glyph_wdata;
    wire        m_rect_we;
    wire [4:0]  m_rect_waddr;
    wire [26:0] m_rect_wdata;
    wire        m_refresh_req;

    wire        q_glyph_we;
    wire [6:0]  q_glyph_waddr;
    wire [23:0] q_glyph_wdata;
    wire        q_rect_we;
    wire [4:0]  q_rect_waddr;
    wire [26:0] q_rect_wdata;
    wire        q_refresh_req;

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

    wire engine_busy;
    wire refresh_done;
    wire refresh_req;
    wire fb_we;
    wire [9:0] fb_waddr;
    wire [7:0] fb_wdata;
    wire [9:0] fb_raddr_eng;
    wire [7:0] fb_rdata_eng;
    wire eng_sel;

    reg [23:0] cap_gl [0:95];
    reg [26:0] cap_rl [0:23];
    reg [7:0]  frame_mem [0:1023];

    integer checks;
    integer fails;
    integer render_cnt;
    integer fd;
    integer i;

    always #500 clk = ~clk;   // 1 MHz

    assign gl_we    = main_active ? m_glyph_we    : q_glyph_we;
    assign gl_waddr = main_active ? m_glyph_waddr : q_glyph_waddr;
    assign gl_wdata = main_active ? m_glyph_wdata : q_glyph_wdata;
    assign rl_we    = main_active ? m_rect_we     : q_rect_we;
    assign rl_waddr = main_active ? m_rect_waddr  : q_rect_waddr;
    assign rl_wdata = main_active ? m_rect_wdata  : q_rect_wdata;
    assign refresh_req = main_active ? m_refresh_req : q_refresh_req;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    ui_ctrl #(
        .IDLE_MS       (200),
        .MSG_MS        (1500),
        .SCENE_HOLD_MS (50)
    ) u_ui (
        .clk              (clk),
        .rst_n            (rst_n),
        .tick_1ms         (tick_1ms),
        .ui_msg_valid     (ui_msg_valid),
        .ui_msg           (ui_msg),
        .manual_kind      (manual_kind),
        .activity         (activity),
        .last_voice_cmd   (last_voice_cmd),
        .silent_active    (silent_active),
        .silent_sec       (silent_sec),
        .confirm_pending  (confirm_pending),
        .confirm_sel      (confirm_sel),
        .confirm_kind     (confirm_kind),
        .scene_busy       (scene_busy),
        .scene_start      (scene_start),
        .scene_done       (scene_done),
        .lock_status      (lock_status),
        .wake_mode        (1'b0),
        .voice_mode       (1'b1),
        .voice_off        (1'b0),
        .voice_state      (4'd0),
        .voice_event      (1'b0),
        .scene            (scene),
        .light_level      (light_level),
        .fan_level        (fan_level),
        .socket_on        (socket_on),
        .mute             (mute),
        .rtc_hour_bcd     (rtc_hour_bcd),
        .rtc_min_bcd      (rtc_min_bcd),
        .rtc_sec_bcd      (rtc_sec_bcd),
        .rtc_settings_active (rtc_settings_active),
        .rtc_edit_enable     (rtc_edit_enable),
        .rtc_edit_hour       (rtc_edit_hour),
        .rtc_edit_min        (rtc_edit_min),
        .rtc_edit_sec        (rtc_edit_sec),
        .rtc_edit_scene      (rtc_edit_scene),
        .rtc_cal_active      (rtc_cal_active),
        .rtc_cal_hour        (rtc_cal_hour),
        .rtc_cal_min         (rtc_cal_min),
        .rtc_cal_sec         (rtc_cal_sec),
        .render_busy      (engine_busy),
        .render_done      (refresh_done),
        .display_busy     (display_busy),
        .screen_id        (screen_id),
        .main_active      (main_active),
        .main_glyph_we    (m_glyph_we),
        .main_glyph_waddr (m_glyph_waddr),
        .main_glyph_wdata (m_glyph_wdata),
        .main_rect_we     (m_rect_we),
        .main_rect_waddr  (m_rect_waddr),
        .main_rect_wdata  (m_rect_wdata),
        .main_refresh_req (m_refresh_req),
        .msg_glyph_we     (q_glyph_we),
        .msg_glyph_waddr  (q_glyph_waddr),
        .msg_glyph_wdata  (q_glyph_wdata),
        .msg_rect_we      (q_rect_we),
        .msg_rect_waddr   (q_rect_waddr),
        .msg_rect_wdata   (q_rect_wdata),
        .msg_refresh_req  (q_refresh_req)
    );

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
        .raddr     (10'd0),
        .rdata     (),
        .raddr_eng (fb_raddr_eng),
        .eng_sel   (eng_sel),
        .rdata_eng (fb_rdata_eng)
    );

    always @(posedge clk) begin
        if (gl_we) cap_gl[gl_waddr] <= gl_wdata;
        if (rl_we) cap_rl[rl_waddr] <= rl_wdata;
        if (fb_we) frame_mem[fb_waddr] <= fb_wdata;
    end

    always @(posedge clk) begin
        if (refresh_done) render_cnt <= render_cnt + 1;
    end

    // ---------------- 检查工具 ----------------
    task chk;
        input cond;
        input integer id;
        begin
            checks = checks + 1;
            if (!cond) begin
                fails = fails + 1;
                $display("FAIL[%0d] t=%0t", id, $time);
            end else begin
                $display("PASS[%0d]", id);
            end
        end
    endtask

    task chk_glyph;
        input [6:0] x;
        input [5:0] y;
        input [2:0] sz;
        input [6:0] code;
        input integer id;
        integer k;
        reg found;
        reg stop;
        begin
            found = 1'b0;
            stop  = 1'b0;
            k     = 0;
            while ((k < 96) && !stop) begin
                if (cap_gl[k][22:0] == {x, y, sz, code}) found = 1'b1;
                if (cap_gl[k][23]) stop = 1'b1;
                else k = k + 1;
            end
            chk(found, id);
            if (!found) $display("  missing glyph x=%0d y=%0d s=%0d c=%02x", x, y, sz, code);
        end
    endtask

    task chk_rect;
        input [6:0] x;
        input [5:0] y;
        input [6:0] w;
        input [5:0] h;
        input integer id;
        integer k;
        reg found;
        reg stop;
        begin
            found = 1'b0;
            stop  = 1'b0;
            k     = 0;
            while ((k < 24) && !stop) begin
                if (cap_rl[k][25:0] == {x, y, w, h}) found = 1'b1;
                if (cap_rl[k][26]) stop = 1'b1;
                else k = k + 1;
            end
            chk(found, id);
            if (!found) $display("  missing rect x=%0d y=%0d w=%0d h=%0d", x, y, w, h);
        end
    endtask

    task chk_prog_ge;
        input [6:0] minw;
        input integer id;
        integer k;
        reg found;
        reg stop;
        begin
            found = 1'b0;
            stop  = 1'b0;
            k     = 0;
            while ((k < 24) && !stop) begin
                if (cap_rl[k][25:19] == 7'd11 && cap_rl[k][18:13] == 6'd58 &&
                    cap_rl[k][5:0] == 6'd2 && cap_rl[k][12:6] >= minw) found = 1'b1;
                if (cap_rl[k][26]) stop = 1'b1;
                else k = k + 1;
            end
            chk(found, id);
            if (!found) $display("  progress rect width < %0d", minw);
        end
    endtask

    task chk_glyph_cnt;
        input integer n;
        input integer id;
        integer k;
        reg ok;
        reg stop;
        begin
            ok   = 1'b0;
            stop = 1'b0;
            k    = 0;
            while ((k < 96) && !stop) begin
                if (cap_gl[k][23]) begin
                    stop = 1'b1;
                    if (k == n - 1) ok = 1'b1;
                end else begin
                    k = k + 1;
                end
            end
            chk(ok, id);
            if (!ok) $display("  glyph count mismatch (expect %0d)", n);
        end
    endtask

    task chk_rect_cnt;
        input integer n;
        input integer id;
        integer k;
        reg ok;
        reg stop;
        begin
            ok   = 1'b0;
            stop = 1'b0;
            k    = 0;
            while ((k < 24) && !stop) begin
                if (cap_rl[k][26]) begin
                    stop = 1'b1;
                    if (k == n - 1) ok = 1'b1;
                end else begin
                    k = k + 1;
                end
            end
            chk(ok, id);
            if (!ok) $display("  rect count mismatch (expect %0d)", n);
        end
    endtask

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
            for (i = 0; i < 1024; i = i + 1) $fdisplay(fd, "%02x", frame_mem[i]);
            $fclose(fd);
        end
    endtask

    task dump_glyphs;
        input [1023:0] path;
        begin
            fd = $fopen(path, "w");
            for (i = 0; i < 96; i = i + 1) $fdisplay(fd, "%06x", cap_gl[i]);
            $fclose(fd);
        end
    endtask

    task dump_rects;
        input [1023:0] path;
        begin
            fd = $fopen(path, "w");
            for (i = 0; i < 24; i = i + 1) $fdisplay(fd, "%07x", cap_rl[i]);
            $fclose(fd);
        end
    endtask

    task wait_ms;
        input integer n;
        integer j;
        begin
            for (j = 0; j < n * (CLK_HZ / 1000); j = j + 1) @(negedge clk);
        end
    endtask

    task wait_screen;
        input [4:0] id;
        integer t;
        begin
            t = 0;
            while ((screen_id != id) && (t < 2000000)) begin
                @(negedge clk);
                t = t + 1;
            end
            chk(screen_id == id, 900 + id);
        end
    endtask

    task wait_render;
        integer c0, t;
        begin
            c0 = render_cnt;
            t  = 0;
            while ((render_cnt == c0) && (t < 400000)) begin
                @(negedge clk);
                t = t + 1;
            end
            @(negedge clk);
        end
    endtask

    task pulse_msg;
        input [3:0] code;
        begin
            @(negedge clk);
            ui_msg = code;
            ui_msg_valid = 1'b1;
            @(negedge clk);
            ui_msg_valid = 1'b0;
            @(negedge clk);
        end
    endtask

    task back_main;
        begin
            wait_screen(4'd0);
            wait_ms(8);            // 等主页面重绘完成
        end
    endtask

    initial clk = 1'b0;

    initial begin
        rst_n = 1'b0;
        ui_msg_valid = 1'b0;
        ui_msg = 4'd0;
        manual_kind = 2'd0;
        activity = 1'b0;
        last_voice_cmd = 8'h05;
        silent_active = 1'b0;
        silent_sec = 3'd5;
        confirm_pending = 1'b0;
        confirm_sel = 3'd2;
        confirm_kind = 1'b1;
        scene_busy = 1'b0;
        scene_start = 1'b0;
        scene_done = 1'b0;
        lock_status = 4'd0;
        scene = 2'd1;
        light_level = 2'd1;
        fan_level = 2'd2;
        socket_on = 1'b1;
        mute = 1'b0;
        rtc_hour_bcd = 8'h12;
        rtc_min_bcd  = 8'h34;
        rtc_sec_bcd  = 8'h56;
        rtc_settings_active = 1'b0;
        rtc_edit_enable = 1'b0;
        rtc_edit_hour = 8'd0;
        rtc_edit_min = 8'd0;
        rtc_edit_sec = 8'd0;
        rtc_edit_scene = 2'd0;
        rtc_cal_active = 1'b0;
        rtc_cal_hour = 8'd0;
        rtc_cal_min = 8'd0;
        rtc_cal_sec = 8'd0;
        display_busy = 1'b0;

        checks = 0;
        fails  = 0;
        render_cnt = 0;
        for (i = 0; i < 96; i = i + 1) cap_gl[i] = 24'd0;
        for (i = 0; i < 24; i = i + 1) cap_rl[i] = 27'd0;
        for (i = 0; i < 1024; i = i + 1) frame_mem[i] = 8'h00;

        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        wait_screen(4'd0);
        wait_render;
        chk_glyph_cnt(33, 1);
        chk_rect_cnt(3, 2);

        // ---------------- P1 手动模式（v15，64x64 单设备页） ----------------
        manual_kind = 2'd0;   // 灯：light_level=1 → 中档
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_render;
        chk_glyph_cnt(6, 10);
        chk_rect_cnt(1, 11);
        chk_glyph(7'd32, 6'd0,  3'd5, 7'h14, 12); // light_mid TL
        chk_glyph(7'd64, 6'd0,  3'd5, 7'h15, 13); // TR
        chk_glyph(7'd32, 6'd32, 3'd5, 7'h16, 14); // BL
        chk_glyph(7'd64, 6'd32, 3'd5, 7'h17, 15); // BR
        chk_glyph(7'd100, 6'd50, 3'd2, 7'h17, 16); // 中
        chk_glyph(7'd112, 6'd50, 3'd2, 7'h18, 17); // 档
        dump_frame("p1_manual.hex"); dump_glyphs("p1_g.hex"); dump_rects("p1_r.hex");
        chk(count_ink(0) > 300, 28);

        // 连续手动消息：页面已在 SCR_MANUAL，第二次消息应切换为风扇页
        @(negedge clk); manual_kind = 2'd1;   // fan_level=2 → 高速
        pulse_msg(4'd2);
        wait_render;
        chk(screen_id == 4'd2, 220);
        chk_glyph_cnt(6, 221);
        chk_glyph(7'd32, 6'd0,  3'd5, 7'h24, 222);
        chk_glyph(7'd64, 6'd0,  3'd5, 7'h25, 223);
        chk_glyph(7'd32, 6'd32, 3'd5, 7'h26, 224);
        chk_glyph(7'd64, 6'd32, 3'd5, 7'h27, 225);
        chk_glyph(7'd100, 6'd50, 3'd2, 7'h1F, 226); // 高
        chk_glyph(7'd112, 6'd50, 3'd2, 7'h1E, 227); // 速
        dump_frame("p1b_fan_switch.hex");
        @(negedge clk); manual_kind = 2'd0;
        back_main;

        // P1 风扇高速页（fan_level=2）
        @(negedge clk); manual_kind = 2'd1;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_render;
        chk_glyph_cnt(6, 182);
        chk_glyph(7'd32, 6'd0,  3'd5, 7'h24, 183);
        chk_glyph(7'd64, 6'd0,  3'd5, 7'h25, 184);
        chk_glyph(7'd32, 6'd32, 3'd5, 7'h26, 185);
        chk_glyph(7'd64, 6'd32, 3'd5, 7'h27, 186);
        chk_glyph(7'd100, 6'd50, 3'd2, 7'h1F, 187); // 高
        chk_glyph(7'd112, 6'd50, 3'd2, 7'h1E, 188); // 速
        dump_frame("p1b_fan.hex");
        back_main;

        // P1 继电器连通页（socket_on=1）
        @(negedge clk); manual_kind = 2'd2;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_render;
        chk_glyph_cnt(6, 189);
        chk_glyph(7'd32, 6'd0,  3'd5, 7'h2C, 190);
        chk_glyph(7'd64, 6'd0,  3'd5, 7'h2D, 191);
        chk_glyph(7'd32, 6'd32, 3'd5, 7'h2E, 192);
        chk_glyph(7'd64, 6'd32, 3'd5, 7'h2F, 193);
        chk_glyph(7'd100, 6'd50, 3'd2, 7'h2C, 194); // 连
        chk_glyph(7'd112, 6'd50, 3'd2, 7'h11, 195); // 通
        dump_frame("p1c_relay.hex");
        back_main;

        // P1 铃声响铃页（mute=0）
        @(negedge clk); manual_kind = 2'd3;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_render;
        chk_glyph_cnt(6, 196);
        chk_glyph(7'd32, 6'd0,  3'd5, 7'h34, 197);
        chk_glyph(7'd64, 6'd0,  3'd5, 7'h35, 198);
        chk_glyph(7'd32, 6'd32, 3'd5, 7'h36, 199);
        chk_glyph(7'd64, 6'd32, 3'd5, 7'h37, 200);
        chk_glyph(7'd100, 6'd50, 3'd2, 7'h23, 201); // 响
        chk_glyph(7'd112, 6'd50, 3'd2, 7'h21, 202); // 铃
        dump_frame("p1d_bell.hex");
        back_main;

        // P1 灯关页（单字状态居中 x=106）
        @(negedge clk); manual_kind = 2'd0; light_level = 2'd0;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_render;
        chk_glyph_cnt(6, 203);
        chk_glyph(7'd32, 6'd0,  3'd5, 7'h10, 204);
        chk_glyph(7'd64, 6'd0,  3'd5, 7'h11, 205);
        chk_glyph(7'd32, 6'd32, 3'd5, 7'h12, 206);
        chk_glyph(7'd64, 6'd32, 3'd5, 7'h13, 207);
        chk_glyph(7'd106, 6'd50, 3'd2, 7'h1A, 208); // 关（居中）
        dump_frame("p1e_lightoff.hex");
        back_main;
        @(negedge clk); manual_kind = 2'd0; light_level = 2'd1;

        // P1L 手动锁提示页（锁图标＋手动模式，共 5 字形）
        pulse_msg(4'd12);
        wait_screen(4'd14);
        wait_render;
        chk_glyph_cnt(5, 240);
        chk_glyph(7'd40, 6'd4,  3'd2, 7'h28, 241); // 手
        chk_glyph(7'd52, 6'd4,  3'd2, 7'h29, 242); // 动
        chk_glyph(7'd64, 6'd4,  3'd2, 7'h2A, 243); // 模
        chk_glyph(7'd76, 6'd4,  3'd2, 7'h2B, 244); // 式
        chk_glyph(7'd54, 6'd28, 3'd4, 7'd4,  245); // 锁
        dump_frame("p1L_lock.hex"); dump_glyphs("p1L_g.hex"); dump_rects("p1L_r.hex");
        back_main;

        // ---------------- P2 语音执行成功 ----------------
        @(negedge clk); fan_level = 2'd1;   // 与“打开风扇”执行后状态一致
        pulse_msg(4'd1);
        wait_screen(4'd1);
        wait_render;
        chk_glyph_cnt(17, 30);
        chk_rect_cnt(2, 31);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h43, 32); // 已
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h3D, 33); // 识
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h3E, 34); // 别
        chk_glyph(7'd34, 6'd6, 3'd4, 7'd5,  35); // 对勾
        chk_glyph(7'd58, 6'd8, 3'd3, 7'h5A, 36); // 已
        chk_glyph(7'd74, 6'd8, 3'd3, 7'h50, 37); // 执
        chk_glyph(7'd90, 6'd8, 3'd3, 7'h51, 38); // 行
        chk_glyph(7'd10, 6'd30, 3'd2, 7'h2E, 39); // 指
        chk_glyph(7'd22, 6'd30, 3'd2, 7'h2F, 40); // 令
        chk_glyph(7'd10, 6'd42, 3'd2, 7'h1B, 41); // 风
        chk_glyph(7'd22, 6'd42, 3'd2, 7'h1C, 42); // 扇
        chk_glyph(7'd34, 6'd42, 3'd2, 7'h1D, 43); // 低
        chk_glyph(7'd46, 6'd42, 3'd2, 7'h1E, 44); // 速
        chk_glyph(7'd72, 6'd30, 3'd2, 7'h30, 45); // 状
        chk_glyph(7'd84, 6'd30, 3'd2, 7'h31, 46); // 态
        chk_glyph(7'd72, 6'd42, 3'd2, 7'h50, 47); // 正
        chk_glyph(7'd84, 6'd42, 3'd2, 7'h42, 48); // 常
        chk_rect(7'd8,  6'd28, 7'd113, 6'd1, 49);
        chk_rect(7'd64, 6'd30, 7'd1,   6'd29, 50);
        dump_frame("p2_voice.hex"); dump_glyphs("p2_g.hex"); dump_rects("p2_r.hex");
        chk(count_ink(0) > 300, 51);
        back_main;

        // ---------------- P3 歧义确认 ----------------
        confirm_pending = 1'b1;
        wait_screen(4'd6);
        wait_render;
        chk_glyph_cnt(26, 52);
        chk_rect_cnt(1, 53);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h32, 54);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h33, 55);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h34, 56);
        chk_glyph(7'd104, 6'd0, 3'd2, 7'h35, 57); // 打
        chk_glyph(7'd116, 6'd0, 3'd2, 7'h36, 58); // 开
        chk_glyph(7'd16,  6'd12, 3'd0, 7'h02, 59); // 1
        chk_glyph(7'd46,  6'd12, 3'd0, 7'h03, 60); // 2
        chk_glyph(7'd76,  6'd12, 3'd0, 7'h04, 61); // 3
        chk_glyph(7'd106, 6'd12, 3'd0, 7'h05, 62); // 4
        chk_glyph(7'd8,  6'd19, 3'd4, 7'd0, 63);
        chk_glyph(7'd38, 6'd19, 3'd4, 7'd7, 64);
        chk_glyph(7'd68, 6'd19, 3'd4, 7'd1, 65);
        chk_glyph(7'd98, 6'd19, 3'd4, 7'd5, 66);
        chk_glyph(7'd12,  6'd39, 3'd2, 7'h16, 67); // 灯
        chk_glyph(7'd36,  6'd39, 3'd2, 7'h1B, 68); // 风
        chk_glyph(7'd48,  6'd39, 3'd2, 7'h1C, 69); // 扇
        chk_glyph(7'd66,  6'd39, 3'd2, 7'h4C, 70); // 插
        chk_glyph(7'd78,  6'd39, 3'd2, 7'h4D, 71); // 座
        chk_glyph(7'd96,  6'd39, 3'd2, 7'h4E, 72); // 全
        chk_glyph(7'd108, 6'd39, 3'd2, 7'h4F, 73); // 部
        chk_glyph(7'd38, 6'd52, 3'd2, 7'h33, 74);
        chk_glyph(7'd50, 6'd52, 3'd2, 7'h34, 75);
        chk_glyph(7'd84, 6'd52, 3'd2, 7'h44, 76);
        chk_glyph(7'd96, 6'd52, 3'd2, 7'h45, 77);
        chk_glyph(7'd30, 6'd55, 3'd0, 7'h0D, 78);
        chk_glyph(7'd76, 6'd55, 3'd0, 7'h0C, 79);
        chk_rect(7'd41, 6'd51, 7'd14, 6'd2, 80);   // 选中第 2 栏
        dump_frame("p3_confirm.hex"); dump_glyphs("p3_g.hex"); dump_rects("p3_r.hex");
        chk(count_ink(0) > 300, 81);
        // 未选中：不画下划线；动作词改“关”
        @(negedge clk); confirm_sel = 3'd0; confirm_kind = 1'b0;
        wait_render;
        chk_rect(7'd0, 6'd0, 7'd0, 6'd0, 82);
        chk_glyph(7'd116, 6'd0, 3'd2, 7'h1A, 83); // 关
        // 逐栏确认下划线位置
        @(negedge clk); confirm_sel = 3'd1;
        wait_render;
        chk_rect(7'd11, 6'd51, 7'd14, 6'd2, 178);
        @(negedge clk); confirm_sel = 3'd3;
        wait_render;
        chk_rect(7'd71, 6'd51, 7'd14, 6'd2, 179);
        @(negedge clk); confirm_sel = 3'd4;
        wait_render;
        chk_rect(7'd101, 6'd51, 7'd14, 6'd2, 180);
        confirm_pending = 1'b0;
        back_main;

        // ---------------- P4 静默倒计时 ----------------
        silent_active = 1'b1;
        wait_screen(4'd5);
        wait_render;
        chk_glyph_cnt(4, 84);
        chk_rect_cnt(6, 85);
        chk_glyph(7'd3,  6'd0,  3'd2, 7'h24, 86);
        chk_glyph(7'd15, 6'd0,  3'd2, 7'h5D, 87);
        chk_glyph(7'd44, 6'd16, 3'd5, 7'd5,  88); // 数字 5
        chk_glyph(7'd78, 6'd34, 3'd2, 7'h46, 89);
        chk_rect(7'd42, 6'd56, 7'd3, 6'd3, 90);
        chk_rect(7'd50, 6'd56, 7'd3, 6'd3, 91);
        chk_rect(7'd58, 6'd56, 7'd3, 6'd3, 92);
        chk_rect(7'd66, 6'd56, 7'd3, 6'd3, 93);
        chk_rect(7'd74, 6'd56, 7'd3, 6'd3, 94);
        chk_rect(7'd82, 6'd56, 7'd3, 6'd3, 95);
        dump_frame("p4_silent5.hex"); dump_glyphs("p4_g.hex"); dump_rects("p4_r.hex");
        chk(count_ink(0) > 120, 96);
        @(negedge clk); silent_sec = 3'd3;
        wait_render;
        chk_glyph(7'd44, 6'd16, 3'd5, 7'd3, 97);
        chk_rect_cnt(4, 176);            // 3s → 剩余 4 个点
        chk_rect(7'd66, 6'd56, 7'd3, 6'd3, 177);
        dump_frame("p4_silent3.hex"); dump_glyphs("p4b_g.hex"); dump_rects("p4b_r.hex");
        silent_active = 1'b0;
        back_main;

        // ---------------- P5 场景执行中 ----------------
        scene_busy = 1'b1;
        @(negedge clk); scene_start = 1'b1;
        @(negedge clk); scene_start = 1'b0;
        wait_screen(4'd7);
        wait_render;
        chk_glyph_cnt(10, 98);
        chk_rect_cnt(1, 99);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h37, 100);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h38, 101);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h39, 102);
        chk_glyph(7'd39, 6'd0, 3'd2, 7'h3A, 103);
        chk_glyph(7'd51, 6'd0, 3'd2, 7'h17, 104);
        chk_glyph(7'd48, 6'd12, 3'd5, 7'd12, 105);
        chk_glyph(7'd40, 6'd44, 3'd2, 7'h12, 106);
        chk_glyph(7'd52, 6'd44, 3'd2, 7'h13, 107);
        chk_glyph(7'd64, 6'd44, 3'd2, 7'h2A, 174);
        chk_glyph(7'd76, 6'd44, 3'd2, 7'h2B, 175);
        dump_frame("p5_scene_early.hex");
        wait_ms(120);
        wait_render;
        chk_prog_ge(7'd20, 108);
        // 场景重入：scene_start 应把进度条清零重来
        @(negedge clk); scene_start = 1'b1;
        @(negedge clk); scene_start = 1'b0;
        wait_render;
        chk_rect(7'd11, 6'd58, 7'd0, 6'd2, 181);
        // 进度由 ui_ctrl 场景计时驱动，400ms 后应自动满格
        begin : prog_scope
            integer t;
            t = 0;
            while ((u_ui.scene_step < 5'd20) && (t < 500000)) begin
                @(negedge clk);
                t = t + 1;
            end
        end
        wait_ms(5);    // 360ms 的满格帧已渲染完成
        chk_rect(7'd11, 6'd58, 7'd106, 6'd2, 109);
        dump_frame("p5_scene_full.hex"); dump_glyphs("p5_g.hex"); dump_rects("p5_r.hex");
        chk(count_ink(0) > 300, 110);
        // 正常结束：scene_done 强制满格并保持 SCENE_HOLD_MS(50ms) 后才回主页面
        @(negedge clk); scene_done = 1'b1; scene_busy = 1'b0;
        @(negedge clk); scene_done = 1'b0;
        wait_ms(10);
        chk(screen_id == 4'd7, 209);
        chk_rect(7'd11, 6'd58, 7'd106, 6'd2, 210);
        wait_ms(25);
        chk(screen_id == 4'd7, 211);
        wait_ms(30);
        back_main;

        // ---------------- P6 识别异常 ----------------
        pulse_msg(4'd4);
        wait_screen(4'd4);
        wait_render;
        chk_glyph_cnt(9, 111);
        chk_rect_cnt(1, 112);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h3D, 113);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h3E, 114);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h41, 115);
        chk_glyph(7'd39, 6'd0, 3'd2, 7'h42, 116);
        chk_glyph(7'd48, 6'd12, 3'd5, 7'd10, 117);
        chk_glyph(7'd40, 6'd48, 3'd2, 7'h50, 118);
        chk_glyph(7'd52, 6'd48, 3'd2, 7'h51, 119);
        chk_glyph(7'd64, 6'd48, 3'd2, 7'h52, 120);
        chk_glyph(7'd76, 6'd48, 3'd2, 7'h53, 121);
        dump_frame("p6_abnormal.hex"); dump_glyphs("p6_g.hex"); dump_rects("p6_r.hex");
        chk(count_ink(0) > 300, 122);
        back_main;

        // ---------------- P7 无法识别 ----------------
        pulse_msg(4'd3);
        wait_screen(4'd3);
        wait_render;
        chk_glyph_cnt(10, 123);
        chk_rect_cnt(1, 124);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h3B, 125);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h3C, 126);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h3D, 127);
        chk_glyph(7'd39, 6'd0, 3'd2, 7'h3E, 128);
        chk_glyph(7'd54, 6'd16, 3'd4, 7'd3, 129);
        chk_glyph(7'd24, 6'd38, 3'd3, 7'h40, 130);
        chk_glyph(7'd40, 6'd38, 3'd3, 7'h41, 131);
        chk_glyph(7'd56, 6'd38, 3'd3, 7'h42, 132);
        chk_glyph(7'd72, 6'd38, 3'd3, 7'h2C, 133);
        chk_glyph(7'd88, 6'd38, 3'd3, 7'h43, 134);
        dump_frame("p7_unrecog.hex"); dump_glyphs("p7_g.hex"); dump_rects("p7_r.hex");
        chk(count_ink(0) > 250, 135);
        back_main;

        // ---------------- P8 存储异常 ----------------
        pulse_msg(4'd8);
        wait_screen(4'd8);
        wait_render;
        chk_glyph_cnt(11, 136);
        chk_rect_cnt(1, 137);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h3F, 138);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h40, 139);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h41, 140);
        chk_glyph(7'd39, 6'd0, 3'd2, 7'h42, 141);
        chk_glyph(7'd54, 6'd16, 3'd4, 7'd4, 142);
        chk_glyph(7'd16, 6'd38, 3'd3, 7'h56, 143);
        chk_glyph(7'd32, 6'd38, 3'd3, 7'h57, 144);
        chk_glyph(7'd48, 6'd38, 3'd3, 7'h4A, 145);
        chk_glyph(7'd64, 6'd38, 3'd3, 7'h4D, 146);
        chk_glyph(7'd80, 6'd38, 3'd3, 7'h58, 147);
        chk_glyph(7'd96, 6'd38, 3'd3, 7'h59, 148);
        dump_frame("p8_storage.hex"); dump_glyphs("p8_g.hex"); dump_rects("p8_r.hex");
        chk(count_ink(0) > 250, 149);
        back_main;

        // ---------------- P9 已取消 ----------------
        pulse_msg(4'd9);
        wait_screen(4'd9);
        wait_render;
        chk_glyph_cnt(9, 150);
        chk_rect_cnt(1, 151);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h43, 152);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h44, 153);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h45, 154);
        chk_glyph(7'd54, 6'd16, 3'd4, 7'd6, 155);
        chk_glyph(7'd24, 6'd38, 3'd3, 7'h40, 156);
        chk_glyph(7'd40, 6'd38, 3'd3, 7'h41, 157);
        chk_glyph(7'd56, 6'd38, 3'd3, 7'h42, 158);
        chk_glyph(7'd72, 6'd38, 3'd3, 7'h2C, 159);
        chk_glyph(7'd88, 6'd38, 3'd3, 7'h43, 160);
        dump_frame("p9_cancel.hex"); dump_glyphs("p9c_g.hex"); dump_rects("p9c_r.hex");
        chk(count_ink(0) > 250, 161);
        back_main;

        // ---------------- P9 外设超时 ----------------
        pulse_msg(4'd11);
        wait_screen(4'd10);
        wait_render;
        chk_glyph_cnt(8, 162);
        chk_rect_cnt(1, 163);
        chk_glyph(7'd3,  6'd0, 3'd2, 7'h47, 164);
        chk_glyph(7'd15, 6'd0, 3'd2, 7'h48, 165);
        chk_glyph(7'd27, 6'd0, 3'd2, 7'h49, 166);
        chk_glyph(7'd39, 6'd0, 3'd2, 7'h4A, 167);
        chk_glyph(7'd54, 6'd16, 3'd4, 7'd6, 168);
        chk_glyph(7'd32, 6'd38, 3'd3, 7'h40, 169);
        chk_glyph(7'd48, 6'd38, 3'd3, 7'h52, 170);
        chk_glyph(7'd64, 6'd38, 3'd3, 7'h53, 171);
        dump_frame("p9_rtc.hex"); dump_glyphs("p9r_g.hex"); dump_rects("p9r_r.hex");
        chk(count_ink(0) > 250, 172);
        back_main;

        // ---------------- P11 保存提示（r17.17 0 键，方案 B 左图右文） ----------------
        pulse_msg(4'd13);
        wait_screen(5'd16);
        wait_render;
        chk_glyph_cnt(13, 180);
        chk_rect_cnt(1, 181);
        chk_glyph(7'd3,   6'd0,  3'd2, 7'h43, 182); // 已
        chk_glyph(7'd15,  6'd0,  3'd2, 7'h3F, 183); // 存
        chk_glyph(7'd27,  6'd0,  3'd2, 7'h40, 184); // 储
        chk_glyph(7'd17,  6'd20, 3'd4, 7'd5,  185); // 对勾 20x20
        chk_glyph(7'd45,  6'd20, 3'd2, 7'h1D, 186); // 低
        chk_glyph(7'd57,  6'd20, 3'd2, 7'h5E, 187); // 置
        chk_glyph(7'd69,  6'd20, 3'd2, 7'h5F, 188); // 信
        chk_glyph(7'd81,  6'd20, 3'd2, 7'h60, 189); // 度
        chk_glyph(7'd93,  6'd20, 3'd2, 7'h61, 190); // 数
        chk_glyph(7'd105, 6'd20, 3'd2, 7'h62, 191); // 据
        chk_glyph(7'd45,  6'd37, 3'd2, 7'h43, 192); // 已
        chk_glyph(7'd57,  6'd37, 3'd2, 7'h63, 193); // 保
        chk_glyph(7'd69,  6'd37, 3'd2, 7'h3F, 194); // 存
        dump_frame("p11_snap.hex"); dump_glyphs("p11_g.hex"); dump_rects("p11_r.hex");
        chk(count_ink(0) > 150, 195);
        back_main;

        // ---------------- RTC 定时任务页（r17.18 改版，方案A V1） ----------------
        @(negedge clk);
        rtc_settings_active = 1'b1;
        rtc_edit_enable = 1'b1;
        rtc_edit_hour = 8'd22;
        rtc_edit_min  = 8'd30;
        rtc_edit_sec  = 8'd0;
        rtc_edit_scene = 2'd1;
        wait_screen(5'd11);
        wait_render;
        chk_glyph_cnt(22, 200);
        chk_rect_cnt(2, 201);
        chk_glyph(7'd3,   6'd0,  3'd2, 7'h64, 202); // 定
        chk_glyph(7'd15,  6'd0,  3'd2, 7'h4A, 203); // 时
        chk_glyph(7'd27,  6'd0,  3'd2, 7'h65, 204); // 任
        chk_glyph(7'd39,  6'd0,  3'd2, 7'h66, 205); // 务
        chk_glyph(7'd72,  6'd0,  3'd2, 7'h12, 206); // 睡
        chk_glyph(7'd84,  6'd0,  3'd2, 7'h13, 207); // 眠
        chk_glyph(7'd102, 6'd0,  3'd2, 7'h36, 208); // 开
        chk_glyph(7'd11,  6'd23, 3'd3, 7'h03, 209); // 2
        chk_glyph(7'd22,  6'd23, 3'd3, 7'h03, 210); // 2
        chk_glyph(7'd36,  6'd23, 3'd3, 7'h0B, 211); // :
        chk_glyph(7'd50,  6'd23, 3'd3, 7'h04, 212); // 3
        chk_glyph(7'd61,  6'd23, 3'd3, 7'h01, 213); // 0
        chk_glyph(7'd75,  6'd23, 3'd3, 7'h0B, 214); // :
        chk_glyph(7'd89,  6'd23, 3'd3, 7'h01, 215); // 0
        chk_glyph(7'd100, 6'd23, 3'd3, 7'h01, 216); // 0
        chk_glyph(7'd20,  6'd52, 3'd2, 7'h3F, 217); // 存
        chk_glyph(7'd102, 6'd52, 3'd2, 7'h45, 218); // 消
        chk_rect(7'd8, 6'd48, 7'd112, 6'd1, 219);   // 分隔线
        dump_frame("p12_rtc_settings.hex"); dump_glyphs("p12_g.hex"); dump_rects("p12_r.hex");
        chk(count_ink(0) > 250, 220);
        @(negedge clk);
        rtc_settings_active = 1'b0;
        back_main;

        // ---------------- RTC 系统时间页（r17.18 改版，方案A V1） ----------------
        @(negedge clk);
        rtc_settings_active = 1'b1;
        rtc_cal_active = 1'b1;
        rtc_cal_hour = 8'd9;
        rtc_cal_min  = 8'd8;
        rtc_cal_sec  = 8'd7;
        wait_screen(5'd13);
        wait_render;
        chk_glyph_cnt(19, 221);
        chk_rect_cnt(2, 222);
        chk_glyph(7'd3,   6'd0,  3'd2, 7'h67, 223); // 系
        chk_glyph(7'd15,  6'd0,  3'd2, 7'h68, 224); // 统
        chk_glyph(7'd27,  6'd0,  3'd2, 7'h4A, 225); // 时
        chk_glyph(7'd39,  6'd0,  3'd2, 7'h4B, 226); // 间
        chk_glyph(7'd11,  6'd23, 3'd3, 7'h01, 227); // 0
        chk_glyph(7'd22,  6'd23, 3'd3, 7'h0A, 228); // 9
        chk_glyph(7'd36,  6'd23, 3'd3, 7'h0B, 229); // :
        chk_glyph(7'd50,  6'd23, 3'd3, 7'h01, 230); // 0
        chk_glyph(7'd61,  6'd23, 3'd3, 7'h09, 231); // 8
        chk_glyph(7'd75,  6'd23, 3'd3, 7'h0B, 232); // :
        chk_glyph(7'd89,  6'd23, 3'd3, 7'h01, 233); // 0
        chk_glyph(7'd100, 6'd23, 3'd3, 7'h08, 234); // 7
        chk_glyph(7'd20,  6'd52, 3'd2, 7'h3F, 235); // 存
        chk_glyph(7'd56,  6'd52, 3'd2, 7'h48, 236); // 设
        chk_rect(7'd8, 6'd48, 7'd112, 6'd1, 237);   // 分隔线
        dump_frame("p13_caltime.hex"); dump_glyphs("p13_g.hex"); dump_rects("p13_r.hex");
        chk(count_ink(0) > 250, 238);
        @(negedge clk);
        rtc_cal_active = 1'b0;
        rtc_settings_active = 1'b0;
        back_main;

        // ---------------- 主页面无重绘循环 ----------------
        begin : loop_scope
            integer c0;
            c0 = render_cnt;
            wait_ms(20);
            chk(render_cnt - c0 <= 1, 173);
        end

        if (fails == 0) $display("SELFCHECK: PASS, checks=%0d, fails=0", checks);
        else            $display("SELFCHECK: FAIL, checks=%0d, fails=%0d", checks, fails);
        $finish;
    end

    initial begin
        repeat (60000) #1_000_000;  // 60s 超时（MSG_MS 统一 1500 后页面数×1.5s）
        $display("SELFCHECK: FAIL, checks=%0d, fails=%0d, GLOBAL_TIMEOUT", checks, fails);
        $finish;
    end

endmodule
