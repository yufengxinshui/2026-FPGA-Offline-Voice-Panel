`timescale 1ns / 1ps
// M8 P2 消息返回主页面排查：发一条 MSG_LAST_VOICE，观察 screen_id 是否回 MAIN 且主页面重绘
module tb_m8_ui_msg;

    reg clk;
    reg rst_n;
    reg tick_1ms;
    reg ui_msg_valid;
    reg [3:0] ui_msg;

    wire main_active;
    wire [4:0] screen_id;
    wire [6:0] gl_waddr;
    wire [23:0] gl_wdata;
    wire gl_we;
    wire [4:0] rl_waddr;
    wire [26:0] rl_wdata;
    wire rl_we;
    wire refresh_req;
    wire [6:0] msg_gaddr;
    wire [23:0] msg_gdata;
    wire msg_gwe;
    wire [4:0] msg_raddr;
    wire [26:0] msg_rdata;
    wire msg_rwe;
    wire msg_req;

    wire [6:0] gl_raddr;
    wire [23:0] gl_rdata;
    wire [4:0] rl_raddr;
    wire [26:0] rl_rdata;

    wire engine_busy, refresh_done;
    wire fb_we;
    wire [9:0] fb_waddr;
    wire [7:0] fb_wdata;
    wire [9:0] fbr_eng;
    wire [7:0] fbrd_eng;
    wire eng_sel;

    integer eng_runs, done_cnt, i, tick_div;
    reg eng_d;

    always #10 clk = ~clk;

    always @(posedge clk) begin
        if (!rst_n) begin tick_div <= 0; tick_1ms <= 0; end
        else begin
            tick_1ms <= 0;
            if (tick_div >= 49) begin tick_div <= 0; tick_1ms <= 1; end
            else tick_div <= tick_div + 1;
        end
    end

    ui_ctrl u_ui (
        .clk(clk), .rst_n(rst_n), .tick_1ms(tick_1ms),
        .ui_msg_valid(ui_msg_valid), .ui_msg(ui_msg), .manual_kind(2'd0), .activity(1'b0),
        .last_voice_cmd(8'h01), .silent_active(1'b0), .silent_sec(3'd0),
        .confirm_pending(1'b0), .confirm_sel(3'd0), .confirm_kind(1'b0),
        .scene_busy(1'b0), .scene_start(1'b0), .scene_done(1'b0), .lock_status(4'd0), .wake_mode(1'b0), .window_open(1'b0), .voice_mode(1'b1), .voice_off(1'b0),
        .voice_state(4'd0), .voice_event(1'b0),
        .scene(2'd1), .light_level(2'd1), .fan_level(2'd2),
        .socket_on(1'b1), .mute(1'b1),
        .rtc_hour_bcd(8'h12), .rtc_min_bcd(8'h34), .rtc_sec_bcd(8'h56),
        .render_busy(engine_busy), .render_done(refresh_done), .display_busy(1'b0),
        .screen_id(screen_id), .main_active(main_active),
        .main_glyph_we(gl_we), .main_glyph_waddr(gl_waddr), .main_glyph_wdata(gl_wdata),
        .main_rect_we(rl_we), .main_rect_waddr(rl_waddr), .main_rect_wdata(rl_wdata),
        .main_refresh_req(refresh_req),
        .msg_glyph_we(msg_gwe), .msg_glyph_waddr(msg_gaddr), .msg_glyph_wdata(msg_gdata),
        .msg_rect_we(msg_rwe), .msg_rect_waddr(msg_raddr), .msg_rect_wdata(msg_rdata),
        .msg_refresh_req(msg_req)
    );

    wire sel_gwe = main_active ? gl_we : msg_gwe;
    wire [6:0] sel_gaddr = main_active ? gl_waddr : msg_gaddr;
    wire [23:0] sel_gdata = main_active ? gl_wdata : msg_gdata;
    wire sel_rwe = main_active ? rl_we : msg_rwe;
    wire [4:0] sel_raddr = main_active ? rl_waddr : msg_raddr;
    wire [26:0] sel_rdata = main_active ? rl_wdata : msg_rdata;
    wire sel_req = main_active ? refresh_req : msg_req;

    gfx_list u_list (
        .clk(clk),
        .glyph_we(sel_gwe), .glyph_waddr(sel_gaddr), .glyph_wdata(sel_gdata),
        .glyph_raddr(gl_raddr), .glyph_rdata(gl_rdata),
        .rect_we(sel_rwe), .rect_waddr(sel_raddr), .rect_wdata(sel_rdata),
        .rect_raddr(rl_raddr), .rect_rdata(rl_rdata)
    );

    gfx_engine u_eng (
        .clk(clk), .rst_n(rst_n),
        .refresh_req(sel_req), .engine_busy(engine_busy),
        .refresh_done(refresh_done), .display_busy(1'b0),
        .gl_raddr(gl_raddr), .gl_rdata(gl_rdata),
        .rl_raddr(rl_raddr), .rl_rdata(rl_rdata),
        .fb_we(fb_we), .fb_waddr(fb_waddr), .fb_wdata(fb_wdata),
        .fb_raddr(fbr_eng), .fb_rdata(fbrd_eng), .eng_sel(eng_sel)
    );

    framebuffer_128x64 u_fb (
        .clk(clk), .we(fb_we), .waddr(fb_waddr), .wdata(fb_wdata),
        .raddr(10'd0), .rdata(),
        .raddr_eng(fbr_eng), .eng_sel(eng_sel), .rdata_eng(fbrd_eng)
    );

    always @(posedge clk) begin
        eng_d <= engine_busy;
        if (engine_busy && !eng_d) eng_runs = eng_runs + 1;
        if (refresh_done) done_cnt = done_cnt + 1;
    end

    integer k;
    initial begin
        clk = 1'b0; rst_n = 1'b0; tick_div = 0; tick_1ms = 0;
        ui_msg_valid = 0; ui_msg = 0;
        eng_runs = 0; done_cnt = 0; eng_d = 0;
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (500) @(posedge clk);
        // 发一条“最近语音”消息
        @(negedge clk); ui_msg_valid = 1; ui_msg = 4'd1;
        @(negedge clk); ui_msg_valid = 0; ui_msg = 0;
        // 观察 12ms（tick 1us，MSG_MS=2000 → 2ms 后应回主页面）
        for (k = 0; k < 120; k = k + 1) begin
            #100_000;
            if (k % 20 == 0) $display("T=%0dus screen=%0d main=%b eng=%0d done=%0d",
                                      (k+1)*100, screen_id, main_active, eng_runs, done_cnt);
        end
        $display("FINAL screen=%0d main=%b eng_runs=%0d done=%0d",
                 screen_id, main_active, eng_runs, done_cnt);
        if (screen_id == 4'd0 && eng_runs >= 1) $display("SELFCHECK: PASS");
        else $display("SELFCHECK: FAIL");
        $finish;
    end

endmodule
