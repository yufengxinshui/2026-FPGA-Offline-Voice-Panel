// ============================================================================
// 答辩导读：板级总装顶层，对应“传感器/按键输入 -> 控制决策 -> 执行与显示”的完整链路。
// 功能边界：本层只处理复位同步、引脚极性、开漏总线、可选硬件和子模块连接，不写业务判决。
// 数据通路：LD3320、矩阵键盘和风扇测速进入控制层；控制结果再分配到 PWM、继电器、蜂鸣器、LCD 和串口。
// 时钟复位：控制域50MHz、显示域同源25MHz；sys_rst_n 经三级同步后生成内部 rst，避免异步复位释放造成亚稳态。
// 硬件适配：I2C 采用开漏高阻释放，键盘未选行保持高阻；编译宏用于兼容不同板卡和显示接线。
// 答辩重点：说明“逻辑功能”与“板级电气特性”分离，因此更换引脚或有效电平不需要重写控制核心。
// 验证入口：集成仿真 tb_panel_integration，板级引脚由 constraints 与 XDC 复核。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "board_options.svh"
`include "panel_defs.svh"
`include "device_feedback.svh"

module panel_davinci_top #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer I2C_HZ = `PANEL_I2C_HZ,
    parameter integer LCD_SCK_HZ = `PANEL_LCD_SCK_HZ,
    parameter bit FAN_FEEDBACK_ENABLE = 1,
    parameter integer FAN_PULSES_PER_REV = 2,
    parameter logic [87:0] FACTORY_PROFILES = `PANEL_FACTORY_PROFILES,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS,
    parameter bit ENABLE_SCHEDULE = 1,
    parameter bit ENABLE_REVIEW = 1,
    parameter bit LONG_TIMER_WARNING = 1,
    parameter bit FINAL_TIMER_WARNINGS = 1,
    parameter integer WAKE_WINDOW_MS = 10000,
    parameter bit ENABLE_VOICE_PROMPTS = 0,
    parameter bit DYNAMIC_WAKE_VOCAB = 1,
    parameter bit ROOM_RELAYS_POWER_LIGHTS = 0,
    parameter bit ASRPRO_BACKEND = 1,
    parameter bit ASR_TRUE_READBACK = 0
) (
    input  wire clk, sys_rst_n, key0_n,
    input  wire ld_irq_n, ld_sdo,
    output wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi,
    output wire lcd_rst_n, lcd_cs, lcd_sck, lcd_sid,
    inout  wire iic_scl, iic_sda,
    output wire [3:0] keypad_row,
    input  wire [3:0] keypad_col_n,
    input  wire fan_tach,
    output wire light_pwm, fan_pwm, relay_enable, buzzer_enable, debug_uart_tx
`ifdef PANEL_RTC_SEPARATE_PINS
    , inout wire rtc_scl, rtc_sda
`endif
`ifdef PANEL_FAN_AUX_PIN
    , output wire fan_aux
`endif
`ifdef PANEL_FAN_STBY_PIN
    , output wire fan_stby
`endif
`ifdef PANEL_CARRIER_STBY_PIN
    , output wire driver_stby
`endif
    , output wire web_tx, oled_dc
);
    // 板载复位键与 clk 异步，因此先同步两个电平边沿，
    // 再生成核心同步复位，使片内 RAM 的控制信号也遵循同一复位时序。
    (* ASYNC_REG = "TRUE" *) reg [2:0] reset_sync = 3'b0;
    always @(posedge clk) reset_sync <= {reset_sync[1:0], sys_rst_n};
    wire rst = !reset_sync[2];
    wire scl_low, sda_low, rtc_bus_select;
    wire scl, sda;
    wire [3:0] keypad_row_drive_low, keypad_col_logic_n;
    wire rtc_selected = `PANEL_RTC_SPLIT_BUS && rtc_bus_select;
    assign iic_scl = !rtc_selected && scl_low ? 1'b0 : 1'bz;
    assign iic_sda = !rtc_selected && sda_low ? 1'b0 : 1'bz;
`ifdef PANEL_RTC_SEPARATE_PINS
    assign rtc_scl = rtc_selected && scl_low ? 1'b0 : 1'bz;
    assign rtc_sda = rtc_selected && sda_low ? 1'b0 : 1'bz;
    assign scl = rtc_selected ? rtc_scl : iic_scl;
    assign sda = rtc_selected ? rtc_sda : iic_sda;
