// ============================================================================
// 答辩导读：128x64 图形界面合成与刷新调度器，同一份逻辑可驱动 ST7920 串行/并行和 SSD1309。
// 快照机制：WAIT_UPDATE 锁存完整 view_t；一帧内只读 snapshot，避免刷新中途状态变化造成画面撕裂。
// 画面生成：业务状态先映射为文字/数字字模，再按坐标生成显存字节；中文字库独立于业务控制代码。
// 刷新状态机：复位与上电等待 -> 初始化命令 -> 等待变化 -> 设置地址 -> 写完整帧 -> 打开图形显示。
// 后端复用：LCD_MODE 选择三种传输后端，valid/ready 屏蔽接口差异，上层画面算法无需关心位级时序。
// OLED 特殊处理：OLED_GATHER 将纵向位流按页组装，OLED_FETCH 给同步字模 ROM 留出读取周期。
// 答辩重点：首帧完整写入后才开启显示，且仅在状态变化且刷新间隔到达时启动新帧。
// 验证入口：tb_panel_lcd 与 tb_panel_oled 检查首屏、刷新、像素输出和不同显示后端。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
`include "device_feedback.svh"

// 将同一份状态快照绘制到 ST7920 或 SSD1309 显存。
// 状态变化后启动一帧，并在整帧期间使用一致的快照，避免画面前后不一致。
module panel_lcd #(
    parameter bit ASYNC_VIEW = 0,
    parameter bit ENABLE_BRIGHTNESS = 0,
    parameter bit ENABLE_SYSTEM_STATUS = 0,
    parameter bit ENABLE_NAV = 0,
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer LCD_SCK_HZ = `PANEL_LCD_SCK_HZ,
    parameter integer LCD_MODE = `PANEL_LCD_MODE,
    parameter integer REFRESH_MS = `PANEL_LCD_REFRESH_MS,
    parameter bit SHOW_SCHEDULE = 0,
    parameter bit SHOW_REVIEW = 0,
    parameter bit SHOW_TUNING = 0,
    parameter bit PRIORITY_ASR_FAULT = 0,
    parameter bit EXPLICIT_PARAMETER_STATE = 0,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS
) (
    input wire source_clk, source_rst,
    input wire [1:0] oled_brightness,
    input wire speech_enabled,asr_config_synced,
    input wire [2:0] store_reason,
    input wire [1:0] key_page,
    input wire [5:0] oled_nav,
    input wire [1:0] speech_phase,
    input wire manual_key_protect_active, manual_key_badge_hidden,
    input wire voice_action_animation,
    input wire [1:0] living_level,
    input wire [3:0] room_relays,
    input  wire clk, rst,
    input wire [2:0] scene,
    input wire [1:0] light_level, fan_level,
    input  wire socket_on, muted, scene_busy,
    input  wire [3:0] ui_status,
    input  wire [5:0] last_voice,
    input  wire [6:0] confirm_mask,
    input  wire confirm_open,
    input  wire confirm_pending, quiet_active, store_error, time_valid,
    input wire parameter_wait, parameter_is_fan,
    input  wire voice_awake,
    input  wire wake_required,
    input  wire [23:0] time_bcd,
    input  wire [2:0] fan_feedback_status,
    input  wire [3:0] fan_feedback_reason,
    input  wire fan_rpm_valid,
    input  wire [15:0] fan_rpm,
    input wire calendar_valid,
    input wire [1:0] setup_mode, setup_slot, setup_field, setup_scene,
    input wire [2:0] scheduled_scene,
    input wire [4:0] setup_target, scheduled_label_action,
    input wire [23:0] setup_time,
    input wire setup_enabled,
    input wire [3:0] seconds_left,
    input wire [1:0] review_mode, review_device,
    input wire review_number_valid,
    input wire [8:0] review_number,
    input wire [5:0] review_word,
    input wire [6:0] review_trials, review_attempts,
    input wire review_noisy, review_listening,
    input wire tune_active,
    input wire [3:0] tune_field,
    input wire [7:0] tune_value,
    input wire [1:0] tune_status,
    output wire lcd_cs, lcd_sck, lcd_sid, lcd_rst_n,
    output wire [7:0] lcd_db
);
    localparam integer RESET_CYCLES = CLK_HZ / 100;
    localparam integer BOOT_CYCLES = CLK_HZ / 25;
    localparam integer START_W = $clog2(BOOT_CYCLES + 1);
    localparam integer REFRESH_CYCLES = REFRESH_MS * (CLK_HZ / 1000);
    reg [$clog2(REFRESH_CYCLES + 2)-1:0] refresh_left;
    typedef enum logic [4:0] {
        RESET_LCD, STARTUP, INIT, WAIT_UPDATE, SET_Y, SET_X, PIXELS, SHOW_GRAPHICS,
        OLED_GATHER, OLED_DATA, OLED_COLUMN, OLED_FETCH, C_SAMPLE, C_RENDER, OLED_CONTRAST, OLED_CONTRAST_VALUE, OLED_BLANK
    } state_t;
    typedef struct packed {
        logic speech,asr_synced,feedback;
        logic [1:0] brightness;
        logic [2:0] store_reason;
        logic [1:0] motion;
        logic [1:0] key_page;
        logic [5:0] nav;
        logic [1:0] speech_phase;
        logic action_animation, manual_badge, manual_badge_hidden;
        logic [2:0] scene;
        logic [1:0] light, fan, living;
        logic [3:0] relays;
        logic socket_on, muted, busy;
        logic [3:0] status;
        logic [5:0] last_voice;
        logic [6:0] confirm_mask;
        logic confirm_open;
        logic confirm_pending, quiet, store_error, time_valid;
        logic parameter_wait, parameter_is_fan;
        logic [23:0] time_bcd;
        logic [2:0] fan_feedback;
        logic [3:0] fan_reason;
        logic rpm_valid;
        logic [15:0] rpm;
        logic calendar_valid, setup_enabled;
        logic [1:0] setup_mode, setup_slot, setup_field, setup_scene;
        logic [2:0] scheduled_scene;
        logic [4:0] setup_target, scheduled_label_action;
        logic [23:0] setup_time;
        logic [3:0] seconds_left;
        logic [1:0] review_mode, review_device;
        logic review_number_valid;
        logic [8:0] review_number;
        logic [5:0] review_word;
        logic [6:0] review_trials, review_attempts;
        logic review_noisy, review_listening;
        logic tune_active;
        logic [3:0] tune_field;
        logic [7:0] tune_value;
        logic [1:0] tune_status;
        logic voice_awake;
        logic wake_required;
    } view_t;

    // C 版 UI：首页 0、唤醒 1、确认 2、异常 3。
    localparam [1:0] C_HOME = 2'd0, C_WAKE = 2'd1, C_CONFIRM = 2'd2, C_ERROR = 2'd3;

    localparam [2:0] C_DETAIL = 3'd4;
    // New OLED renders ordinary operation feedback within the selected page.
    function automatic bit oled_inline_status(input [3:0] status);
        case (status)
            `UI_HOME, `UI_OK, `UI_BUSY, `UI_CANCELLED, `UI_MANUAL, `UI_SCHEDULED:
                oled_inline_status=1;
            default: oled_inline_status=0;
        endcase
    endfunction

    function automatic [2:0] c_page_view(input view_t v);
        if (v.tune_active || v.setup_mode != 0 || v.review_mode != 0 ||
            (SHOW_SCHEDULE && !(LCD_MODE==2 && (v.confirm_pending || v.status == `UI_CONFIRM)) &&
             ((LCD_MODE!=2 && v.status == `UI_SCHEDULED) || v.seconds_left != 0)))
            c_page_view = C_DETAIL;
        // OLED errors and parameter prompts overlay the current page. The
        // legacy full-page fault and dialogue layouts remain for ST7920 only.
        else if (LCD_MODE==2) c_page_view = C_HOME;
        else if (v.status == `UI_VOICE_FAULT || v.status == `UI_UNKNOWN || v.status == `UI_UNSUPPORTED ||
                 v.status == `UI_QUIET || (LCD_MODE!=2 && (v.status == `UI_MANUAL || v.status == `UI_BUSY)) ||
                 v.status == `UI_BAD_LEVEL ||
                 v.status == `UI_NO_ACTION || v.status == `UI_PARAM_TIMEOUT ||
                 v.fan_feedback == `FB_FAULT || v.store_error)
            c_page_view = C_ERROR;
        else if (v.confirm_pending || v.status == `UI_CONFIRM) c_page_view = C_CONFIRM;
        else if (LCD_MODE!=2 && v.voice_awake && v.wake_required && (v.status == `UI_HOME || v.status == `UI_OK)) c_page_view = C_WAKE;
        else c_page_view = C_HOME;
    endfunction


    view_t now_view, snapshot, source_view;
    reg need_first_frame;
    function automatic [2:0] oled_normal_page(input view_t v);
        if (v.tune_active || v.review_mode != 0 || v.seconds_left != 0)
            oled_normal_page = 3'd7;
        else if (v.setup_mode==1) oled_normal_page = 3'd4;
        else if (v.setup_mode==2 || v.setup_mode==3) oled_normal_page = 3'd5;
        else oled_normal_page = {1'b0,v.key_page};
    endfunction
    localparam integer OLED_ANIM_TICKS = (CLK_HZ/40 > 0) ? CLK_HZ/40 : 1;
    localparam integer OLED_ANIM_W = $clog2(OLED_ANIM_TICKS+1);
    reg [OLED_ANIM_W-1:0] oled_anim_left;
    // Six frame-latched poses; final poses provide a small overshoot before settling.
    reg [2:0] oled_pose;
    reg [1:0] oled_icon_phase;
    reg [6:0] oled_tab_x, oled_scene_x;
    reg [5:0] oled_scene_y;
    wire [2:0] oled_page_now = oled_normal_page(now_view);
    wire [2:0] oled_page_old = oled_normal_page(snapshot);
    wire oled_page_jump = !need_first_frame && oled_page_now != 7 &&
      (oled_page_old != oled_page_now ||
       (oled_page_now==3 && (ENABLE_NAV ? now_view.nav[5:3]!=snapshot.nav[5:3] : now_view.scene!=snapshot.scene)));
    wire oled_anim_step = oled_pose!=0 && oled_anim_left==0;
    wire [2:0] oled_pose_next = oled_page_now==7 ? 3'd0 :
      oled_page_jump ? 3'd5 : oled_anim_step ? oled_pose-3'd1 : oled_pose;
    wire [6:0] oled_tab_goal = oled_tab_center(oled_page_now);
    reg [6:0] oled_tab_offset,oled_scene_pose_x;
    reg [5:0] oled_scene_pose_y;
    always @* begin
      case(oled_pose_next)
        5:begin oled_tab_offset=oled_tab_goal+7'd9; oled_scene_pose_x=7'd66; oled_scene_pose_y=6'd25; end
        4:begin oled_tab_offset=oled_tab_goal+7'd4; oled_scene_pose_x=7'd60; oled_scene_pose_y=6'd22; end
        3:begin oled_tab_offset=oled_tab_goal-7'd2; oled_scene_pose_x=7'd53; oled_scene_pose_y=6'd19; end
        2:begin oled_tab_offset=oled_tab_goal-7'd1; oled_scene_pose_x=7'd55; oled_scene_pose_y=6'd20; end
        1:begin oled_tab_offset=oled_tab_goal+7'd1; oled_scene_pose_x=7'd57; oled_scene_pose_y=6'd22; end
        default:begin oled_tab_offset=oled_tab_goal; oled_scene_pose_x=7'd56; oled_scene_pose_y=6'd22; end
      endcase
    end

    state_t state;
    reg [6:0] render_x;
    reg [5:0] render_y;
    // Four listening/scene activity dots, sampled with the rest of the display frame.
    localparam integer ANIM_TICKS = CLK_HZ / 8;
    reg [$clog2(ANIM_TICKS+1)-1:0] anim_ticks;
    reg [1:0] motion;
    always @(posedge clk) begin
        if (rst) begin anim_ticks<=0; motion<=0; end
        else if (anim_ticks==ANIM_TICKS-1) begin anim_ticks<=0; motion<=motion+1'b1; end
        else anim_ticks<=anim_ticks+1'b1;
    end
    if(ASYNC_VIEW) begin : view_cdc
        view_t held, received;
        reg request=0,ack=0;
        (* ASYNC_REG="TRUE" *) reg [1:0] ack_sync=0,request_sync=0;
        always @(posedge source_clk) begin
            if(source_rst) begin request<=0;ack_sync<=0;held<='0;end
            else begin
                ack_sync<={ack_sync[0],ack};
                if(request==ack_sync[1] && held!=source_view) begin held<=source_view;request<=!request;end
            end
        end
        always @(posedge clk) begin
            if(rst) begin ack<=0;request_sync<=0;received<='0;end
            else begin
                request_sync<={request_sync[0],request};
                if(request_sync[1]!=ack) begin received<=held;ack<=request_sync[1];end
            end
        end
        always @* begin now_view=received;now_view.feedback=0;now_view.motion=(received.speech_phase!=0 || received.action_animation || received.fan!=0 || received.busy || (received.voice_awake && received.wake_required)) ? motion : 0;end
    end else begin : synchronous_view
        always @* begin now_view=source_view;now_view.feedback=0;now_view.motion=(source_view.speech_phase!=0 || source_view.action_animation || source_view.fan!=0 || source_view.busy || (source_view.voice_awake && source_view.wake_required)) ? motion : 0;end
    end
    assign source_view = {ENABLE_SYSTEM_STATUS ? speech_enabled : 1'b1, ENABLE_SYSTEM_STATUS ? asr_config_synced : 1'b1,1'b0, ENABLE_BRIGHTNESS ? oled_brightness : 2'd1, store_reason, 2'b00, key_page, (ENABLE_NAV ? oled_nav : 6'd0), (LCD_MODE==2 ? speech_phase : 2'd0), (LCD_MODE==2 && voice_action_animation===1'b1), (LCD_MODE==2 && manual_key_protect_active===1'b1), (LCD_MODE==2 && manual_key_badge_hidden===1'b1), scene, light_level, fan_level, living_level, room_relays, socket_on, muted, scene_busy,
                       ui_status, last_voice, confirm_mask, confirm_open, confirm_pending, quiet_active,
                       store_error, time_valid,
                       EXPLICIT_PARAMETER_STATE ? parameter_wait : ui_status==`UI_WAIT_NUMBER,
                       EXPLICIT_PARAMETER_STATE ? parameter_is_fan : last_voice==`CMD_FAN_SET,
                       time_valid ? time_bcd : 24'd0,
                       fan_feedback_status, fan_feedback_reason,
                       fan_rpm_valid, fan_rpm_valid ? fan_rpm : 16'd0,
                       SHOW_SCHEDULE ? {calendar_valid, setup_enabled, setup_mode, setup_slot,
                                        setup_field, setup_scene, scheduled_scene, setup_target, scheduled_label_action, setup_time,
                                        seconds_left} : 51'd0,
                       SHOW_REVIEW ? {review_mode, review_device, review_number_valid, review_number,
                                      review_word, review_trials, review_attempts, review_noisy,
                                      review_listening} : 36'd0,
                       SHOW_TUNING && tune_active ? {tune_active, tune_field, tune_value, tune_status} : 15'd0,
                       voice_awake, wake_required};
    wire [2:0] c_page = c_page_view(snapshot);
    wire asr_fault_notice=LCD_MODE==2 && PRIORITY_ASR_FAULT && snapshot.status==`UI_VOICE_FAULT;
    wire confirm_modal=LCD_MODE==2 && !asr_fault_notice && snapshot.confirm_pending && |snapshot.confirm_mask;
    // The manual-priority label belongs only to the unobstructed dashboard.
    wire oled_manual_home=LCD_MODE==2 && c_page==C_HOME && snapshot.key_page==0 &&
        snapshot.setup_mode==0 && snapshot.review_mode==0 && !snapshot.tune_active &&
        snapshot.seconds_left==0 && !confirm_modal && !asr_fault_notice && snapshot.speech_phase==0;
    // Keep intentional editor/RTC warning screens out of voice prompt routing.
    // Named confirmation wins when it is active, including during a warning.
    wire notice_context = LCD_MODE==2 && !confirm_modal && !snapshot.tune_active &&
                          snapshot.review_mode==0 && snapshot.setup_mode==0 &&
                          snapshot.seconds_left==0 || asr_fault_notice;
    // An accepted gear prompt owns the modal even during the RTC prewarning.
    wire notice_parameter = LCD_MODE==2 && !confirm_modal && !asr_fault_notice &&
        snapshot.parameter_wait && !snapshot.quiet;
    wire notice_alert = notice_context && !notice_parameter &&
        (snapshot.store_error || snapshot.fan_feedback==`FB_FAULT ||
         snapshot.status==`UI_VOICE_FAULT || snapshot.status==`UI_UNKNOWN || snapshot.status==`UI_UNSUPPORTED ||
         snapshot.status==`UI_QUIET || snapshot.status==`UI_BAD_LEVEL ||
         snapshot.status==`UI_NO_ACTION || snapshot.status==`UI_PARAM_TIMEOUT ||
         snapshot.status==`UI_BUSY || snapshot.status==`UI_CANCELLED ||
         snapshot.status==`UI_CONFIRM ||
         (snapshot.status==`UI_MANUAL && !snapshot.manual_badge && oled_manual_home));
    wire notice_modal=notice_parameter || notice_alert;
    wire manual_badge_visible=oled_manual_home && snapshot.manual_badge &&
        !snapshot.manual_badge_hidden && !notice_modal;
    function automatic bit notice_inner(input [6:0] px,input [5:0] py);
        notice_inner=px>=8 && px<=119 && py>=8 && py<=43;
    endfunction
    function automatic bit confirm_modal_inner(input [6:0] px,input [5:0] py);
        confirm_modal_inner=px>=5 && px<=122 && py>=3 && py<=61;
    endfunction
    function automatic [2:0] underlying_confirm_page(input view_t v);
        view_t base;
        begin
            base=v;
            base.confirm_pending=0;
            base.status=`UI_HOME;
            underlying_confirm_page=c_page_view(base);
        end
    endfunction
    wire [2:0] confirm_background_page=underlying_confirm_page(snapshot);
    // 常驻模式下 voice_awake 恒为 1（用于适配器常载全词表），但界面不应显示唤醒页/活动点。
    wire wake_ui = snapshot.voice_awake && snapshot.wake_required;
    reg [START_W-1:0] timer;
    reg [4:0] init_step;
    reg [6:0] oled_x;
    reg [7:0] oled_pixels;
    reg graphics_on;
    reg oled_switch_page;
    // A whole page is flushed while hidden; keep same-page animations visible.
    wire oled_page_changed = ((now_view.speech_phase!=0)!=(snapshot.speech_phase!=0)) ||
        c_page_view(now_view) != c_page_view(snapshot) ||
        oled_page_now != oled_page_old ||
        now_view.setup_mode != snapshot.setup_mode ||
        now_view.review_mode != snapshot.review_mode ||
        now_view.confirm_pending != snapshot.confirm_pending ||
        now_view.parameter_wait != snapshot.parameter_wait ||
        (now_view.parameter_wait && now_view.parameter_is_fan != snapshot.parameter_is_fan) ||
        (now_view.confirm_pending && (now_view.confirm_mask != snapshot.confirm_mask ||
                                      now_view.confirm_open != snapshot.confirm_open));
    reg [5:0] y;
    reg [3:0] byte_column;
    wire [2:0] column = render_x[6:4];
    wire [3:0] render_byte_column = render_x[6:3];
    reg [7:0] value;
    wire ready;
    wire valid = state == INIT || state == SET_Y || state == SET_X ||
                 state == OLED_CONTRAST || state == OLED_CONTRAST_VALUE || state == OLED_BLANK ||
                 state == PIXELS || state == SHOW_GRAPHICS || state == OLED_DATA || state == OLED_COLUMN;

    assign lcd_rst_n = !rst && state != RESET_LCD;
    if (LCD_MODE == 1) begin : parallel_panel
        st7920_parallel_tx #(.CLK_HZ(CLK_HZ)) tx (
            .clk(clk), .rst(rst), .valid(valid), .is_data(state == PIXELS), .value(value),
            .ready(ready), .lcd_rs(lcd_cs), .lcd_e(lcd_sck), .lcd_rw(lcd_sid), .lcd_db(lcd_db)
        );
    end else if (LCD_MODE == 2) begin : oled_panel
        wire dc;
        assign lcd_db = {7'd0, dc}; // OLED 模式下 J5-17 用作数据与命令选择信号 DC。
        ssd1309_tx #(.CLK_HZ(CLK_HZ), .LCD_SCK_HZ(LCD_SCK_HZ)) tx (
            .clk(clk), .rst(rst), .valid(valid), .is_data(state == OLED_DATA), .value(value),
            .ready(ready), .cs_n(lcd_cs), .sck(lcd_sck), .mosi(lcd_sid), .dc(dc)
        );
    end else begin : serial_panel
        assign lcd_db = 0;
        st7920_tx #(.CLK_HZ(CLK_HZ), .LCD_SCK_HZ(LCD_SCK_HZ)) tx (
            .clk(clk), .rst(rst), .valid(valid), .is_data(state == PIXELS), .value(value),
            .ready(ready), .lcd_cs(lcd_cs), .lcd_sck(lcd_sck), .lcd_sid(lcd_sid)
        );
    end

    `include "panel_lcd_glyphs.svh"
    `include "panel_ui_icons.svh"
    `include "panel_ui_c_base.svh"

    reg [7:0] ui_fb [0:1023];
    reg [7:0] render_accum;
    reg [1:0] contrast_applied,contrast_target;
    reg sampled_pixel;
    reg [6:0] sampled_x;
    reg [5:0] sampled_y;
    wire [3:0] scene_icon_id = snapshot.scene == `SCENE_SLEEP ? 4'd1 :
                               snapshot.scene == `SCENE_AWAY ? 4'd2 : 4'd0;
    wire [3:0] status_icon_id = c_page == C_WAKE ? 4'd5 :
                               c_page == C_CONFIRM ? 4'd6 :
                               c_page == C_ERROR || snapshot.store_error ? 4'd7 :
                               snapshot.status == `UI_BUSY || snapshot.status == `UI_WAIT_NUMBER ? 4'd6 :
                               snapshot.status == `UI_MANUAL || snapshot.status == `UI_UNKNOWN ||
                               snapshot.status == `UI_QUIET || snapshot.status == `UI_BAD_LEVEL ||
                               snapshot.status == `UI_PARAM_TIMEOUT ? 4'd7 : 4'd4;

    function automatic [3:0] c_time_char(input [2:0] index);
        if (!snapshot.time_valid) c_time_char = (index == 3'd2) ? 4'hA : 4'hB;
        else case (index)
            3'd0: c_time_char = snapshot.time_bcd[23:20];
            3'd1: c_time_char = snapshot.time_bcd[19:16];
            3'd2: c_time_char = 4'hA;
            3'd3: c_time_char = snapshot.time_bcd[15:12];
            default: c_time_char = snapshot.time_bcd[11:8];
        endcase
    endfunction

    function automatic bit c_icon_pixel(input [3:0] icon_id, input [6:0] x, input [5:0] y);
        reg [15:0] row_bits;
        begin
            row_bits = ui_icon16_row(icon_id, y[3:0]);
            c_icon_pixel = row_bits[15 - x[3:0]];
        end
    endfunction

    function automatic bit c_glyph_pixel(input [7:0] glyph_id, input [6:0] x, input [5:0] y);
        reg [15:0] row_bits;
        begin
            row_bits = glyph_row(glyph_id, y[3:0]);
            c_glyph_pixel = row_bits[15 - x[3:0]];
        end
    endfunction

    function automatic bit c_level_pixel(input [1:0] level, input [3:0] x, input [4:0] y);
        reg [7:0] row_bits;
        begin
            row_bits = clock_row({2'b0, level}, y[4:1]);
            c_level_pixel = row_bits[7 - x[3:1]];
        end
    endfunction

    function automatic bit c_bar_pixel(input [3:0] rel_x, input [3:0] rel_y, input [1:0] level);
        integer seg;
        begin
            seg = rel_x / 5;
            c_bar_pixel = (level > seg) && ((rel_x % 5) < 4) && (rel_y < 4);
        end
    endfunction

    // core 按“当前存在的候选”顺序编号 1/2/3，所以这里也按 mask 顺序排，
    // 不能固定成 1=灯、2=风、3=插。
    function automatic [1:0] c_confirm_dev(input [1:0] row);
        begin
            c_confirm_dev = 2'd0;
            case (row)
                2'd0: if (snapshot.confirm_mask[0]) c_confirm_dev = 2'd1;
                      else if (snapshot.confirm_mask[1]) c_confirm_dev = 2'd2;
                      else if (snapshot.confirm_mask[2]) c_confirm_dev = 2'd3;
                2'd1: if (snapshot.confirm_mask[0] && snapshot.confirm_mask[1]) c_confirm_dev = 2'd2;
                      else if (snapshot.confirm_mask[0] && snapshot.confirm_mask[2]) c_confirm_dev = 2'd3;
                      else if (snapshot.confirm_mask[1] && snapshot.confirm_mask[2]) c_confirm_dev = 2'd3;
                default: if (&snapshot.confirm_mask) c_confirm_dev = 2'd3;
            endcase
        end
    endfunction

    reg [63:0] line;
    reg [63:0] main_scene, activity, last_command, message, candidates;
    reg [63:0] command_word;
    reg [63:0] dialogue_caption;
    reg [15:0] rpm_digits, fan_label, trial_digits;
    reg [63:0] setup_caption, timer_caption, tuning_caption;
    reg [7:0] field_glyph, slot_glyph;
    reg [23:0] shown_time;
    reg shown_time_valid;
    reg [7:0] lamp_char, fan_char, digit_pair;
    wire [7:0] glyph_id = line[63 - 8*column -: 8];
    wire clock_area = render_y[5:4] == 3 && !column[2] && snapshot.review_mode == 0 && !snapshot.tune_active;
    wire tuning_digits = render_y[5:4] == 3 && column < 2 && snapshot.tune_active;
    wire review_digits = render_y[5:4] == 3 &&
                         (snapshot.review_mode == 1 && column < 2 ||
                          snapshot.review_mode == 2 && column < 3);
    wire rpm_area = render_y[5:4] == 1 && column >= 6 && snapshot.fan_feedback == `FB_RUNNING &&
                    snapshot.setup_mode == 0 && snapshot.review_mode == 0 && !snapshot.tune_active;
    wire warning_digits = render_y[5:4] == 3 && snapshot.setup_mode == 0 &&
                          snapshot.seconds_left != 0 && column == 6 && snapshot.review_mode == 0 && !snapshot.tune_active;
    wire [7:0] digit_pixels = clock_row(render_byte_column[0] ? digit_pair[3:0] : digit_pair[7:4], render_y[3:0]);

    function automatic [15:0] to_bcd4(input [15:0] binary);
        reg [13:0] clamped;
        reg [15:0] digits;
        clamped = binary > 16'd9999 ? 14'd9999 : binary[13:0];
        digits = 0;
        for (integer bit_id = 13; bit_id >= 0; bit_id = bit_id - 1) begin
            for (integer digit = 0; digit < 4; digit = digit + 1)
                if (digits[4*digit +: 4] >= 5)
                    digits[4*digit +: 4] = digits[4*digit +: 4] + 4'd3;
            digits = {digits[14:0], clamped[bit_id]};
        end
        to_bcd4 = digits;
    endfunction

    // 画面内容完全由 snapshot 决定：先组成各文本行，再按当前 render_y/column 取出字模。
    // 这里不读取实时业务端口，因此即使正在刷新时收到新命令，当前帧仍保持逻辑一致。
    always @* begin
        case (snapshot.scene)
            `SCENE_SLEEP: main_scene = TEXT_SLEEP;
            `SCENE_AWAY: main_scene = TEXT_AWAY;
            3: main_scene = TEXT_RETURN;
            4: main_scene = TEXT_GUEST;
            5: main_scene = TEXT_MOVIE;
            6: main_scene = TEXT_NIGHT;
            7: main_scene = TEXT_COOK;
            default: main_scene = TEXT_NORMAL;
        endcase
        activity = snapshot.busy ? TEXT_SWITCHING : snapshot.muted ? TEXT_MUTED : 0;
        case (snapshot.light)
            2'd1: lamp_char = G_4F4E; // 低档。
            2'd2: lamp_char = G_4E2D; // 中档。
            2'd3: lamp_char = G_9AD8; // 高档。
            default: lamp_char = G_5173; // 关闭。
        endcase
        case (snapshot.fan)
            2'd1: fan_char = G_4F4E;
            2'd2: fan_char = FAN_LEVELS == 3 ? G_4E2D : G_9AD8;
            2'd3: fan_char = G_9AD8;
            default: fan_char = G_5173;
        endcase
        case (snapshot.fan_feedback)
            `FB_STARTING: fan_label = TEXT_FAN_STARTING[63:48];
            `FB_FAULT: fan_label = TEXT_FAN_FAULT[63:48];
            default: fan_label = 0;
        endcase
        case (snapshot.last_voice)
            `CMD_LIGHT_ON: last_command = TEXT_VOICE_01;
            `CMD_LIGHT_OFF: last_command = TEXT_VOICE_02;
            `CMD_LIGHT_UP: last_command = TEXT_VOICE_03;
            `CMD_LIGHT_DOWN: last_command = TEXT_VOICE_04;
            `CMD_FAN_ON: last_command = TEXT_VOICE_05;
            `CMD_FAN_OFF: last_command = TEXT_VOICE_06;
            `CMD_FAN_UP: last_command = TEXT_VOICE_07;
            `CMD_FAN_DOWN: last_command = TEXT_VOICE_08;
            `CMD_SOCKET_ON: last_command = TEXT_VOICE_09;
            `CMD_SOCKET_OFF: last_command = TEXT_VOICE_10;
            `CMD_SLEEP: last_command = TEXT_VOICE_11;
            `CMD_NORMAL: last_command = TEXT_VOICE_12;
            `CMD_AWAY: last_command = TEXT_VOICE_13;
            `CMD_CLOSE: last_command = TEXT_VOICE_14;
            `CMD_CANCEL: last_command = TEXT_VOICE_15;
            `CMD_OPEN: last_command = TEXT_VOICE_20;
            `CMD_CONFIRM: last_command = TEXT_VOICE_21;
            `CMD_ONE: last_command = TEXT_VOICE_22;
            `CMD_TWO: last_command = TEXT_VOICE_23;
            `CMD_THREE: last_command = TEXT_VOICE_24;
            `CMD_LIGHT_SET: last_command = TEXT_VOICE_25;
            `CMD_FAN_SET: last_command = TEXT_VOICE_26;
            `CMD_LIGHT_1: last_command = TEXT_VOICE_27;
            `CMD_LIGHT_2: last_command = TEXT_VOICE_28;
            `CMD_LIGHT_3: last_command = TEXT_VOICE_29;
            `CMD_FAN_1: last_command = TEXT_VOICE_30;
            `CMD_FAN_2: last_command = TEXT_VOICE_31;
            `CMD_FAN_3: last_command = TEXT_VOICE_32;
            6'd34: last_command = TEXT_EXT34;
            6'd35: last_command = TEXT_EXT35;
            6'd36: last_command = TEXT_EXT36;
            6'd37: last_command = TEXT_EXT37;
            6'd38: last_command = TEXT_EXT38;
            6'd39: last_command = TEXT_EXT39;
            6'd40: last_command = TEXT_EXT40;
            6'd41: last_command = TEXT_EXT41;
            6'd42: last_command = TEXT_EXT42;
            6'd43: last_command = TEXT_EXT43;
            6'd44: last_command = TEXT_EXT44;
            6'd45: last_command = TEXT_EXT45;
            6'd46: last_command = TEXT_EXT46;
            6'd47: last_command = TEXT_EXT47;
            6'd48: last_command = TEXT_EXT48;
            6'd49: last_command = TEXT_EXT49;
            6'd50: last_command = TEXT_EXT50;
            6'd51: last_command = TEXT_EXT51;
            6'd52: last_command = TEXT_EXT52;
            6'd53: last_command = TEXT_EXT53;
            6'd54: last_command = TEXT_EXT54;
            6'd55: last_command = TEXT_EXT55;
            6'd56: last_command = TEXT_EXT56;
            `CMD_WAKE_MODE: last_command = TEXT_MODE_TOGGLE;
            `CMD_MUTE_TOGGLE: last_command = TEXT_BEEP_TOGGLE;
            `CMD_ALWAYS_ON: last_command = TEXT_WAKE_ALWAYS;
            `CMD_WAKE_NEEDED: last_command = TEXT_WAKE_NEEDED;
            `CMD_SPEECH_TOGGLE: last_command = TEXT_SPEECH_TOGGLE;
            `CMD_SPEECH_OFF: last_command = TEXT_SPEECH_OFF;
            `CMD_SPEECH_ON: last_command = TEXT_SPEECH_ON;
            `CMD_BRIGHTNESS: last_command = TEXT_BRIGHTNESS;
            default: last_command = TEXT_NONE;
        endcase
        case (snapshot.confirm_mask)
            3'd1: candidates = TEXT_CANDIDATE_1;
            3'd2: candidates = TEXT_CANDIDATE_2;
            3'd3: candidates = TEXT_CANDIDATE_3;
            3'd4: candidates = TEXT_CANDIDATE_4;
            3'd5: candidates = TEXT_CANDIDATE_5;
            3'd6: candidates = TEXT_CANDIDATE_6;
            3'd7: candidates = TEXT_CANDIDATE_7;
            default: candidates = 0;
        endcase
        dialogue_caption = !wake_ui ? TEXT_STANDBY :
                           snapshot.status == `UI_OK && snapshot.last_voice != 0 ?
                           {TEXT_RECOGNIZED[63:32], last_command[63:32]} : TEXT_LISTENING;
        case (snapshot.status)
            `UI_CONFIRM: message = TEXT_CONFIRM;
            `UI_MANUAL: message = TEXT_MANUAL;
            `UI_UNKNOWN: message = TEXT_UNKNOWN;
            `UI_UNSUPPORTED: message = 64'hA737036A61000000;
            `UI_QUIET: message = snapshot.quiet ? TEXT_QUIET : TEXT_UNKNOWN;
            `UI_VOICE_FAULT: message = TEXT_FAULT;
            `UI_BUSY: message = TEXT_SWITCHING;
            `UI_WAIT_NUMBER: message = TEXT_WAIT_NUMBER;
            `UI_BAD_LEVEL: message = TEXT_BAD_LEVEL;
            `UI_PARAM_TIMEOUT: message = TEXT_PARAM_TIMEOUT;
            `UI_NO_ACTION: message = TEXT_NO_ACTION;
            `UI_CANCELLED: message = TEXT_CANCELLED;
            `UI_OK, `UI_SCHEDULED: message = snapshot.busy ? TEXT_SWITCHING : TEXT_OK;
            default: message = snapshot.store_error ? TEXT_JOURNAL_ERROR : 0;
        endcase
        if (snapshot.fan_feedback == `FB_FAULT &&
            (snapshot.status == `UI_HOME || snapshot.status == `UI_OK))
            message = snapshot.fan_reason == `FB_NO_START ? TEXT_FAN_NO_START : TEXT_FAN_STOPPED;
        // 唤醒窗口有效且当前没有更高优先级提示时，明确显示唤醒状态。
        if (wake_ui && snapshot.status == `UI_HOME &&
            !snapshot.busy && !snapshot.confirm_pending && !snapshot.quiet && !snapshot.store_error)
            message = TEXT_WAKE;
        if (SHOW_SCHEDULE && !snapshot.calendar_valid && snapshot.status == `UI_HOME && !wake_ui &&
            snapshot.fan_feedback != `FB_FAULT && !snapshot.store_error && !snapshot.busy)
            message = TEXT_TIMER_BAD;
        case (render_y[5:4])
            2'd0: line = {main_scene[63:32], activity[63:32]};
            2'd1: if (snapshot.fan_feedback == `FB_UNAVAILABLE)
                      line = {G_706F, lamp_char, G_98CE, fan_char, G_63D2,
                              (snapshot.socket_on ? G_5F00 : G_5173), 16'd0};
                  else line = {G_706F, lamp_char, G_63D2, (snapshot.socket_on ? G_5F00 : G_5173),
                               G_98CE, fan_char, fan_label};
            2'd2: line = snapshot.confirm_pending ? candidates :
                        (wake_ui && snapshot.status == `UI_HOME ? TEXT_WAKE_PROMPT : last_command);
            default: line = {32'd0, message[63:32]};
        endcase
        shown_time = snapshot.time_bcd;
        shown_time_valid = snapshot.time_valid;
        case(snapshot.scheduled_label_action)
            0:timer_caption=TEXT_TIMER_NORMAL;1:timer_caption=TEXT_TIMER_SLEEP;2:timer_caption=TEXT_TIMER_AWAY;
            3:timer_caption={TEXT_TIMER_NORMAL[63:48],TEXT_EXT52[63:16]};
            4:timer_caption={TEXT_TIMER_NORMAL[63:48],TEXT_EXT53[63:16]};
            5:timer_caption={TEXT_TIMER_NORMAL[63:48],TEXT_EXT54[63:16]};
            6:timer_caption={TEXT_TIMER_NORMAL[63:48],TEXT_EXT55[63:16]};
            7:timer_caption={TEXT_TIMER_NORMAL[63:48],TEXT_EXT56[63:16]};
            default:timer_caption={TEXT_TIMER_NORMAL[63:48],TEXT_OK[63:48],32'd0};
        endcase
        case (snapshot.setup_scene)
            `SCENE_SLEEP: setup_caption = TEXT_SLEEP;
            `SCENE_AWAY: setup_caption = TEXT_AWAY;
            default: setup_caption = TEXT_NORMAL;
        endcase
        case (snapshot.setup_slot)
            0: slot_glyph = G_4E00;
            1: slot_glyph = G_4E8C;
            default: slot_glyph = G_4E09;
        endcase
        case (snapshot.setup_field)
            0: field_glyph = G_65F6;
            1: field_glyph = G_5206;
            default: field_glyph = G_79D2;
        endcase
        if (SHOW_SCHEDULE && snapshot.setup_mode != 0) begin
            if (snapshot.setup_mode != 3) begin
                shown_time = snapshot.setup_time;
                shown_time_valid = 1;
            end
            case (render_y[5:4])
                0: line = snapshot.setup_mode == 1 ?
                    {TEXT_TIMER_SETUP[63:32], slot_glyph, 24'd0} : TEXT_CLOCK_SETUP;
                1: line = snapshot.setup_mode == 1 ?
                    {setup_caption[63:32], (snapshot.setup_enabled ? TEXT_TIMER_ON[63:48] :
                                          TEXT_TIMER_OFF[63:48]), 16'd0} : 0;
                2: line = snapshot.setup_mode == 3 ?
                    (snapshot.setup_time[2:0] == 0 ? TEXT_CLOCK_VERIFY :
                     snapshot.setup_time[2:0] == 1 ? TEXT_CLOCK_OK : TEXT_CLOCK_BAD) : 0;
                3: line = snapshot.setup_mode == 3 ? 0 : {32'd0, field_glyph, 24'd0};
            endcase
        end else if (SHOW_SCHEDULE) begin
            if (snapshot.status == `UI_SCHEDULED && render_y[5:4] == 2) line = timer_caption;
            if (render_y[5:4] == 3 && snapshot.seconds_left != 0)
                line = {56'd0, G_79D2};
            else if (render_y[5:4] == 3 && !snapshot.calendar_valid && snapshot.status == `UI_HOME)
                line = {32'd0, TEXT_TIMER_BAD[63:32]};
        end
        if (SHOW_REVIEW && snapshot.review_mode == 1) begin
            case (render_y[5:4])
                0: line = TEXT_REVIEW_LATENCY;
                1: case (snapshot.review_device)
                    0: line = TEXT_REVIEW_LAMP;
                    1: line = TEXT_REVIEW_FAN;
                    default: line = TEXT_REVIEW_SOCKET;
                endcase
                2: line = 0;
                3: line = {16'd0, TEXT_REVIEW_MS[63:48], 32'd0};
            endcase
        end else if (SHOW_REVIEW && snapshot.review_mode == 2) begin
            case (render_y[5:4])
                0: line = TEXT_REVIEW_ACCURACY;
                1: line = snapshot.review_listening ? TEXT_REVIEW_LISTEN : TEXT_REVIEW_WAIT;
                2: line = review_word_line(snapshot.review_word);
                3: line = {32'd0, (snapshot.review_noisy ? TEXT_REVIEW_NOISE[63:48] :
                                     TEXT_REVIEW_QUIET[63:48]), 16'd0};
            endcase
        end
        case (snapshot.tune_field)
            0: tuning_caption = TEXT_TUNE_LIGHT1;
            1: tuning_caption = TEXT_TUNE_LIGHT2;
            2: tuning_caption = TEXT_TUNE_LIGHT3;
            3: tuning_caption = TEXT_TUNE_FAN1;
            4: tuning_caption = TEXT_TUNE_FAN2;
            5: tuning_caption = TEXT_TUNE_FAN3;
            6: tuning_caption = TEXT_TUNE_VAD;
            7: tuning_caption = TEXT_TUNE_GAIN;
            default: tuning_caption = TEXT_TUNE_DEBOUNCE;
        endcase
        if (snapshot.tune_active) begin
            case (render_y[5:4])
                0: line = TEXT_TUNE_MENU;
                1: line = tuning_caption;
                2: case (snapshot.tune_status)
                    1: line = TEXT_TUNE_SAVE_WAIT;
                    2: line = TEXT_TUNE_SAVE_OK;
                    3: line = TEXT_TUNE_SAVE_FAIL;
                    default: line = 0;
                endcase
                3: line = 0;
            endcase
        end
        if (SHOW_SCHEDULE && snapshot.setup_mode == 0 && snapshot.review_mode == 0 && !snapshot.tune_active &&
            (snapshot.status == `UI_SCHEDULED || snapshot.seconds_left != 0)) begin
            case (render_y[5:4])
                0: line = snapshot.seconds_left != 0 ? TEXT_TIMER_WARNING : timer_caption;
                1: line = snapshot.seconds_left != 0 ? timer_caption : TEXT_OK;
                2: line = 0;
                default: line = snapshot.seconds_left != 0 ? {56'd0, G_79D2} : 0;
            endcase
        end
        if (tuning_digits)
            digit_pair = column[0] ? rpm_digits[7:0] : rpm_digits[15:8];
        else if (review_digits && snapshot.review_mode == 1)
            digit_pair = snapshot.review_number_valid ? (column[0] ? rpm_digits[7:0] : rpm_digits[15:8]) : 8'hBB;
        else if (review_digits) begin
            case (column)
                0: digit_pair = rpm_digits[7:0];
                1: digit_pair = {4'hA, trial_digits[7:4]};
                default: digit_pair = {trial_digits[3:0], 4'hC};
            endcase
        end
        else if (warning_digits) digit_pair = snapshot.seconds_left == 10 ? 8'h10 : {4'd0, snapshot.seconds_left};
        else if (rpm_area) digit_pair = snapshot.rpm_valid ?
                                   (column[0] ? rpm_digits[7:0] : rpm_digits[15:8]) : 8'hBB;
        else case (column[1:0])
            2'd0: digit_pair = shown_time_valid ? shown_time[23:16] : 8'hBB;
            2'd1: digit_pair = {4'hA, (shown_time_valid ? shown_time[15:12] : 4'hB)};
            2'd2: digit_pair = {(shown_time_valid ? shown_time[11:8] : 4'hB), 4'hA};
            default: digit_pair = shown_time_valid ? shown_time[7:0] : 8'hBB;
        endcase
    end

    wire [7:0] rendered_pixels = ui_fb[{y, 4'd0} + byte_column];

    `include "panel_ui_dashboard.svh"
    `include "panel_voice_overlay.svh"
    reg prior_ink;
    wire [1:0] speech_overlay_px=voice_overlay_pixel(sampled_x,sampled_y,snapshot.speech_phase,snapshot.motion);
    wire softened_bg=(sampled_pixel || ((sampled_x!=0) && prior_ink)) &&
                     (sampled_x[0]==sampled_y[0]);
    // Small independent four-step motion badge; no full-screen mask after reply.
    wire voice_action_area=snapshot.action_animation && !snapshot.confirm_pending &&
                           sampled_x>=112 && sampled_x<=126 && sampled_y>=1 && sampled_y<=8;
    wire voice_action_ink=(sampled_y==1 || sampled_y==8 || sampled_x==112 || sampled_x==126) ||
        ((sampled_y==4 || sampled_y==5) && sampled_x>=114 && sampled_x<=125 &&
         sampled_x[1:0]!=0 && 2'((sampled_x-7'd114)>>1)==snapshot.motion);
    wire confirm_border=((sampled_x==3 || sampled_x==124) && sampled_y>=3 && sampled_y<=61) ||
                        ((sampled_y==1 || sampled_y==63) && sampled_x>=5 && sampled_x<=122) ||
                        ((sampled_x==4 || sampled_x==123) && (sampled_y==2 || sampled_y==62));
    // A quieter 25% stipple for status/parameter cards; keep the stronger
    // speech/confirmation effect exactly as in their validated design.
    wire notice_softened_bg=softened_bg && (sampled_x[1]==sampled_y[1]);
    wire notice_border = ((sampled_x==6 || sampled_x==121) && sampled_y>=9 && sampled_y<=42) ||
                         ((sampled_y==6 || sampled_y==45) && sampled_x>=9 && sampled_x<=118) ||
                         ((sampled_x==7 || sampled_x==120) && (sampled_y==8 || sampled_y==43)) ||
                         ((sampled_x==8 || sampled_x==119) && (sampled_y==7 || sampled_y==44));
    wire manual_badge_here = manual_badge_visible && sampled_x>=62 && sampled_y>=46;
    wire composite_pixel=manual_badge_here ? sampled_pixel :
        confirm_modal ? (confirm_border ? 1'b1 :
            confirm_modal_inner(sampled_x,sampled_y) ? sampled_pixel : 1'b0) :
        notice_modal ? (notice_border ? 1'b1 :
            notice_inner(sampled_x,sampled_y) ? sampled_pixel : (notice_parameter ? 1'b0 : notice_softened_bg)) :
        snapshot.speech_phase==0 ? (voice_action_area ? voice_action_ink : sampled_pixel) :
        speech_overlay_px[1] ? speech_overlay_px[0] : softened_bg;

    always @* begin
        case (state)
            INIT: case (init_step)
                3'd0, 3'd1: value = 8'h30;
                3'd2: value = 8'h08; // 清除 DDRAM 期间先关闭显示，避免出现未初始化内容。
                3'd3: value = 8'h01;
                3'd4: value = 8'h06;
                3'd5: value = 8'h0C;
                default: value = 8'h34; // 选择扩展指令集。
            endcase
            SET_Y: value = {3'b100, y[4:0]};
            SET_X: value = {4'h8, y[5], 3'd0};
            PIXELS: value = rendered_pixels;
            SHOW_GRAPHICS: value = 8'h36;
            default: value = 0;
        endcase
        if (LCD_MODE == 2) case (state)
            INIT: case (init_step)
                0: value = 8'hAE; // 首帧完整写入后才开启显示，避免上电花屏。
                1: value = 8'hD5;
                2: value = 8'h80;
                3: value = 8'hA8;
                4: value = 8'h3F;
                5: value = 8'hD3;
                6: value = 8'h00;
                7: value = 8'h40;
                8: value = 8'h20;
                9: value = 8'h02; // 明确选择页寻址模式。
                10: value = 8'hA1;
                11: value = 8'hC8;
                12: value = 8'hDA;
                13: value = 8'h12;
                14: value = 8'h81;
                15: value = 8'h7F;
                16: value = 8'hD9;
                17: value = 8'h22;
                18: value = 8'hDB;
                19: value = 8'h34;
                20: value = 8'hA4;
                default: value = 8'hA6;
            endcase
            OLED_CONTRAST: value=8'h81;
            OLED_CONTRAST_VALUE: case(contrast_target)
                0:value=8'h3F;1:value=8'h7F;2:value=8'hBF;default:value=8'hFF;
            endcase
            SET_Y: value = {5'b10110, y[5:3]};
            SET_X: value = 8'h00;
            OLED_COLUMN: value = 8'h10;
            OLED_DATA: value = oled_pixels;
            OLED_BLANK: value = 8'hAE;
            SHOW_GRAPHICS: value = 8'hAF;
            default: value = 0;
        endcase
    end

    // 刷新状态机只在 ready 时推进传输；ready 未有效表示后端仍在发送或等待控制器执行。
    // WAIT_UPDATE 同时承担变化检测和节流，need_first_frame 保证上电后即使状态为零也先画一帧。
    always @(posedge clk) begin
        if (rst) begin
            state <= RESET_LCD;
            timer <= START_W'(RESET_CYCLES);
            snapshot <= '0;
            refresh_left <= 0;
            oled_pose<=0; oled_icon_phase<=0; oled_anim_left<=0; oled_tab_x<=7'd16;
            oled_scene_x<=7'd56;oled_scene_y<=6'd22;
            rpm_digits <= 0;
            trial_digits <= 0;
            init_step <= 0;
            need_first_frame <= 1;
            graphics_on <= 0;
            oled_switch_page <= 0;
            y <= 0;
            byte_column <= 0;
            oled_x <= 0;
            render_x <= 0;
            render_y <= 0;
            render_accum <= 0;
            prior_ink <= 0;
            contrast_applied<=1;contrast_target<=1;
            oled_pixels <= 0;
        end else begin
            if (refresh_left != 0) refresh_left <= refresh_left - 1'b1;
            if(oled_anim_left!=0)oled_anim_left<=oled_anim_left-1'b1;
            case (state)
            RESET_LCD, STARTUP: begin
                if (timer != 0) timer <= timer - 1'b1;
                else if (state == RESET_LCD) begin
                    state <= STARTUP;
                    timer <= START_W'(BOOT_CYCLES);
                end else state <= INIT;
            end
            INIT: if (ready) begin
                if (init_step == (LCD_MODE == 2 ? 21 : 6)) state <= WAIT_UPDATE;
                else init_step <= init_step + 1'b1;
            end
            OLED_CONTRAST: if(ready)state<=OLED_CONTRAST_VALUE;
            OLED_CONTRAST_VALUE: if(ready)begin contrast_applied<=contrast_target;state<=WAIT_UPDATE;end
            WAIT_UPDATE: if(LCD_MODE==2 && ENABLE_BRIGHTNESS && now_view.brightness!=contrast_applied)begin
                contrast_target<=now_view.brightness;state<=OLED_CONTRAST;
            end else if (refresh_left == 0 && (need_first_frame || snapshot != now_view || (LCD_MODE==2 && (oled_anim_step || (oled_page_now==3 && oled_icon_phase!=motion))))) begin
                refresh_left <= REFRESH_CYCLES;
                snapshot <= now_view;
                if (LCD_MODE==2) begin
                    oled_switch_page <= oled_page_changed;
                    oled_pose<=oled_pose_next;
                    oled_icon_phase<=motion;
                    oled_tab_x<=oled_tab_offset;
                    oled_scene_x<=oled_scene_pose_x; oled_scene_y<=oled_scene_pose_y;
                    if(oled_page_jump || oled_anim_step)oled_anim_left<=OLED_ANIM_W'(OLED_ANIM_TICKS);
                end
                rpm_digits <= to_bcd4(now_view.tune_active ? 16'(now_view.tune_value) :
                                      now_view.review_mode == 1 ? 16'(now_view.review_number) :
                                      now_view.review_mode == 2 ? 16'(now_view.review_attempts) : now_view.rpm);
                trial_digits <= to_bcd4(16'(now_view.review_trials));
                need_first_frame <= 0;
                y <= 0;
                byte_column <= 0;
                oled_x <= 0;
                render_x<=0;render_y<=0;render_accum<=0;
                state <= C_SAMPLE;
            end
            // Prime the pixel pipeline once; thereafter render and accumulate in parallel.
            // Delayed coordinates keep each sampled pixel aligned with its framebuffer byte.
            C_SAMPLE: begin
                sampled_pixel <= c_pixel(render_x, render_y);
                sampled_x <= render_x;
                sampled_y <= render_y;
                render_x <= 7'd1;
                state <= C_RENDER;
            end
            C_RENDER: begin
                sampled_pixel <= c_pixel(render_x, render_y);
                sampled_x <= render_x;
                sampled_y <= render_y;
                prior_ink <= sampled_pixel;
                render_accum <= {render_accum[6:0],composite_pixel};
                if(sampled_x[2:0]==7)
                    ui_fb[{sampled_y,sampled_x[6:3]}] <= {render_accum[6:0],composite_pixel};
                if (sampled_x == 7'd127 && sampled_y == 6'd63) begin
                    y <= 0;
                    byte_column <= 0;
                    oled_x <= 0;
                    state <= LCD_MODE==2 && graphics_on && oled_switch_page ? OLED_BLANK : SET_Y;
                end
                if (render_x == 7'd127) begin
                    render_x <= 0;
                    render_y <= render_y + 1'b1;
                end else render_x <= render_x + 1'b1;
            end
            OLED_BLANK: if (ready) begin graphics_on <= 0; state <= SET_Y; end
            SET_Y: if (ready) state <= SET_X;
            SET_X: if (ready) state <= LCD_MODE == 2 ? OLED_COLUMN : PIXELS;
            OLED_COLUMN: if (ready) state <= OLED_FETCH;
            OLED_FETCH: state <= OLED_GATHER; // 给同步字模 ROM 留出一个时钟周期，使读取结果稳定后再使用。
            OLED_GATHER: begin
                oled_pixels[y[2:0]] <= rendered_pixels[7-oled_x[2:0]];
                y[2:0] <= y[2:0] + 1'b1;
                if (y[2:0] == 7) state <= OLED_DATA;
                else state <= OLED_FETCH;
            end
            OLED_DATA: if (ready) begin
                oled_x <= oled_x + 1'b1;
                byte_column <= (oled_x + 7'd1) >> 3;
                if (oled_x == 127) begin
                    byte_column <= 0;
                    y[5:3] <= y[5:3] + 1'b1;
                    if (y[5:3] == 7) state <= graphics_on || oled_page_changed ? WAIT_UPDATE : SHOW_GRAPHICS;
                    else state <= SET_Y;
                end else state <= OLED_FETCH;
            end
            PIXELS: if (ready) begin
                byte_column <= byte_column + 1'b1;
                if (byte_column == 15) begin
                    y <= y + 1'b1;
                    if (y == 63) state <= graphics_on ? WAIT_UPDATE : SHOW_GRAPHICS;
                    else state <= SET_Y;
                end
            end
            SHOW_GRAPHICS: if (ready) begin
                graphics_on <= 1;
                state <= WAIT_UPDATE;
            end
            default: state <= RESET_LCD;
            endcase
        end
    end
endmodule

