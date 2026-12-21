`timescale 1ns / 1ps
// ============================================================================
// testbench : tb_ui_ctrl
// 验证对象 : ui_ctrl + ui_status_screen + ui_message_screen + gfx_list/gfx_engine
// 覆盖     : 主界面/最近语音/手动（2s 回主界面，10s 锁仍保持）/无法识别/识别异常/
//            静默/确认/场景/存储/取消/RTC 异常、2s 临时消息、Q08（RTC 不刷新）、
//            显示忙不写显示列表
// 自检     : 末尾输出 SELFCHECK: PASS/FAIL, checks=N, fails=M
// 说明     : 逐页像素版式由 tb_m8_p3 覆盖；本 tb 只验证优先级链与计时
// ============================================================================

module tb_ui_ctrl;

    localparam integer CLK_HZ = 100_000;

    reg clk;
    reg rst_n;
    wire tick_1ms;

    reg        ui_msg_valid;
    reg [3:0]  ui_msg;
    reg        activity;
    reg [7:0]  last_voice_cmd;
    reg        silent_active;
    reg [3:0]  silent_sec;
    reg        confirm_pending;
    reg [2:0]  confirm_sel;
    reg        confirm_kind;
    reg        scene_busy;
    reg [3:0]  lock_status;
    reg [1:0]  scene;
    reg [1:0]  manual_kind;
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
    reg        rtc_countdown_active;
    reg [3:0]  rtc_countdown_sec;
    reg [1:0]  rtc_countdown_scene;
    reg        display_busy;
    reg        window_open;

    wire [4:0] screen_id;
    wire       main_active;

    wire        m_gwe, m_rwe, m_req;
    wire [6:0]  m_gaddr;
    wire [23:0] m_gdata;
    wire [4:0]  m_raddr;
    wire [26:0] m_rdata;
    wire        q_gwe, q_rwe, q_req;
    wire [6:0]  q_gaddr;
    wire [23:0] q_gdata;
    wire [4:0]  q_raddr;
    wire [26:0] q_rdata;

    wire        gl_we, rl_we, req;
    wire [6:0]  gl_waddr;
    wire [23:0] gl_wdata;
    wire [4:0]  rl_waddr;
    wire [26:0] rl_wdata;
    wire [6:0]  gl_raddr;
    wire [23:0] gl_rdata;
    wire [4:0]  rl_raddr;
    wire [26:0] rl_rdata;

    wire engine_busy, refresh_done;
    wire fb_we;
    wire [9:0] fb_waddr;
    wire [7:0] fb_wdata;
    wire [9:0] fbr_eng;
    wire [7:0] fbrd_eng;
    wire eng_sel;

    reg [23:0] cap_gl [0:95];
    reg [26:0] cap_rl [0:23];

    integer checks;
    integer fails;
    integer render_cnt;
    integer write_cnt;
    integer k;

    assign gl_we    = main_active ? m_gwe    : q_gwe;
    assign gl_waddr = main_active ? m_gaddr  : q_gaddr;
    assign gl_wdata = main_active ? m_gdata  : q_gdata;
    assign rl_we    = main_active ? m_rwe    : q_rwe;
    assign rl_waddr = main_active ? m_raddr  : q_raddr;
    assign rl_wdata = main_active ? m_rdata  : q_rdata;
    assign req      = main_active ? m_req    : q_req;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    ui_ctrl #(
        .IDLE_MS (10000),
        .MSG_MS  (1500)
    ) dut (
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
        .scene_start      (1'b0),
        .scene_done       (1'b0),
        .lock_status      (lock_status),
        .wake_mode        (1'b0),
        .window_open      (window_open),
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
        .rtc_countdown_active(rtc_countdown_active),
        .rtc_countdown_sec   (rtc_countdown_sec),
        .rtc_countdown_scene (rtc_countdown_scene),
        .render_busy      (engine_busy),
        .render_done      (refresh_done),
        .display_busy     (display_busy),
        .screen_id        (screen_id),
        .main_active      (main_active),
        .main_glyph_we    (m_gwe),
        .main_glyph_waddr (m_gaddr),
        .main_glyph_wdata (m_gdata),
        .main_rect_we     (m_rwe),
        .main_rect_waddr  (m_raddr),
        .main_rect_wdata  (m_rdata),
        .main_refresh_req (m_req),
        .msg_glyph_we     (q_gwe),
        .msg_glyph_waddr  (q_gaddr),
        .msg_glyph_wdata  (q_gdata),
        .msg_rect_we      (q_rwe),
        .msg_rect_waddr   (q_raddr),
        .msg_rect_wdata   (q_rdata),
        .msg_refresh_req  (q_req)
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
        .refresh_req  (req),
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
        .fb_raddr     (fbr_eng),
        .fb_rdata     (fbrd_eng),
        .eng_sel      (eng_sel)
    );

    framebuffer_128x64 u_fb (
        .clk       (clk),
        .we        (fb_we),
        .waddr     (fb_waddr),
        .wdata     (fb_wdata),
        .raddr     (10'd0),
        .rdata     (),
        .raddr_eng (fbr_eng),
        .eng_sel   (eng_sel),
        .rdata_eng (fbrd_eng)
    );

    always @(posedge clk) begin
        if (gl_we) begin
            cap_gl[gl_waddr] <= gl_wdata;
            write_cnt = write_cnt + 1;
        end
        if (rl_we) cap_rl[rl_waddr] <= rl_wdata;
        if (refresh_done) render_cnt = render_cnt + 1;
    end

    task check;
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

    task has_glyph;
        input [6:0] x;
        input [5:0] y;
        input [2:0] sz;
        input [6:0] code;
        input integer id;
        integer j;
        reg found, stop;
        begin
            found = 1'b0;
            stop  = 1'b0;
            j     = 0;
            while ((j < 96) && !stop) begin
                if (cap_gl[j][22:0] == {x, y, sz, code}) found = 1'b1;
                if (cap_gl[j][23]) stop = 1'b1;
                else j = j + 1;
            end
            check(found, id);
        end
    endtask

    task has_not_glyph;
        input [6:0] x;
        input [5:0] y;
        input [2:0] sz;
        input [6:0] code;
        input integer id;
        integer j;
        reg found, stop;
        begin
            found = 1'b0;
            stop  = 1'b0;
            j     = 0;
            while ((j < 96) && !stop) begin
                if (cap_gl[j][22:0] == {x, y, sz, code}) found = 1'b1;
                if (cap_gl[j][23]) stop = 1'b1;
                else j = j + 1;
            end
            check(!found, id);
        end
    endtask

    task check_glyph_cnt;
        input integer n;
        input integer id;
        integer j;
        reg ok, stop;
        begin
            ok   = 1'b0;
            stop = 1'b0;
            j    = 0;
            while ((j < 96) && !stop) begin
                if (cap_gl[j][23]) begin
                    stop = 1'b1;
                    if (j == n - 1) ok = 1'b1;
                end else begin
                    j = j + 1;
                end
            end
            check(ok, id);
            if (!ok) $display("  glyph count mismatch (expect %0d)", n);
        end
    endtask

    task has_rect;
        input [6:0] x;
        input [5:0] y;
        input [6:0] w;
        input [5:0] h;
        input integer id;
        integer j;
        reg found, stop;
        begin
            found = 1'b0;
            stop  = 1'b0;
            j     = 0;
            while ((j < 24) && !stop) begin
                if (cap_rl[j][25:0] == {x, y, w, h}) found = 1'b1;
                if (cap_rl[j][26]) stop = 1'b1;
                else j = j + 1;
            end
            check(found, id);
        end
    endtask

    task wait_ms;
        input integer n;
        integer j;
        begin
            for (j = 0; j < n * (CLK_HZ / 1000); j = j + 1) @(negedge clk);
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

    task pulse_activity;
        begin
            @(negedge clk);
            activity = 1'b1;
            @(negedge clk);
            activity = 1'b0;
            @(negedge clk);
        end
    endtask

    task wait_screen;
        input [4:0] id;
        integer t;
        begin
            t = 0;
            while ((screen_id != id) && (t < 5000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(screen_id == id, 900 + id);
        end
    endtask

    task wait_render;
        integer t, c0;
        begin
            c0 = render_cnt;
            t  = 0;
            while ((render_cnt == c0) && (t < 200000)) begin
                @(negedge clk);
                t = t + 1;
            end
            @(negedge clk);
        end
    endtask

    initial clk = 1'b0;
    always #5000 clk = ~clk;

    initial begin
        rst_n = 1'b0;
        ui_msg_valid = 1'b0;
        ui_msg = 4'd0;
        activity = 1'b0;
        last_voice_cmd = 8'h05;
        silent_active = 1'b0;
        silent_sec = 3'd0;
        confirm_pending = 1'b0;
        confirm_sel = 3'd0;
        confirm_kind = 1'b0;
        scene_busy = 1'b0;
        lock_status = 4'd0;
        scene = 2'd0;
        manual_kind = 2'd0;
        light_level = 2'd1;
        fan_level = 2'd1;
        socket_on = 1'b0;
        mute = 1'b0;
        rtc_hour_bcd = 8'h12;
        rtc_min_bcd  = 8'h34;
        rtc_sec_bcd  = 8'h56;
        rtc_settings_active = 1'b0;
        rtc_edit_enable = 1'b1;
        rtc_edit_hour = 8'd22;
        rtc_edit_min = 8'd30;
        rtc_edit_sec = 8'd0;
        rtc_edit_scene = 2'd1;
        rtc_cal_active = 1'b0;
        rtc_cal_hour = 8'd9;
        rtc_cal_min = 8'd8;
        rtc_cal_sec = 8'd7;
        rtc_countdown_active = 1'b0;
        rtc_countdown_sec = 4'd0;
        rtc_countdown_scene = 2'd1;
        display_busy = 1'b0;
        window_open  = 1'b0;

        checks = 0;
        fails = 0;
        render_cnt = 0;
        write_cnt = 0;
        for (k = 0; k < 96; k = k + 1) cap_gl[k] = 24'd0;
        for (k = 0; k < 24; k = k + 1) cap_rl[k] = 27'd0;

        repeat (10) @(negedge clk);
        rst_n = 1'b1;
        wait_ms(1);

        // T1 主界面
        wait_screen(4'd0);
        wait_render;
        has_glyph(7'd3, 6'd2, 3'd0, 7'h02, 1);   // 12:34:56 的 “1”
        has_glyph(7'd15, 6'd2, 3'd0, 7'h0B, 2);  // 冒号
        has_glyph(7'd102, 6'd0, 3'd2, 7'h10, 28); // 场景“普”
        has_glyph(7'd17, 6'd52, 3'd2, 7'h2E, 29); // 直接指令模式“指”

        // T1b 唤醒待命页（window_open 电平驱动；执行窗 1.5s 覆盖后回落；窗口关→主界面）
        window_open = 1'b1;
        wait_screen(4'd15);
        wait_render;
        check_glyph_cnt(4, 400);
        has_glyph(7'd18, 6'd16, 3'd5, 7'h38, 401); // 鸽子 32x32
        has_glyph(7'd62, 6'd23, 3'd3, 7'h40, 402); // 请
        has_glyph(7'd78, 6'd23, 3'd3, 7'h64, 403); // 吩
        has_glyph(7'd94, 6'd23, 3'd3, 7'h65, 404); // 咐
        pulse_msg(4'd1);
        wait_screen(4'd1);
        wait_ms(1600);
        wait_screen(4'd15);                        // 执行窗结束回落请吩咐页
        window_open = 1'b0;
        wait_screen(4'd0);                         // 唤醒窗口关闭回主界面

        // T2 最近语音（2s 后回主界面）
        pulse_msg(4'd1);
        wait_screen(4'd1);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h43, 3);   // 已
        has_glyph(7'd58, 6'd8, 3'd3, 7'h5A, 4);  // 已执行
        wait_ms(1600);
        wait_screen(4'd0);

        // T3 设备结果页（原 64×64 大图标页；1.5s 回主界面，10s 锁仍保持）
        pulse_activity;
        lock_status = 4'b0001;
        manual_kind = 2'd0;
        light_level = 2'd2;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_render;
        has_glyph(7'd32, 6'd0, 3'd5, 7'h18, 5);   // 灯 亮档 TL
        has_glyph(7'd100, 6'd50, 3'd2, 7'h19, 6); // 亮
        has_not_glyph(7'd40, 6'd4, 3'd2, 7'h28, 300); // 不得出现“手动模式”标题

        // 四类设备结果页各抽检图标与状态
        @(negedge clk); manual_kind = 2'd0; light_level = 2'd1;
        pulse_msg(4'd2);
        wait_ms(150);
        has_glyph(7'd32, 6'd0, 3'd5, 7'h14, 301);   // 灯 中档 TL
        has_glyph(7'd100, 6'd50, 3'd2, 7'h17, 302); // 中
        has_glyph(7'd112, 6'd50, 3'd2, 7'h18, 303); // 档

        @(negedge clk); manual_kind = 2'd1; fan_level = 2'd1;
        pulse_msg(4'd2);
        wait_ms(150);
        has_glyph(7'd32, 6'd0, 3'd5, 7'h20, 304);   // 风扇 低速 TL
        has_glyph(7'd100, 6'd50, 3'd2, 7'h1D, 305); // 低
        has_glyph(7'd112, 6'd50, 3'd2, 7'h1E, 306); // 速

        @(negedge clk); manual_kind = 2'd2; socket_on = 1'b1;
        pulse_msg(4'd2);
        wait_ms(150);
        has_glyph(7'd32, 6'd0, 3'd5, 7'h2C, 307);   // 插座 连通 TL
        has_glyph(7'd100, 6'd50, 3'd2, 7'h2C, 308); // 连
        has_glyph(7'd112, 6'd50, 3'd2, 7'h11, 309); // 通

        @(negedge clk); manual_kind = 2'd3; mute = 1'b0;
        pulse_msg(4'd2);
        wait_ms(150);
        has_glyph(7'd32, 6'd0, 3'd5, 7'h34, 310);   // 铃 响铃 TL
        has_glyph(7'd100, 6'd50, 3'd2, 7'h23, 311); // 响
        has_glyph(7'd112, 6'd50, 3'd2, 7'h21, 312); // 铃

        wait_ms(1600);
        wait_screen(4'd0);
        check(lock_status == 4'b0001, 313);  // 回主界面不解除后台 10s 锁

        // T3b 手动锁提示页（锁图标＋手动模式，共 5 字形）
        pulse_activity;
        pulse_msg(4'd12);
        wait_screen(4'd14);
        wait_render;
        check_glyph_cnt(5, 314);
        has_glyph(7'd40, 6'd4,  3'd2, 7'h28, 315); // 手
        has_glyph(7'd52, 6'd4,  3'd2, 7'h29, 316); // 动
        has_glyph(7'd64, 6'd4,  3'd2, 7'h2A, 317); // 模
        has_glyph(7'd76, 6'd4,  3'd2, 7'h2B, 318); // 式
        has_glyph(7'd54, 6'd28, 3'd4, 7'd4,  319); // 锁
        has_not_glyph(7'd32, 6'd0,  3'd5, 7'h18, 320); // 不得出现设备大图标
        has_not_glyph(7'd58, 6'd8,  3'd3, 7'h5A, 321); // 不得出现“已执行”
        wait_ms(1600);
        wait_screen(4'd0);
        check(lock_status == 4'b0001, 322); // 锁页返回同样不解除后台锁
        lock_status = 4'd0;

        // T4 无法识别
        pulse_msg(4'd3);
        wait_screen(4'd3);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h3B, 7);   // 无
        has_glyph(7'd24, 6'd38, 3'd3, 7'h40, 8); // 请
        wait_ms(1600);
        wait_screen(4'd0);

        // T5 识别异常
        pulse_msg(4'd4);
        wait_screen(4'd4);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h3D, 9);   // 识
        has_glyph(7'd48, 6'd12, 3'd5, 7'd10, 10);
        wait_ms(1600);
        wait_screen(4'd0);

        // T6 静默（持续状态 + 秒数刷新）
        silent_active = 1'b1;
        silent_sec = 3'd5;
        wait_screen(4'd5);
        wait_render;
        has_glyph(7'd44, 6'd16, 3'd5, 7'd5, 11);
        has_rect(7'd42, 6'd56, 7'd3, 6'd3, 12);
        silent_sec = 3'd3;
        wait_ms(2);
        wait_render;
        has_glyph(7'd44, 6'd16, 3'd5, 7'd3, 13);
        silent_active = 1'b0;
        wait_screen(4'd0);

        // T7 歧义确认
        confirm_pending = 1'b1;
        confirm_kind = 1'b1;
        confirm_sel = 3'd2;
        wait_screen(4'd6);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h32, 14);   // 请
        has_glyph(7'd104, 6'd0, 3'd2, 7'h35, 15); // 打
        has_rect(7'd41, 6'd51, 7'd14, 6'd2, 16);  // 第 2 栏选中
        confirm_pending = 1'b0;
        wait_screen(4'd0);

        // T8 场景执行中
        scene_busy = 1'b1;
        wait_screen(4'd7);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h37, 17);    // 场
        has_glyph(7'd48, 6'd12, 3'd5, 7'd11, 18);  // 普通图标
        scene_busy = 1'b0;
        wait_screen(4'd0);

        // T9 存储异常
        pulse_msg(4'd8);
        wait_screen(4'd8);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h3F, 19);   // 存
        has_glyph(7'd54, 6'd16, 3'd4, 7'd4, 20);  // 锁
        wait_ms(1600);
        wait_screen(4'd0);

        // T10 已取消
        pulse_msg(4'd9);
        wait_screen(4'd9);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h43, 21);   // 已
        wait_ms(1600);
        wait_screen(4'd0);

        // T11 RTC 外设超时
        pulse_msg(4'd11);
        wait_screen(4'd10);
        wait_render;
        has_glyph(7'd3, 6'd0, 3'd2, 7'h47, 22);   // 外
        wait_ms(1600);
        wait_screen(4'd0);

        // T11b 0 键保存提示页（r17.17：MSG 13 → SCR_SNAP=16，1.5s 后回主界面，方案 B 左图右文）
        pulse_activity;
        pulse_msg(4'd13);
        wait_screen(5'd16);
        wait_render;
        check_glyph_cnt(13, 700);
        has_glyph(7'd3,   6'd0,  3'd2, 7'h43, 701); // 已
        has_glyph(7'd15,  6'd0,  3'd2, 7'h3F, 702); // 存
        has_glyph(7'd27,  6'd0,  3'd2, 7'h40, 703); // 储
        has_glyph(7'd17,  6'd20, 3'd4, 7'd5,  704); // 对勾 20x20
        has_glyph(7'd45,  6'd20, 3'd2, 7'h1D, 705); // 低
        has_glyph(7'd57,  6'd20, 3'd2, 7'h5E, 706); // 置
        has_glyph(7'd69,  6'd20, 3'd2, 7'h5F, 707); // 信
        has_glyph(7'd81,  6'd20, 3'd2, 7'h60, 708); // 度
        has_glyph(7'd93,  6'd20, 3'd2, 7'h61, 709); // 数
        has_glyph(7'd105, 6'd20, 3'd2, 7'h62, 710); // 据
        has_glyph(7'd45,  6'd37, 3'd2, 7'h43, 711); // 已
        has_glyph(7'd57,  6'd37, 3'd2, 7'h63, 712); // 保
        has_glyph(7'd69,  6'd37, 3'd2, 7'h3F, 713); // 存
        has_not_glyph(7'd48, 6'd12, 3'd5, 7'd11, 714); // 不得出现场景大图标
        wait_ms(1300);
        check(screen_id == 5'd16, 715);      // 1.5s 窗口内仍在本页
        wait_ms(350);
        wait_screen(4'd0);                    // 1.5s 后自动回落主界面

        // T12 回主界面键：锁仍存在也不强制回手动界面
        pulse_activity;
        lock_status = 4'b0001;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        pulse_msg(4'd10);
        wait_screen(4'd0);
        pulse_activity;
        wait_ms(10);
        check(screen_id == 4'd0, 23);
        lock_status = 4'd0;

        // T13 手动消息 2s 回主界面；RTC 变化不干扰
        pulse_activity;
        lock_status = 4'b0001;
        pulse_msg(4'd2);
        wait_screen(4'd2);
        wait_ms(1600);
        wait_screen(4'd0);
        rtc_sec_bcd = 8'h57;
        wait_ms(100);
        check(screen_id == 4'd0, 24);
        lock_status = 4'd0;
        pulse_activity;

        // T14 显示忙时暂不写显示列表
        pulse_activity;
        wait_screen(4'd0);
        wait_ms(120);               // 等主页面渲染完全结束（100kHz 下约 90ms）
        display_busy = 1'b1;
        begin : busy_scope
            integer c0;
            c0 = write_cnt;
            pulse_msg(4'd1);
            wait_ms(1);
            check(write_cnt == c0, 25);
            display_busy = 1'b0;
            wait_screen(4'd1);
            wait_render;
            check(write_cnt > c0, 26);
            has_glyph(7'd3, 6'd0, 3'd2, 7'h43, 27);
        end
        wait_ms(1600);
        wait_screen(4'd0);

        // ==================================================================
        // T15 RTC 定时设置页
        // ==================================================================
        pulse_activity;
        rtc_settings_active = 1'b1;
        rtc_edit_enable = 1'b1;
        rtc_edit_hour = 8'd22;
        rtc_edit_min = 8'd30;
        rtc_edit_sec = 8'd0;
        rtc_edit_scene = 2'd1;
        wait_screen(4'd11);
        wait_render;
        check_glyph_cnt(22, 720);
        has_glyph(7'd3,   6'd0,  3'd2, 7'h64, 721);  // 定
        has_glyph(7'd15,  6'd0,  3'd2, 7'h4A, 722);  // 时
        has_glyph(7'd27,  6'd0,  3'd2, 7'h65, 723);  // 任
        has_glyph(7'd39,  6'd0,  3'd2, 7'h66, 724);  // 务
        has_glyph(7'd72,  6'd0,  3'd2, 7'h12, 725);  // 睡
        has_glyph(7'd84,  6'd0,  3'd2, 7'h13, 726);  // 眠
        has_glyph(7'd102, 6'd0,  3'd2, 7'h36, 727);  // 开
        has_glyph(7'd11,  6'd23, 3'd3, 7'h03, 728);  // 2
        has_glyph(7'd22,  6'd23, 3'd3, 7'h03, 729);  // 2
        has_glyph(7'd36,  6'd23, 3'd3, 7'h0B, 730);  // :
        has_glyph(7'd50,  6'd23, 3'd3, 7'h04, 731);  // 3
        has_glyph(7'd61,  6'd23, 3'd3, 7'h01, 732);  // 0
        has_glyph(7'd75,  6'd23, 3'd3, 7'h0B, 733);  // :
        has_glyph(7'd89,  6'd23, 3'd3, 7'h01, 734);  // 0
        has_glyph(7'd100, 6'd23, 3'd3, 7'h01, 735);  // 0
        has_glyph(7'd20,  6'd52, 3'd2, 7'h3F, 736);  // 存
        has_glyph(7'd102, 6'd52, 3'd2, 7'h45, 737);  // 消
        has_rect(7'd8,   6'd48, 7'd112, 6'd1, 738);  // 分隔线
        has_not_glyph(7'd2,  6'd38, 3'd2, 7'h02, 739); // 旧按键提示行已删除（'1'）
        has_not_glyph(7'd44, 6'd38, 3'd2, 7'h5B, 740); // 旧按键提示行已删除（'A'）
        has_not_glyph(7'd3,  6'd0,  3'd2, 7'h48, 741); // 旧标题「设」不再出现

        rtc_edit_enable = 1'b0;
        rtc_edit_hour = 8'd23;
        rtc_edit_min = 8'd59;
        rtc_edit_sec = 8'd7;
        rtc_edit_scene = 2'd2;
        wait_ms(2);
        wait_render;
        check_glyph_cnt(22, 742);
        has_glyph(7'd11,  6'd23, 3'd3, 7'h03, 743);  // 2
        has_glyph(7'd22,  6'd23, 3'd3, 7'h04, 744);  // 3
        has_glyph(7'd50,  6'd23, 3'd3, 7'h06, 745);  // 5
        has_glyph(7'd61,  6'd23, 3'd3, 7'h0A, 746);  // 9
        has_glyph(7'd89,  6'd23, 3'd3, 7'h01, 747);  // 0
        has_glyph(7'd100, 6'd23, 3'd3, 7'h08, 748);  // 7
        has_glyph(7'd102, 6'd0,  3'd2, 7'h1A, 749);  // 关
        has_glyph(7'd72,  6'd0,  3'd2, 7'h14, 750);  // 离
        has_glyph(7'd84,  6'd0,  3'd2, 7'h15, 751);  // 家

        // 设置页优先于确认/静默/临时消息
        confirm_pending = 1'b1;
        silent_active = 1'b1;
        silent_sec = 3'd5;
        pulse_msg(4'd1);
        wait_ms(2);
        check(screen_id == 4'd11, 55);
        rtc_settings_active = 1'b0;
        wait_ms(2);
        check(screen_id == 4'd6, 56);
        confirm_pending = 1'b0;
        silent_active = 1'b0;
        wait_ms(1600);
        wait_screen(4'd0);

        // 校时页：优先于设置页，显示当前编辑时分秒
        rtc_settings_active = 1'b1;
        rtc_cal_active = 1'b1;
        rtc_cal_hour = 8'd9;
        rtc_cal_min = 8'd8;
        rtc_cal_sec = 8'd7;
        wait_screen(4'd13);
        wait_render;
        check_glyph_cnt(19, 760);
        has_glyph(7'd3,   6'd0,  3'd2, 7'h67, 761);  // 系
        has_glyph(7'd15,  6'd0,  3'd2, 7'h68, 762);  // 统
        has_glyph(7'd27,  6'd0,  3'd2, 7'h4A, 763);  // 时
        has_glyph(7'd39,  6'd0,  3'd2, 7'h4B, 764);  // 间
        has_glyph(7'd11,  6'd23, 3'd3, 7'h01, 765);  // 0
        has_glyph(7'd22,  6'd23, 3'd3, 7'h0A, 766);  // 9
        has_glyph(7'd36,  6'd23, 3'd3, 7'h0B, 767);  // :
        has_glyph(7'd50,  6'd23, 3'd3, 7'h01, 768);  // 0
        has_glyph(7'd61,  6'd23, 3'd3, 7'h09, 769);  // 8
        has_glyph(7'd75,  6'd23, 3'd3, 7'h0B, 770);  // :
        has_glyph(7'd89,  6'd23, 3'd3, 7'h01, 771);  // 0
        has_glyph(7'd100, 6'd23, 3'd3, 7'h08, 772);  // 7
        has_glyph(7'd20,  6'd52, 3'd2, 7'h3F, 773);  // 存
        has_glyph(7'd56,  6'd52, 3'd2, 7'h48, 774);  // 设
        has_rect(7'd8,   6'd48, 7'd112, 6'd1, 775);  // 分隔线
        has_not_glyph(7'd2, 6'd38, 3'd2, 7'h02, 776); // 旧按键提示行已删除（'1'）
        rtc_cal_active = 1'b0;
        rtc_settings_active = 1'b0;
        wait_ms(2);
        wait_screen(4'd0);
        wait_ms(50);          // 等主页面重绘完成，避免下一页等待到旧渲染

        // ==================================================================
        // T16 RTC 倒计时页
        // ==================================================================
        rtc_countdown_active = 1'b1;
        rtc_countdown_sec = 4'd10;
        rtc_countdown_scene = 2'd1;
        wait_screen(4'd12);
        wait_render;
        has_glyph(7'd3,   6'd0,  3'd2, 7'h37, 52);  // 场
        has_glyph(7'd15,  6'd0,  3'd2, 7'h38, 53);  // 景
        has_glyph(7'd27,  6'd0,  3'd2, 7'h12, 54);  // 睡
        has_glyph(7'd39,  6'd0,  3'd2, 7'h13, 55);  // 眠
        has_glyph(7'd32,  6'd14, 3'd5, 7'd1,  56);  // 1
        has_glyph(7'd64,  6'd14, 3'd5, 7'd0,  57);  // 0
        has_glyph(7'd100, 6'd40, 3'd2, 7'h46, 58);  // 秒
        has_glyph(7'd30,  6'd52, 3'd2, 7'h0C, 59);  // #
        has_glyph(7'd54,  6'd52, 3'd2, 7'h45, 60);  // 消

        rtc_countdown_sec = 4'd9;
        wait_ms(2);
        wait_render;
        has_glyph(7'd48, 6'd14, 3'd5, 7'd9, 61);
        rtc_countdown_sec = 4'd0;
        wait_ms(2);
        wait_render;
        has_glyph(7'd48, 6'd14, 3'd5, 7'd0, 62);

        // 静音只屏蔽预告声音，不取消倒计时页
        mute = 1'b1;
        wait_ms(2);
        check(screen_id == 4'd12, 66);
        mute = 1'b0;

        // 倒计时优先于确认/静默/临时消息，且 10s 空闲后仍保持
        confirm_pending = 1'b1;
        silent_active = 1'b1;
        silent_sec = 3'd5;
        pulse_msg(4'd1);
        wait_ms(2);
        check(screen_id == 4'd12, 63);
        wait_ms(10100);
        check(screen_id == 4'd12, 64);
        confirm_pending = 1'b0;
        silent_active = 1'b0;
        rtc_countdown_active = 1'b0;
        scene_busy = 1'b1;
        wait_ms(2);
        check(screen_id == 4'd7, 65);   // 到点后场景页接管
        scene_busy = 1'b0;
        wait_ms(1600);
        wait_screen(4'd0);

        if (fails == 0) begin
            $display("SELFCHECK: PASS, checks=%0d, fails=0", checks);
        end else begin
            $display("SELFCHECK: FAIL, checks=%0d, fails=%0d", checks, fails);
        end
        $finish;
    end

    initial begin
        repeat (60000) #1_000_000;
        $display("SELFCHECK: FAIL, checks=%0d, fails=%0d, GLOBAL_TIMEOUT", checks, fails);
        $finish;
    end

endmodule