`else
    assign scl = iic_scl;
    assign sda = iic_sda;
`endif
    for (genvar index = 0; index < 4; index = index + 1) begin : matrix_pads
        localparam integer ROW_PAD = (`PANEL_KEY_ROWS >> (2 * index)) & 3;
        localparam integer COL_PAD = (`PANEL_KEY_COLS >> (2 * index)) & 3;
        assign keypad_row[ROW_PAD] = keypad_row_drive_low[index] ? !`PANEL_KEY_ACTIVE_LOW : 1'bz;
        assign keypad_col_logic_n[index] = `PANEL_KEY_ACTIVE_LOW ?
                                            keypad_col_n[COL_PAD] : !keypad_col_n[COL_PAD];
    end

    wire [2:0] store_reason;
    wire restore_valid, storage_ready, save_valid, store_error, time_valid;
    wire [2:0] restore_scene, save_scene;
    wire [87:0] scene_profiles;
    wire [23:0] time_bcd;
    wire [1:0] light_level, fan_level;
    wire [2:0] scene;
    wire web_valid;
    wire [5:0] web_cmd;
    wire web_volume_valid,asr_volume_busy;
    wire [2:0] web_volume_level,asr_volume_level;
    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire living_pwm;
    wire socket_on, muted, confirm_pending;
    (* KEEP = "TRUE" *) wire quiet_active;
    (* KEEP = "TRUE" *) wire voice_awake;
    (* KEEP = "TRUE" *) wire wake_required;
    // 内部调试状态，不占板级引脚；bit11 为唤醒窗口有效，bit10 为常驻模式（0=免唤醒）。
    (* KEEP = "TRUE" *) wire [15:0] status_byte = {4'd0, voice_awake, wake_required, 10'd0};
    (* KEEP = "TRUE" *) wire scene_busy;
    (* KEEP = "TRUE" *) wire [3:0] ui_status;
    wire [5:0] last_voice;
    wire parameter_wait, parameter_is_fan;
    wire [6:0] confirm_mask;
    wire confirm_open;
    (* KEEP = "TRUE" *) wire key_valid;
    wire [1:0] key_page;
    wire key_long, scheduled_valid;
    wire [5:0] key_cmd;
    wire [1:0] warning_beep;
    wire [2:0] scheduled_scene,scheduled_devices;
    wire [17:0] scheduled_device_cmds;
    wire [4:0] scheduled_label_action,setup_target;
    wire storage_timer_loaded;
    wire [3:0] seconds_left;
    wire [1:0] setup_mode, setup_slot, setup_field, setup_scene;
    wire [23:0] setup_time, clock_edit, rtc_date;
    wire calendar_write;
    wire [31:0] remote_date,date_edit;
    wire setup_enabled, table_save, clock_save, clock_done, clock_ok;
    wire rtc_sample, calendar_valid;
    wire [56:0] timer_table, table_edit;
    wire tune_active, tune_write, tune_restore_valid, tune_write_done, tune_write_ok, voice_reconfigure;
    wire [71:0] tune_values, tune_write_values, tune_restore_values;
    wire [3:0] tune_field;
    wire [7:0] tune_value;
    wire [1:0] tune_status;
    wire rtc_write_busy,timer_done,timer_ok,storage_timer_busy;
    wire [7:0] rtc_result_id;
    wire [2:0] rtc_result;
    wire remote_rtc_valid;
    wire [7:0] remote_id,remote_op,remote_slot,remote_hour,remote_minute,remote_second,remote_config;
    wire local_table_save,local_clock_save;
    wire [56:0] local_table_edit;
    wire [23:0] local_clock_edit;
    wire asr_uart_byte_valid,asr_uart_byte_error;
    wire [7:0] asr_uart_byte;
    wire asr_filtered_valid,asr_filtered_error,asr_link_healthy,asr_link_fault;
    wire [7:0] asr_filtered_byte,verified_value;
    wire asr_read_tx_valid,asr_read_tx_ready,asr_read_commit;
    wire [63:0] asr_read_tx_frame;
    wire [3:0] asr_expected_flags;
    wire verified_cmd_valid=asr_read_commit && !verified_value[7];
    wire [6:0] verified_cmd=verified_value[6:0];
    wire rtc_voice_valid,rtc_voice_long,rtc_voice_activity;
    wire [5:0] rtc_voice_cmd;
    wire setup_active = setup_mode != 0 || tune_active || rtc_write_busy;
    wire tick_ms, review_enter, key0_event;
    board_button #(.ACTIVE_LOW(`PANEL_KEY0_ACTIVE_LOW), .STABLE_MS(`PANEL_KEY0_DEBOUNCE_MS)) key0 (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .pin_level(key0_n), .pressed(key0_event)
    );
    (* KEEP = "TRUE" *) wire compare_valid, event_valid;
    wire [5:0] compare_code;
    (* KEEP = "TRUE" *) wire [5:0] event_code;
    (* KEEP = "TRUE" *) wire [2:0] voice_apply;
    wire [1:0] review_mode, review_device;
    wire review_number_valid, review_noisy, review_listening;
    wire [8:0] review_number;
    wire [5:0] review_word;
    wire [6:0] review_trials, review_attempts;

    (* MARK_DEBUG = "TRUE" *) wire fan_pwm_request;
    (* MARK_DEBUG = "TRUE" *) wire [2:0] fan_feedback_status;
    (* MARK_DEBUG = "TRUE" *) wire [3:0] fan_feedback_reason;
    (* MARK_DEBUG = "TRUE" *) wire fan_rpm_valid;
    (* MARK_DEBUG = "TRUE" *) wire [15:0] fan_rpm;
    wire fan_drive_permitted;
    wire actuator_fault_valid;
    wire light_active, relay_active, buzzer_active, voice_reset_n;
    wire speech_enabled,asr_config_synced,manual_key_protect_active,manual_key_badge_hidden;
    localparam bit USE_OLED_KEYS=ASRPRO_BACKEND && (`PANEL_LCD_MODE==2);
    wire nav_valid,editor_valid,editor_enter,navigation_beep;
    wire [5:0] nav_cmd,editor_cmd;
    wire [1:0] oled_key_page;
    wire [2:0] oled_cursor,oled_preview;
    wire [1:0] oled_speech_phase, raw_oled_speech_phase;
    reg suppress_editor_speech, waiting_value_before;
    reg confirm_pending_before;
    wire selected_voice_timer = rtc_voice_valid &&
                              (rtc_voice_cmd==`CMD_FAN_OFF || rtc_voice_cmd==`CMD_SOCKET_OFF ||
                               rtc_voice_cmd==`CMD_NORMAL);
    wire [5:0] rtc_editor_command = !selected_voice_timer ? rtc_voice_cmd :
        rtc_voice_cmd==`CMD_FAN_OFF ? 6'd60 : rtc_voice_cmd==`CMD_SOCKET_OFF ? 6'd61 : 6'd62;
    // Classify actual controller destinations, not aliases or recognized text:
    // D5 accepted editor operations, or a real transition to numeric entry.
    wire voice_page_route=rtc_voice_activity ||
                          (!waiting_value_before && parameter_wait);
    wire voice_confirmation_dismiss=confirm_pending_before && !confirm_pending &&
                                   (ui_status==`UI_CANCELLED || ui_status==`UI_HOME);
    always @(posedge clk) begin
      if(rst)begin suppress_editor_speech<=0;waiting_value_before<=0;end
      else begin
        waiting_value_before<=parameter_wait;
        if(voice_page_route || voice_confirmation_dismiss)suppress_editor_speech<=1;
        else if(raw_oled_speech_phase!=2)suppress_editor_speech<=0;
      end
    end
    assign oled_speech_phase=(manual_key_protect_active || quiet_active || ui_status==`UI_MANUAL || voice_page_route || voice_confirmation_dismiss ||
                             (suppress_editor_speech && raw_oled_speech_phase==2)) ?
                             2'd0 : raw_oled_speech_phase;
    wire voice_action_animation;
    reg confirmation_key_armed;
    always @(posedge clk) begin
        if(rst)begin confirm_pending_before<=0;confirmation_key_armed<=0;end
        else begin
            confirm_pending_before<=confirm_pending;
            if(!confirm_pending)confirmation_key_armed<=0;
            else if(nav_valid && nav_cmd!=`CMD_CANCEL)confirmation_key_armed<=1;
        end
    end
    wire confirmed_by_key=confirm_pending_before && !confirm_pending &&
                          confirmation_key_armed && ui_status==`UI_OK;
    // Actual accepted physical command only; RTC editing uses its own page.
    voice_action_overlay_gate action_overlay (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .speech_phase(oled_speech_phase),
        .action_accepted(voice_apply!=0),
        .confirmation_key_accepted(confirmed_by_key),
        .animation_on(voice_action_animation));
    wire keypad_editor_valid=USE_OLED_KEYS ? editor_valid:key_valid;
    wire keypad_editor_long=USE_OLED_KEYS ? editor_enter:key_long;
    wire [5:0] keypad_editor_cmd=USE_OLED_KEYS ? editor_cmd:key_cmd;
    if(USE_OLED_KEYS)begin : oled_keys
        home8_oled_keys #(.FAN_LEVELS(FAN_LEVELS),.ENABLE_SCHEDULE(ENABLE_SCHEDULE)) nav (
            .clk(clk),.rst(rst),.tick_ms(tick_ms),.ready(storage_ready && !rtc_write_busy),
            .busy(scene_busy),.review_mode(tune_active || review_mode!=0),.voice_activity(event_valid || oled_speech_phase!=0),
            .confirm_pending(confirm_pending),.confirm_mask(confirm_mask),.key_valid(key_valid),
            .voice_timer_select(selected_voice_timer),
            .voice_timer_target(rtc_voice_cmd==`CMD_FAN_OFF ? 2'd0 :
                                rtc_voice_cmd==`CMD_SOCKET_OFF ? 2'd2 : 2'd1),
            .key_repeat(key_long),.key_cmd(key_cmd),.setup_mode(setup_mode),.scene(scene),
            .light_level(light_level),.living_level(living_level),.fan_level(fan_level),.room_relays(room_relays),
            .oled_page(oled_key_page),.cursor(oled_cursor),.preview_scene(oled_preview),
            .navigation_beep(navigation_beep),.nav_valid(nav_valid),.nav_cmd(nav_cmd),.editor_valid(editor_valid),.editor_cmd(editor_cmd),.editor_enter(editor_enter)
        );
    end else begin
        assign {navigation_beep,nav_valid,nav_cmd,editor_valid,editor_cmd,editor_enter,oled_cursor,oled_preview}=0;
        assign oled_key_page=key_page;
    end
    wire [1:0] oled_brightness;
    // Commit relay levels and carrier enables on the SAME 25 kHz boundary as
    // panel_outputs.live_duty. A logic-level 200 ms interval otherwise becomes
    // 200 ms minus a fractional PWM period at the final relay pin.
    // No PWM is applied to relays. Reset and fan fault inhibition stay immediate.
    localparam integer ACT_PERIOD=CLK_HZ / `PANEL_PWM_HZ;
    localparam integer ACT_W=ACT_PERIOD>1 ? $clog2(ACT_PERIOD):1;
    wire [3:0] pin_relays;
    wire pin_lamps_enabled,pin_fan_enabled,ld_cs_raw;
    wire [5:0] pin_request={light_level!=0 || living_level!=0,
                            fan_level!=0,room_relays[3:1],relay_active};
    if (`PANEL_ENABLE_TUNING && ASRPRO_BACKEND)begin : pwm_commit
        reg [ACT_W-1:0] count;
        reg [5:0] applied;
        always @(posedge clk)begin
            if(rst)begin count<=0;applied<=0;end
            else if(count==ACT_PERIOD-1)begin count<=0;applied<=pin_request;end
            else count<=count+1'b1;
        end
        assign {pin_lamps_enabled,pin_fan_enabled,pin_relays}=rst ? 6'd0:applied;
    end else begin : direct_commit
        assign {pin_lamps_enabled,pin_fan_enabled,pin_relays}=rst ? 6'd0:pin_request;
    end
    assign ld_cs_n = ASRPRO_BACKEND ? pin_relays[3]:ld_cs_raw;
    wire fan_running = pin_fan_enabled && fan_drive_permitted;
    // TB6612 A/B两路独立驱动卧室与客厅灯；B路保留历史fan_pwm端口名。
    assign fan_pwm = (living_pwm && (!ROOM_RELAYS_POWER_LIGHTS || pin_relays[1])) == `PANEL_LIGHT_PWM_ACTIVE_HIGH;
    assign light_pwm = (light_active && (!ROOM_RELAYS_POWER_LIGHTS || pin_relays[0])) == `PANEL_LIGHT_PWM_ACTIVE_HIGH;
    assign relay_enable = pin_relays[0] == `PANEL_RELAY_ACTIVE_HIGH;
    wire timer_alert_active,timer_buzzer;
    panel_timer_alert #(.CLK_HZ(CLK_HZ)) timer_alert (
        .clk(clk),.rst(rst),.tick_ms(tick_ms),.beep_request(warning_beep),
        .active(timer_alert_active),.buzzer_enable(timer_buzzer));
    // Shared acoustic state: include both normal and RTC beep outputs.
    // Hold a short post-beep tail to cover PWM edges and acoustic decay.
    reg [8:0] local_audio_tail_ms;
    wire local_buzzer_sound = timer_alert_active ? timer_buzzer:buzzer_active;
    wire fpga_acoustic_guard = local_buzzer_sound || local_audio_tail_ms!=0;
    always @(posedge clk) begin
        if(rst)local_audio_tail_ms<=0;
        else if(local_buzzer_sound)local_audio_tail_ms<=9'd300;
        else if(tick_ms && local_audio_tail_ms!=0)local_audio_tail_ms<=local_audio_tail_ms-1'b1;
    end
    assign buzzer_enable = (timer_alert_active ? timer_buzzer:buzzer_active) == `PANEL_BUZZER_ACTIVE_HIGH;
    assign ld_rst_n = voice_reset_n == `PANEL_LD_RST_ACTIVE_LOW;
    // 四路继电器：R1 插座、R2 照明回路、R3 负载总电源、R4 备用（ld_cs_n，见语音集成层）。
    // 继电器必须由档位电平驱动，不能接 PWM，也不能接含堵转反馈的 fan_running。
