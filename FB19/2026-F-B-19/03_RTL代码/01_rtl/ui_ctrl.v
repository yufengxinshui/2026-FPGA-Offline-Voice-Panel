`timescale 1ns / 1ps
// UI 控制器（P3）：优先级链/计时不变；主页面与消息页均输出显示列表
// 优先级：歧义确认 > 静默 > 场景执行中 > 临时消息(1.5s) > 唤醒待命页(window_open) > 回主界面 > 主界面
// 语音状态：识别中(voice_state 4~7) / 已执行(voice_event 后 2s) / 待机
module ui_ctrl #(
    parameter integer IDLE_MS       = 10000,
    parameter integer MSG_MS        = 1500,
    parameter integer SCENE_HOLD_MS = 200
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        tick_1ms,

    input  wire        ui_msg_valid,
    input  wire [3:0]  ui_msg,
    input  wire [1:0]  manual_kind,
    input  wire        activity,

    input  wire [7:0]  last_voice_cmd,
    input  wire        silent_active,
    input  wire [3:0]  silent_sec,
    input  wire        confirm_pending,
    input  wire [2:0]  confirm_sel,
    input  wire        confirm_kind,
    input  wire        scene_busy,
    input  wire        scene_start,
    input  wire        scene_done,
    input  wire [3:0]  lock_status,
    input  wire        wake_mode,
    input  wire        window_open,   // 10s 唤醒窗口当前是否打开（驱动唤醒待命页）
    input  wire        voice_mode,     // 1=降噪，0=灵敏
    input  wire        voice_off,      // 1=语音通道关闭（主页面标记）

    input  wire [3:0]  voice_state,
    input  wire        voice_event,

    // 主页面字段
    input  wire [1:0]  scene,
    input  wire [1:0]  light_level,
    input  wire [1:0]  fan_level,
    input  wire        socket_on,
    input  wire        mute,
    input  wire [7:0]  rtc_hour_bcd,
    input  wire [7:0]  rtc_min_bcd,
    input  wire [7:0]  rtc_sec_bcd,

    // RTC 定时设置/倒计时页（M9-RTC）
    input  wire        rtc_settings_active,
    input  wire        rtc_edit_enable,
    input  wire [7:0]  rtc_edit_hour,
    input  wire [7:0]  rtc_edit_min,
    input  wire [7:0]  rtc_edit_sec,
    input  wire [1:0]  rtc_edit_scene,
    input  wire        rtc_cal_active,
    input  wire [7:0]  rtc_cal_hour,
    input  wire [7:0]  rtc_cal_min,
    input  wire [7:0]  rtc_cal_sec,
    input  wire        rtc_countdown_active,
    input  wire [3:0]  rtc_countdown_sec,
    input  wire [1:0]  rtc_countdown_scene,

    // 渲染/显示握手（按 main_active 在 system_core 选择 gfx/text）
    input  wire        render_busy,
    input  wire        render_done,
    input  wire        display_busy,

    output reg  [4:0]  screen_id,
    output wire        main_active,

    // 主页面显示列表
    output wire        main_glyph_we,
    output wire [6:0]  main_glyph_waddr,
    output wire [23:0] main_glyph_wdata,
    output wire        main_rect_we,
    output wire [4:0]  main_rect_waddr,
    output wire [26:0] main_rect_wdata,
    output wire        main_refresh_req,

    // 消息页显示列表
    output wire        msg_glyph_we,
    output wire [6:0]  msg_glyph_waddr,
    output wire [23:0] msg_glyph_wdata,
    output wire        msg_rect_we,
    output wire [4:0]  msg_rect_waddr,
    output wire [26:0] msg_rect_wdata,
    output wire        msg_refresh_req
);

    localparam [4:0] SCR_MAIN     = 5'd0;
    localparam [4:0] SCR_VOICE    = 5'd1;
    localparam [4:0] SCR_MANUAL   = 5'd2;
    localparam [4:0] SCR_UNRECOG  = 5'd3;
    localparam [4:0] SCR_ABNORMAL = 5'd4;
    localparam [4:0] SCR_SILENT   = 5'd5;
    localparam [4:0] SCR_CONFIRM  = 5'd6;
    localparam [4:0] SCR_SCENE    = 5'd7;
    localparam [4:0] SCR_STORAGE  = 5'd8;
    localparam [4:0] SCR_CANCEL   = 5'd9;
    localparam [4:0] SCR_RTCERR   = 5'd10;
    localparam [4:0] SCR_SETTINGS = 5'd11;   // M9-RTC 定时设置页
    localparam [4:0] SCR_COUNTDOWN= 5'd12;   // M9-RTC 倒计时页
    localparam [4:0] SCR_CALTIME  = 5'd13;   // M9-RTC 校时页
    localparam [4:0] SCR_MANUAL_LOCK = 5'd14; // 手动锁拒绝页（锁图标＋手动模式）
    localparam [4:0] SCR_WAKE     = 5'd15;   // 唤醒待命页（鸽子＋请吩咐，随唤醒窗口开合）
    localparam [4:0] SCR_SNAP     = 5'd16;   // r17.17 保存提示页（0 键，左图右文）

    localparam [3:0] MSG_NONE       = 4'd0;
    localparam [3:0] MSG_LAST_VOICE = 4'd1;
    localparam [3:0] MSG_MANUAL     = 4'd2;
    localparam [3:0] MSG_UNRECOG    = 4'd3;
    localparam [3:0] MSG_ABNORMAL   = 4'd4;
    localparam [3:0] MSG_SILENT     = 4'd5;
    localparam [3:0] MSG_CONFIRM    = 4'd6;
    localparam [3:0] MSG_SCENE_BUSY = 4'd7;
    localparam [3:0] MSG_STORAGE    = 4'd8;
    localparam [3:0] MSG_CANCEL     = 4'd9;
    localparam [3:0] MSG_BACK_MAIN  = 4'd10;
    localparam [3:0] MSG_RTC_ERR    = 4'd11;
    localparam [3:0] MSG_MANUAL_LOCK = 4'd12;
    localparam [3:0] MSG_SNAP       = 4'd13;  // r17.17 0 键保存提示

    // system_core 尚未接入 RTC UI 输入时为 Z；按 0 处理，避免 X 进入显示列表
    wire        rtc_settings_active_s = (rtc_settings_active === 1'b1);
    wire        rtc_countdown_active_s= (rtc_countdown_active === 1'b1);
    wire        rtc_edit_enable_s     = rtc_settings_active_s ? (rtc_edit_enable === 1'b1) : 1'b0;
    wire [7:0]  rtc_edit_hour_s       = rtc_settings_active_s ? rtc_edit_hour : 8'd0;
    wire [7:0]  rtc_edit_min_s        = rtc_settings_active_s ? rtc_edit_min  : 8'd0;
    wire [7:0]  rtc_edit_sec_s        = rtc_settings_active_s ? rtc_edit_sec  : 8'd0;
    wire        rtc_cal_active_s      = (rtc_cal_active === 1'b1);
    wire [7:0]  rtc_cal_hour_s        = rtc_cal_active_s ? rtc_cal_hour : 8'd0;
    wire [7:0]  rtc_cal_min_s         = rtc_cal_active_s ? rtc_cal_min  : 8'd0;
    wire [7:0]  rtc_cal_sec_s         = rtc_cal_active_s ? rtc_cal_sec  : 8'd0;
    wire [1:0]  rtc_edit_scene_s      = rtc_settings_active_s ? rtc_edit_scene : 2'd0;
    wire [3:0]  rtc_countdown_sec_s   = rtc_countdown_active_s ? rtc_countdown_sec : 4'd0;
    wire [1:0]  rtc_countdown_scene_s = rtc_countdown_active_s ? rtc_countdown_scene : 2'd0;

    reg [13:0] idle_ms;
    reg [10:0] trans_ms;
    reg [4:0]  trans_screen;
    reg [1:0]  manual_kind_r;
    reg        force_main;

    // 场景进度：从 scene_start 起按 20ms 一档计到 20 档，与场景时序同步；
    // scene_done 时强制满格并保持 SCENE_HOLD_MS，避免切页早于进度条铺满。
    reg [4:0]  scene_step;
    reg [4:0]  scene_ms20;
    reg [13:0] scene_hold_ms;
    wire       scene_hold_clr = ui_msg_valid && (ui_msg != MSG_SCENE_BUSY);
    wire       scene_page     = scene_busy || scene_done || (scene_hold_ms != 14'd0);

    assign main_active = (screen_id == SCR_MAIN);
    wire main_rst_n = rst_n && main_active;
    wire msg_rst_n  = rst_n && !main_active;

    // 语音状态显示：识别中(500ms 保持) / 已执行(2s) / 待机
    reg [10:0] voice_done_ms;
    reg [10:0] voice_busy_ms;
    reg [1:0]  voice_disp;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            voice_done_ms <= 11'd0;
            voice_busy_ms <= 11'd0;
        end else begin
            if (voice_event) begin
                voice_done_ms <= 11'd2000;
                voice_busy_ms <= 11'd0;
            end else begin
                if (voice_state >= 4'd4 && voice_state <= 4'd7) begin
                    voice_busy_ms <= 11'd500;
                end else if (tick_1ms && voice_busy_ms != 11'd0) begin
                    voice_busy_ms <= voice_busy_ms - 11'd1;
                end
                if (tick_1ms && voice_done_ms != 11'd0) begin
                    voice_done_ms <= voice_done_ms - 11'd1;
                end
            end
        end
    end

    always @(*) begin
        if (voice_done_ms != 11'd0) begin
            voice_disp = 2'd2;   // 已执行（优先，避免连续事件时抖动）
        end else if (voice_busy_ms != 11'd0) begin
            voice_disp = 2'd1;   // 识别中
        end else begin
            voice_disp = 2'd0;   // 待机
        end
    end

    // 场景进度/保持计时
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scene_step    <= 5'd0;
            scene_ms20    <= 5'd0;
            scene_hold_ms <= 14'd0;
        end else if (scene_start) begin
            scene_step    <= 5'd0;
            scene_ms20    <= 5'd0;
            scene_hold_ms <= 14'd0;
        end else if (scene_hold_clr) begin
            // 新高优先级消息（手动页/语音结果等）立即接管，不吃场景保持时间
            scene_hold_ms <= 14'd0;
        end else if (scene_done) begin
            scene_step    <= 5'd20;
            scene_ms20    <= 5'd0;
            scene_hold_ms <= SCENE_HOLD_MS[13:0];
        end else begin
            if (scene_busy && tick_1ms) begin
                if (scene_ms20 >= 5'd19) begin
                    scene_ms20 <= 5'd0;
                    if (scene_step < 5'd20) scene_step <= scene_step + 5'd1;
                end else begin
                    scene_ms20 <= scene_ms20 + 5'd1;
                end
            end
            if (scene_hold_ms != 14'd0 && tick_1ms) begin
                scene_hold_ms <= scene_hold_ms - 14'd1;
            end
        end
    end

    // 主页面：12x12 显示列表
    ui_status_screen u_main (
        .clk          (clk),
        .rst_n        (main_rst_n),
        .scene        (scene),
        .light_level  (light_level),
        .fan_level    (fan_level),
        .socket_on    (socket_on),
        .mute         (mute),
        .rtc_hour_bcd (rtc_hour_bcd),
        .rtc_min_bcd  (rtc_min_bcd),
        .rtc_sec_bcd  (rtc_sec_bcd),
        .lock_on      (|lock_status),
        .wake_mode    (wake_mode),
        .voice_mode   (voice_mode),
        .voice_off    (voice_off),
        .last_voice_cmd(last_voice_cmd),
        .glyph_we     (main_glyph_we),
        .glyph_waddr  (main_glyph_waddr),
        .glyph_wdata  (main_glyph_wdata),
        .rect_we      (main_rect_we),
        .rect_waddr   (main_rect_waddr),
        .rect_wdata   (main_rect_wdata),
        .refresh_req  (main_refresh_req),
        .render_busy  (render_busy),
        .render_done  (render_done),
        .display_busy (display_busy)
    );

    // 消息页：显示列表（P3）
    ui_message_screen u_msg (
        .clk            (clk),
        .rst_n          (msg_rst_n),
        .screen_id      (screen_id),
        .manual_kind    (manual_kind_r),
        .last_voice_cmd (last_voice_cmd),
        .light_level    (light_level),
        .fan_level      (fan_level),
        .socket_on      (socket_on),
        .mute           (mute),
        .silent_sec     (silent_sec),
        .confirm_sel    (confirm_sel),
        .confirm_kind   (confirm_kind),
        .scene          (scene),
        .scene_step     (scene_step),
        .rtc_settings_active (rtc_settings_active_s),
        .rtc_edit_enable     (rtc_edit_enable_s),
        .rtc_edit_hour       (rtc_edit_hour_s),
        .rtc_edit_min        (rtc_edit_min_s),
        .rtc_edit_sec        (rtc_edit_sec_s),
        .rtc_edit_scene      (rtc_edit_scene_s),
        .rtc_cal_active      (rtc_cal_active_s),
        .rtc_cal_hour        (rtc_cal_hour_s),
        .rtc_cal_min         (rtc_cal_min_s),
        .rtc_cal_sec         (rtc_cal_sec_s),
        .rtc_countdown_active(rtc_countdown_active_s),
        .rtc_countdown_sec   (rtc_countdown_sec_s),
        .rtc_countdown_scene (rtc_countdown_scene_s),
        .glyph_we       (msg_glyph_we),
        .glyph_waddr    (msg_glyph_waddr),
        .glyph_wdata    (msg_glyph_wdata),
        .rect_we        (msg_rect_we),
        .rect_waddr     (msg_rect_waddr),
        .rect_wdata     (msg_rect_wdata),
        .refresh_req    (msg_refresh_req),
        .render_busy    (render_busy),
        .render_done    (render_done),
        .display_busy   (display_busy)
    );

    // ------------------------------------------------------------
    // 优先级/计时（与 M5 版本完全一致）
    // ------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            idle_ms      <= IDLE_MS[13:0];
            trans_ms     <= 11'd0;
            trans_screen <= SCR_MAIN;
            manual_kind_r<= 2'd0;
            force_main   <= 1'b1;
            screen_id    <= SCR_MAIN;
        end else begin
            if (tick_1ms) begin
                if (idle_ms != 14'd0) idle_ms <= idle_ms - 14'd1;
                if (trans_ms != 11'd0) trans_ms <= trans_ms - 11'd1;
            end

            if (tick_1ms && (idle_ms == 14'd1)) begin
                force_main <= 1'b1;
                trans_ms   <= 11'd0;
            end

            if (activity) begin
                idle_ms    <= IDLE_MS[13:0];
                force_main <= 1'b0;
            end

            if (ui_msg_valid) begin
                case (ui_msg)
                    MSG_LAST_VOICE: begin
                        trans_screen <= SCR_VOICE;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_MANUAL: begin
                        trans_screen  <= SCR_MANUAL;
                        trans_ms      <= MSG_MS[10:0];
                        manual_kind_r <= manual_kind;
                    end
                    MSG_UNRECOG: begin
                        trans_screen <= SCR_UNRECOG;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_ABNORMAL: begin
                        trans_screen <= SCR_ABNORMAL;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_SILENT: begin
                        trans_screen <= SCR_SILENT;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_CONFIRM: begin
                        trans_screen <= SCR_CONFIRM;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_SCENE_BUSY: begin
                        trans_screen <= SCR_SCENE;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_STORAGE: begin
                        trans_screen <= SCR_STORAGE;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_CANCEL: begin
                        trans_screen <= SCR_CANCEL;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_BACK_MAIN: begin
                        force_main <= 1'b1;
                        trans_ms   <= 11'd0;
                    end
                    MSG_RTC_ERR: begin
                        trans_screen <= SCR_RTCERR;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_MANUAL_LOCK: begin
                        trans_screen <= SCR_MANUAL_LOCK;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    MSG_SNAP: begin
                        trans_screen <= SCR_SNAP;
                        trans_ms     <= MSG_MS[10:0];
                    end
                    default: ;
                endcase
            end

`ifdef M8_MAIN_FORCE
            screen_id <= SCR_MAIN;