`ifdef PANEL_FAN_AUX_PIN
    assign fan_aux     = pin_relays[1] == `PANEL_RELAY_ACTIVE_HIGH;   // R2 照明回路
`endif
`ifdef PANEL_FAN_STBY_PIN
    assign fan_stby    = pin_relays[2] == `PANEL_RELAY_ACTIVE_HIGH;              // R3 负载总电源
`endif
`ifdef PANEL_CARRIER_STBY_PIN
    // J6-20 回到 TB6612 STBY：A/B 两路灯共用，开灯时使能，关灯时断电。
    assign driver_stby = pin_lamps_enabled;
`endif

    home_web_bridge #(.CLK_HZ(CLK_HZ)) web_bridge (
        .clk(clk), .rst(rst), .rx(ld_irq_n), .tx(web_tx), .cmd_valid(web_valid), .cmd(web_cmd),
        .volume_valid(web_volume_valid),.volume_level(web_volume_level),
        .asr_volume_level(asr_volume_level),.asr_volume_busy(asr_volume_busy),
        .relays(room_relays), .bedroom(light_level), .living(living_level), .fan(fan_level),
        .scene(scene), .ui_status(asr_link_fault ? `UI_VOICE_FAULT : ui_status), .busy(scene_busy), .store_error(store_error),
        .wake_required(wake_required), .voice_awake(voice_awake),
        .speech_enabled(speech_enabled),.muted(muted),.oled_brightness(oled_brightness),.asr_config_synced(asr_config_synced),
        .time_bcd(time_bcd),.time_valid(time_valid),.calendar_valid(calendar_valid),.calendar_date(rtc_date),.timer_table(timer_table),
        .seconds_left(seconds_left),.rtc_editor_busy(setup_active || review_mode!=0),
        .setup_mode(setup_mode),.setup_slot(setup_slot),.setup_field(setup_field),.setup_scene(setup_scene),
        .timer_ext_ready(ENABLE_SCHEDULE && storage_timer_loaded),
        .setup_enabled(setup_enabled),.setup_time(setup_time),
        .rtc_result_id(rtc_result_id),.rtc_result(rtc_result),
        .remote_rtc_valid(remote_rtc_valid),.remote_id(remote_id),.remote_op(remote_op),.remote_slot(remote_slot),
        .remote_hour(remote_hour),.remote_minute(remote_minute),.remote_second(remote_second),.remote_config(remote_config),.remote_date(remote_date)
    );
    panel_outputs #(.CLK_HZ(CLK_HZ), .USE_RUNTIME_TUNING(`PANEL_ENABLE_TUNING)) living_driver (
        .clk(clk), .rst(rst), .tick_ms(tick_ms), .light_level(living_level), .fan_level(2'd0),
        .socket_on(1'b0), .muted(1'b1), .beep_request(2'd0),
        .tune_values(tune_values), .light_pwm(living_pwm), .fan_pwm(), .relay_enable(), .buzzer_enable()
    );
    // 控制核心只输出逻辑有效状态；fan/light/relay/buzzer 的实际引脚极性在本层末端统一转换。
    // 存储、RTC、调参和自测模块通过命名信号互联，调试时可沿这些信号逐级追踪数据来源。
    panel_ld3320_top #(.CLK_HZ(CLK_HZ), .USE_EEPROM_PROFILES(1), .ENABLE_REVIEW(ENABLE_REVIEW), .USE_RUNTIME_TUNING(`PANEL_ENABLE_TUNING), .FACTORY_PROFILES(FACTORY_PROFILES), .ENABLE_SCHEDULE(ENABLE_SCHEDULE), .FAN_LEVELS(FAN_LEVELS), .ENABLE_VOICE_PROMPTS(ENABLE_VOICE_PROMPTS), .WAKE_WINDOW_MS(WAKE_WINDOW_MS), .DYNAMIC_WAKE_VOCAB(DYNAMIC_WAKE_VOCAB), .ASRPRO_BACKEND(ASRPRO_BACKEND), .OLED_KEYPAD(USE_OLED_KEYS),.ASR_TRUE_READBACK(ASR_TRUE_READBACK)) controller (
        .keypad_col_n(keypad_col_logic_n),
        .web_valid(web_valid), .web_cmd(web_cmd),
        .oled_key_valid(nav_valid),.oled_key_command(nav_cmd),.physical_board_key(key0_event),
        .ld_irq_n(ld_irq_n == `PANEL_LD_IRQ_ACTIVE_LOW), .ld_rst_n(voice_reset_n), .ld_cs_n(ld_cs_raw),
        .light_pwm(light_active), .fan_pwm(fan_pwm_request), .relay_enable(relay_active),
        .warning_beep((rtc_voice_activity || navigation_beep) ? 2'd1:2'd0), .buzzer_enable(buzzer_active), .*
    );
    if (FAN_FEEDBACK_ENABLE) begin : monitored_fan
        fan_feedback #(.CLK_HZ(CLK_HZ), .PULSES_PER_REV(FAN_PULSES_PER_REV)) monitor (
            .clk(clk), .rst(rst), .run_requested(fan_level != 0),
            .tach_in(fan_tach), .drive_permitted(fan_drive_permitted),
            .status(fan_feedback_status), .reason(fan_feedback_reason),
            .value_valid(fan_rpm_valid), .value(fan_rpm), .fault_event(actuator_fault_valid)
        );
    end else begin : unmonitored_fan
        assign fan_drive_permitted = 1'b1;
        assign fan_feedback_status = `FB_UNAVAILABLE;
        assign fan_feedback_reason = `FB_REASON_NONE;
        assign fan_rpm_valid = 1'b0;
        assign fan_rpm = 0;
        assign actuator_fault_valid = 1'b0;
    end
    panel_storage #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .FACTORY_PROFILES(FACTORY_PROFILES), .ENABLE_SCHEDULE(ENABLE_SCHEDULE), .ENABLE_TUNING(`PANEL_ENABLE_TUNING), .FAN_LEVELS(FAN_LEVELS)) storage (
        .boot_done(storage_ready), .*
    );

    assign asr_filtered_error=asr_uart_byte_error;
    if(ASRPRO_BACKEND && ASR_TRUE_READBACK)begin : verified_speech
      home8_asr_readback checker_link(
        .clk(clk),.rst(rst),.tick_ms(tick_ms),.inhibit(manual_key_protect_active || key_valid || key_long || key0_event || quiet_active),
        .uart_valid(asr_uart_byte_valid),.uart_error(asr_uart_byte_error),.uart_byte(asr_uart_byte),
        .config_expected(asr_expected_flags),.legacy_valid(asr_filtered_valid),.legacy_byte(asr_filtered_byte),
        .tx_valid(asr_read_tx_valid),.tx_frame(asr_read_tx_frame),.tx_ready(asr_read_tx_ready),
        .commit(asr_read_commit),.committed(verified_value),.fault(asr_link_fault),.healthy(asr_link_healthy));
    end else begin
      assign asr_link_healthy=1'b1;assign asr_link_fault=0;
      assign asr_read_tx_valid=0;assign asr_read_tx_frame=0;assign asr_read_commit=0;assign verified_value=0;
      assign asr_filtered_valid=asr_uart_byte_valid;assign asr_filtered_byte=asr_uart_byte;
    end
    if(ASRPRO_BACKEND)begin : speech_overlay_rx
        voice_overlay_rx listening (.clk(clk),.rst(!voice_reset_n || manual_key_protect_active || !asr_link_healthy),
            .tick_ms(tick_ms),.valid(asr_filtered_valid),.err(asr_filtered_error),
            .octet(asr_filtered_byte),.speech_phase(raw_oled_speech_phase));
    end else assign raw_oled_speech_phase=0;
    wire editor_idle_cancel;
    panel_ui_idle editor_idle (.clk(clk),.rst(rst),.tick_ms(tick_ms),
        .active(setup_active || review_mode!=0),
        .activity(key_valid || key_long || key0_event || web_valid || event_valid || rtc_voice_activity || remote_rtc_valid || oled_speech_phase!=0),
        .cancel(editor_idle_cancel));
    panel_rtc_voice #(.CLK_HZ(CLK_HZ),.VERIFIED_INPUT(ASR_TRUE_READBACK)) rtc_voice (
        .clk(clk),.rst(!voice_reset_n),.rx(ld_sdo),
        .verified_valid(asr_read_commit && verified_value[7]),.verified_opcode({1'b0,verified_value[6:0]}),
        .allowed(asr_link_healthy && ASRPRO_BACKEND && ENABLE_SCHEDULE && storage_ready && !manual_key_protect_active && !quiet_active && !rtc_write_busy &&
                 !tune_active && review_mode==0 && !scene_busy && !confirm_pending && (!wake_required || voice_awake || setup_mode!=0)),
        .active(setup_mode!=0),.edit_valid(rtc_voice_valid),.edit_long(rtc_voice_long),
        .uart_byte_valid(asr_uart_byte_valid),.uart_byte_error(asr_uart_byte_error),.uart_byte(asr_uart_byte),
        .edit_cmd(rtc_voice_cmd),.activity(rtc_voice_activity));
    panel_rtc_control #(.FAN_LEVELS(FAN_LEVELS)) rtc_control (
        .clk(clk),.rst(rst),.ready(storage_ready && ENABLE_SCHEDULE),.storage_timer_loaded(storage_timer_loaded),
        .blocked(setup_mode!=0 || tune_active || review_mode!=0 || scene_busy || key_valid || key_long || rtc_voice_activity),
        .local_table_save(local_table_save),.local_clock_save(local_clock_save),
        .local_table_edit(local_table_edit),.local_clock_edit(local_clock_edit),.timer_table(timer_table),
        .remote_valid(remote_rtc_valid),.remote_id(remote_id),.remote_op(remote_op),.remote_slot(remote_slot),
        .remote_hour(remote_hour),.remote_minute(remote_minute),.remote_second(remote_second),.remote_config(remote_config),.remote_date(remote_date),
        .timer_done(timer_done),.timer_ok(timer_ok),.storage_timer_busy(storage_timer_busy),
        .clock_done(clock_done),.clock_ok(clock_ok),.write_busy(rtc_write_busy),
        .result_id(rtc_result_id),.result(rtc_result),.table_save(table_save),.clock_save(clock_save),
        .table_edit(table_edit),.clock_edit(clock_edit),.calendar_write(calendar_write),.date_edit(date_edit));
    if (ENABLE_SCHEDULE) begin : rtc_tasks
        panel_schedule #(.LONG_WARNING(LONG_TIMER_WARNING), .FINAL_SHORT_WARNINGS(FINAL_TIMER_WARNINGS)) schedule (
            .rtc_ok(calendar_valid), .reseed(clock_save || table_save), .*
        );
        panel_setup #(.OLED_KEYPAD(USE_OLED_KEYS),.FAN_LEVELS(FAN_LEVELS)) setup (
            .key_valid(editor_idle_cancel || (!rtc_write_busy && !tune_active && review_mode==0 && (keypad_editor_valid || (rtc_voice_valid && !manual_key_protect_active)))),
            .key_cmd(editor_idle_cancel ? `CMD_CANCEL : keypad_editor_valid ? keypad_editor_cmd:rtc_editor_command),
            .key_long(!rtc_write_busy && !tune_active && review_mode==0 && (keypad_editor_long || (!keypad_editor_valid && rtc_voice_long))),
            .table_save(local_table_save),.clock_save(local_clock_save),
            .table_edit(local_table_edit),.clock_edit(local_clock_edit), .*
        );
    end else begin : no_rtc_tasks
        assign {scheduled_valid, scheduled_scene, scheduled_devices, scheduled_device_cmds, scheduled_label_action, setup_target,
                warning_beep, seconds_left, setup_mode,
                setup_slot, setup_field, setup_scene, setup_time, setup_enabled,
                local_table_save, local_clock_save, local_table_edit, local_clock_edit, review_enter} = '0;
    end
    if (`PANEL_ENABLE_TUNING) begin : live_settings
        panel_tuning #(.FAN_LEVELS(FAN_LEVELS)) editor (
            .key_valid(editor_idle_cancel || key_valid),
            .key_cmd(editor_idle_cancel ? `CMD_CANCEL:key_cmd),
            .key0_event(key0_event && setup_mode == 0 && !rtc_write_busy && review_mode == 0 && storage_ready), .*
        );
    end else begin : fixed_settings
        assign {tune_active, tune_write, tune_values, tune_write_values,
                tune_field, tune_value, tune_status, voice_reconfigure} = 0;
    end
    if (ENABLE_REVIEW) begin : review_tools
        panel_review #(.CLK_HZ(CLK_HZ)) review (
            .key_valid(editor_idle_cancel || key_valid),
            .key_cmd(editor_idle_cancel ? `CMD_CANCEL:key_cmd),
            .review_enter(review_enter || (!`PANEL_ENABLE_TUNING && key0_event)),
            .interrupted(scheduled_valid || actuator_fault_valid ||
                         (key_valid && review_mode == 0)), .*
        );
    end else begin : no_review_tools
        assign debug_uart_tx = 1'b1;
        assign {review_mode, review_device, review_number_valid, review_noisy, review_listening,
                review_number, review_word, review_trials, review_attempts} = '0;
    end
    wire [7:0] lcd_db;
    assign oled_dc = lcd_db[0];
    // Independent 25 MHz display domain. Reset asserts with core reset and releases synchronously.
    reg display_div = 1'b0;
    always @(posedge clk) display_div <= ~display_div;
    wire display_clk;
    BUFG display_clk_buf (.I(display_div), .O(display_clk));
    (* ASYNC_REG = "TRUE" *) reg [2:0] display_reset_sync = 3'b111;
    always @(posedge display_clk or posedge rst)
        if (rst) display_reset_sync <= 3'b111;
        else display_reset_sync <= {display_reset_sync[1:0], 1'b0};
    wire display_rst = display_reset_sync[2];
    panel_lcd #(.ASYNC_VIEW(1), .ENABLE_BRIGHTNESS(1), .ENABLE_SYSTEM_STATUS(1), .ENABLE_NAV(USE_OLED_KEYS), .CLK_HZ(CLK_HZ/2), .LCD_SCK_HZ(LCD_SCK_HZ), .SHOW_TUNING(`PANEL_ENABLE_TUNING), .SHOW_SCHEDULE(ENABLE_SCHEDULE), .SHOW_REVIEW(ENABLE_REVIEW), .PRIORITY_ASR_FAULT(ASR_TRUE_READBACK), .EXPLICIT_PARAMETER_STATE(1), .FAN_LEVELS(FAN_LEVELS)) display (.clk(display_clk), .rst(display_rst), .source_clk(clk), .source_rst(rst), .key_page(oled_key_page), .oled_nav({oled_preview,oled_cursor}), .speech_phase(oled_speech_phase), .ui_status(asr_link_fault ? `UI_VOICE_FAULT : ui_status), .*);
endmodule