`else
            if (rtc_cal_active_s) begin
                // 校时页优先于其余消息页
                screen_id <= SCR_CALTIME;
            end else if (rtc_settings_active_s) begin
                // 定时设置页优先于倒计时与所有临时/确认/静默页面
                screen_id <= SCR_SETTINGS;
            end else if (rtc_countdown_active_s) begin
                // 倒计时页不得被普通临时消息或语音静默页遮盖
                screen_id <= SCR_COUNTDOWN;
            end else if (confirm_pending) begin
                screen_id <= SCR_CONFIRM;
            end else if (silent_active) begin
                screen_id <= SCR_SILENT;
            end else if (scene_page) begin
                screen_id <= SCR_SCENE;
            end else if (trans_ms != 11'd0) begin
                screen_id <= trans_screen;
            end else if (window_open) begin
                // 唤醒窗口打开且无更高优先级页面：常驻「请吩咐」待命页；
                // 窗口内 1.5s 执行窗/确认/静默/场景页结束后自动回落到本页，
                // 窗口关闭（window_open=0）后自动回主界面。
                screen_id <= SCR_WAKE;
            end else if (force_main) begin
                screen_id <= SCR_MAIN;
            end else begin
                screen_id <= SCR_MAIN;
            end
`endif
        end
    end

endmodule
