`timescale 1ns / 1ps
// 系统集成（M5，E1 仿真）：语音 + 键盘 + 仲裁 + 三场景 + EEPROM/RTC + UI + 执行器
// 说明：
//   1. 不含物理 top/XDC；只暴露外设端口与调试信号，M6 再接入 top
//   2. EEPROM 上电恢复经 preset_valid 应用到 cmd_arbiter；场景完成后延迟 200ms 后台保存
//   3. EEPROM/RTC 共用 I2C 总线：请求保持 + bus_arbiter 授权，未授权主机保持释放
//   4. 显示链路：ui_ctrl(显示列表) -> gfx_list -> gfx_engine -> framebuffer -> oled_ssd1309_spi
//   5. M5 不启用 RTC 定时场景（rtc_event 固定 0）
module system_core #(
    parameter integer CLK_HZ            = 50_000_000,
    parameter integer VOICE_DELAY_SCALE = 1,
    parameter integer VOICE_SCLK_HZ     = 1_000_000,
    parameter integer OLED_CLK_DIV      = 8,
    parameter integer I2C_SCL_HZ        = 100_000
)(
    input  wire        clk,
    input  wire        rst_n,

    // 运行时调参（VIO，调试构建）
    input  wire [7:0]  tune_mic_gain,
    input  wire [7:0]  tune_vad,
    input  wire [7:0]  tune_vad_start,
    input  wire [7:0]  tune_pass_frame,
    input  wire        tune_apply,

    // 4x4 键盘
    output wire [3:0]  key_row,
    input  wire [3:0]  key_col,

    // PC 授时串口（板载 UART，8N1 9600）
    input  wire        uart_rxd,

    // JTAG/VIO 授时（软件脚本经下载器写入；未启用时接 0）
    input  wire [7:0]  vio_set_hour,
    input  wire [7:0]  vio_set_min,
    input  wire [7:0]  vio_set_sec,
    input  wire        vio_set_commit,

    // ESP32-S3 语音（UART + EN）
    output wire        voice_uart_tx,
    input  wire        voice_uart_rx,
    output wire        voice_en,

    // OLED
    output wire        oled_cs_n,
    output wire        oled_sclk,
    output wire        oled_sdin,
    output wire        oled_dc,
    output wire        oled_res_n,

    // 执行器
    output wire        light_pwm,
    output wire        fan_pwm,
    output wire        fan_in1,
    output wire        fan_in2,
    output wire        relay_out,
    output wire        beep,

    // I2C（EEPROM + RTC）
    output wire        iic_scl,
    inout  wire        iic_sda,

    // 语音模态（1=降噪，0=灵敏；供 top 选择调参）
    output wire        voice_mode,

    // 调试
    output wire [1:0]  dbg_light_level,
    output wire [1:0]  dbg_fan_level,
    output wire        dbg_socket,
    output wire        dbg_mute,
    output wire [1:0]  dbg_scene,
    output wire [4:0]  dbg_screen,
    output wire [3:0]  dbg_lock_status,
    output wire        dbg_silent,
    output wire        dbg_confirm,
    output wire [2:0]  dbg_unrecog_count,
    output wire [3:0]  dbg_voice_state,
    output wire [7:0]  dbg_voice_cmd,
    output wire        dbg_voice_event,
    output wire        dbg_key_event,
    output wire [3:0]  dbg_key_id,
    output wire        dbg_key_valid,
    output wire        dbg_scene_busy,
    output wire        dbg_eeprom_loaded,
    output wire        dbg_eeprom_error,
    output wire        dbg_rtc_valid,
    output wire        dbg_rtc_error,
    output wire        dbg_frame_busy,
    output wire        dbg_oled_init,
    output wire        dbg_engine_busy,
    output wire        dbg_render_req,
    output wire        dbg_render_done
);

    // ------------------------------------------------------------
    // 节拍
    // ------------------------------------------------------------
    wire tick_1ms;
    wire tick_1s;

    // 运行调参：apply 异步输入同步 + 上升沿单周期脉冲
    reg [1:0] tune_apply_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) tune_apply_sync <= 2'b00;
        else        tune_apply_sync <= {tune_apply_sync[0], tune_apply};
    end
    wire tune_apply_pulse = (tune_apply_sync == 2'b01);

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  (tick_1s)
    );

    // ------------------------------------------------------------
    // 键盘
    // ------------------------------------------------------------
    wire       key_valid;
    wire [3:0] key_id;

    key_matrix_scan #(
        .CLK_HZ           (CLK_HZ),
        .SETTLE_US        (20),
        .DEBOUNCE_SAMPLES (9)
    ) u_key (
        .clk           (clk),
        .rst_n         (rst_n),
        .row           (key_row),
        .col           (key_col),
        .key_valid     (key_valid),
        .key_id        (key_id),
        .matrix_stable (),
        .matrix_raw    ()
    );

    // ------------------------------------------------------------
    // 语音
    // ------------------------------------------------------------
    wire [7:0] voice_cmd_id;
    wire       voice_event;
    wire       voice_result_confirmed;
    wire       voice_unrecog_event;
    wire [1:0] voice_fail_cnt;
    wire       voice_abnormal;
    wire       voice_init_done;
    wire       voice_init_error;
    wire       voice_busy;
    wire [3:0] voice_state;

    wire       wake_mode;
    wire       window_open;
    wire [7:0] window_gen;
    wire       window_renew;
    wire       confirm_pending;   // r17.13：确认页状态同时作为 ESP 数字词窗口使能

    // P0：键盘 8/9 切换降噪/灵敏/唤醒时不再拉低 ESP EN 整芯片复位；
    // esp32_voice_ctrl 在 S_LISTEN 检测 voice_mode/wake_en 变化后软重配，
    // 保留上电首次由 init_req 触发的完整初始化流程。
    wire wake_mode_toggle;
    wire voice_mode_toggle;
    wire voice_init_hold; /* EEPROM 装载完成前保持语音模块复位 */

    wire voice_reset_req = 1'b0;

    esp32_voice_ctrl #(
        .CLK_HZ      (CLK_HZ),
        .BAUD        (115200),
        .RESET_MS    (100),
        .READY_MS    (5000),
        .ACK_MS      (50),
        .POLL_MS     (100),
        .RETRY_MAX   (3),
        .VERIFY_MAX  (3),
        .WORD_NUM    (28)
    ) u_voice (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .init_req              (voice_init_hold),
        .chip_reset_req        (voice_reset_req),
        .voice_mode            (voice_mode),
        .wake_en               (wake_mode),
        .window_open           (window_open),
        .window_gen            (window_gen),
        .window_renew          (window_renew),
        .numpad_open           (confirm_pending),
        .uart_tx               (voice_uart_tx),
        .uart_rx               (voice_uart_rx),
        .esp_en                (voice_en),
        .voice_cmd_id          (voice_cmd_id),
        .voice_event           (voice_event),
        .voice_result_confirmed(voice_result_confirmed),
        .unrecog_event         (voice_unrecog_event),
        .readback_fail_cnt     (voice_fail_cnt),
        .voice_abnormal        (voice_abnormal),
        .init_done             (voice_init_done),
        .init_error            (voice_init_error),
        .busy                  (voice_busy),
        .state                 (voice_state),
        .dbg_rx_type           (),
        .dbg_rx_seq            (),
        .dbg_tx_type           ()
    );

    // ------------------------------------------------------------
    // 仲裁 + 场景
    // ------------------------------------------------------------
    wire [1:0] light_set;
    wire [1:0] fan_set;
    wire       socket_set;
    wire       mute_set;
    wire [1:0] current_scene;

    wire       scene_req;
    wire [1:0] scene_id;
    wire       scene_force_all;
    wire       scene_preempt;
    wire       scene_busy;
    wire       scene_done;
    wire       scene_step_valid;
    wire [1:0] scene_step_obj;
    wire [1:0] scene_step_val;
    wire       scene_mute_target;

    wire [3:0] lock_status;
    wire       silent_active;
    wire [3:0] silent_sec;
    wire [2:0] unrecog_count;

    wire [2:0] confirm_sel;
    wire       confirm_kind;
    wire [3:0] reject_reason;
    wire       reject_valid;
    wire [3:0] arb_ui_msg;
    wire       arb_ui_msg_valid;
    wire       ui_activity;
    wire [7:0] last_voice_cmd;
    wire [1:0] arb_manual_kind;
    wire       beep_valid;
    wire [1:0] beep_mode;
    wire       voice_off;      // D 键：语音通道总开关（1=关闭）

    // ------------------------------------------------------------
    // RTC 定时（M9）
    // ------------------------------------------------------------
    wire        rtc_sample_valid;
    wire        rtc_valid;
    wire        rtc_prewarn;
    wire        rtc_countdown_active;
    wire [3:0]  rtc_countdown_sec;
    wire [1:0]  rtc_countdown_scene;
    wire        rtc_scene_req;
    wire [1:0]  rtc_scene_id;
    wire        rtc_scene_accept;

    wire        rtc_settings_active;
    wire        rtc_schedule_inhibit;
    wire        rtc_cfg_enable;
    wire [7:0]  rtc_cfg_hour, rtc_cfg_min, rtc_cfg_sec;
    wire [1:0]  rtc_cfg_scene;
    wire        rtc_edit_enable;
    wire [7:0]  rtc_edit_hour, rtc_edit_min, rtc_edit_sec;
    wire [1:0]  rtc_edit_scene;
    wire        rtc_cal_active;
    wire [7:0]  rtc_cal_hour, rtc_cal_min, rtc_cal_sec;
    wire        rtc_cfg_change;
    wire        rtc_cfg_save_req;
    wire        rtc_save_enable;
    wire [7:0]  rtc_save_hour, rtc_save_min, rtc_save_sec;
    wire [1:0]  rtc_save_scene;
    wire        rtc_set_req_cfg;
    wire [7:0]  rtc_set_hour_cfg, rtc_set_min_cfg, rtc_set_sec_cfg;
    wire        rtc_set_req_uart;
    wire [7:0]  rtc_set_hour_uart, rtc_set_min_uart, rtc_set_sec_uart;
    wire        rtc_set_req_vio;
    wire [7:0]  rtc_set_hour_vio, rtc_set_min_vio, rtc_set_sec_vio;
    wire        rtc_set_req;
    wire [7:0]  rtc_set_hour, rtc_set_min, rtc_set_sec;
    wire        rtc_set_done;
    wire        rtc_set_error;
    wire        rtc_set_busy;
    wire        rtc_time_set;

    wire        rtc_hash;
    wire        rtc_cancel_req;
    wire        rtc_cancel_beep;
    wire        cfg_key_beep;
    wire        key_to_cfg;
    wire        key_to_arb;

    reg         prewarn_beep_pending;
    reg  [10:0] prewarn_beep_ms;
    reg  [3:0]  prewarn_beep_drop_cnt;
    wire        prewarn_beep_issue;
    wire        beep_busy;
    wire        beep_valid_mux;
    wire [1:0]  beep_mode_mux;

    // 键盘路由：设置页按键只进配置控制；正常态 C 键进设置页；倒计时 # 取消本次
    // 键号 15（D）在任何页面都进仲裁器，不受设置页门控限制
    wire key_is_15 = (key_id == 4'd15);
    assign key_to_cfg = key_valid && !key_is_15 &&
                        (rtc_settings_active || (key_id == 4'd11));
    assign rtc_hash   = key_valid && (key_id == 4'd14) &&
                        rtc_countdown_active && !rtc_settings_active;
    assign key_to_arb = key_valid &&
                        (key_is_15 ||
                         (!rtc_settings_active && (key_id != 4'd11) && !rtc_hash));
    assign rtc_cancel_req = rtc_hash;
    assign rtc_cancel_beep = rtc_hash;

    // 设置页蜂鸣（2026-12-07 用户要求）：仅“进入设置页 / 保存退出 / 放弃退出”
    // 各一短鸣；页内调整键（1/2/3/A/4/5/6/B/7/8/0）不再逐键鸣叫。
    reg  rtc_settings_active_d;
    reg  cfg_page_beep;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rtc_settings_active_d <= 1'b0;
            cfg_page_beep         <= 1'b0;
        end else begin
            rtc_settings_active_d <= rtc_settings_active;
            cfg_page_beep         <= (rtc_settings_active != rtc_settings_active_d);
        end
    end
    assign cfg_key_beep = cfg_page_beep;

    // 预告三短鸣：蜂鸣器忙时最多等待 1s，超时丢弃并记录；不阻塞调度/执行器
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            prewarn_beep_pending  <= 1'b0;
            prewarn_beep_ms       <= 11'd0;
            prewarn_beep_drop_cnt <= 4'd0;
        end else begin
            if (rtc_settings_active || rtc_cancel_req || !rtc_valid) begin
                prewarn_beep_pending <= 1'b0;
                prewarn_beep_ms      <= 11'd0;
            end else if (rtc_prewarn) begin
                prewarn_beep_pending <= 1'b1;
                prewarn_beep_ms      <= 11'd1000;
            end else if (prewarn_beep_pending && tick_1ms) begin
                if (!beep_busy) begin
                    prewarn_beep_pending <= 1'b0;
                    prewarn_beep_ms      <= 11'd0;
                end else if (prewarn_beep_ms <= 11'd1) begin
                    prewarn_beep_pending  <= 1'b0;
                    prewarn_beep_ms       <= 11'd0;
                    prewarn_beep_drop_cnt <= prewarn_beep_drop_cnt + 4'd1;
                end else begin
                    prewarn_beep_ms <= prewarn_beep_ms - 11'd1;
                end
            end
        end
    end

    assign prewarn_beep_issue = prewarn_beep_pending && !beep_busy && tick_1ms &&
                                !rtc_settings_active && !rtc_cancel_req;

    assign beep_valid_mux = prewarn_beep_issue | rtc_cancel_beep | cfg_key_beep | beep_valid;
    assign beep_mode_mux  = prewarn_beep_issue ? 2'd3 :
                            rtc_cancel_beep  ? 2'd1 :
                            cfg_key_beep     ? 2'd1 : beep_mode;

    reg        preset_valid_r;
    reg [1:0]  preset_scene_r;
    reg [1:0]  preset_light_r;
    reg [1:0]  preset_fan_r;
    reg        preset_socket_r;
    reg        preset_mute_r;
    reg        preset_wake_r;
    reg        preset_voice_mode_r;

    cmd_arbiter #(
        .LOCK_MS       (10000),
        .SILENT_MS     (5000),
        .CONFIRM_MS    (10000),
        .MUTE_DELAY_MS (100)
    ) u_arb (
        .clk                 (clk),
        .rst_n               (rst_n),
        .tick_1ms            (tick_1ms),
        .voice_event         (voice_event),
        .voice_cmd_id        (voice_cmd_id),
        .voice_unrecog_event (voice_unrecog_event),
        .voice_abnormal      (voice_abnormal),
        .key_event           (key_to_arb),
        .key_id              (key_id),
        .scene_busy          (scene_busy),
        .scene_done          (scene_done),
        .scene_step_valid    (scene_step_valid),
        .scene_step_obj      (scene_step_obj),
        .scene_step_val      (scene_step_val),
        .scene_req           (scene_req),
        .scene_id            (scene_id),
        .scene_force_all     (scene_force_all),
        .scene_preempt       (scene_preempt),
        .rtc_scene_req       (rtc_scene_req),
        .rtc_scene_id        (rtc_scene_id),
        .rtc_prewarn         (rtc_prewarn),
        .rtc_scene_accept    (rtc_scene_accept),
        .preset_valid        (preset_valid_r),
        .preset_scene        (preset_scene_r),
        .preset_light        (preset_light_r),
        .preset_fan          (preset_fan_r),
        .preset_socket       (preset_socket_r),
        .preset_mute         (preset_mute_r),
        .preset_wake         (preset_wake_r),
        .preset_voice_mode   (preset_voice_mode_r),
        .light_set           (light_set),
        .fan_set             (fan_set),
        .socket_set          (socket_set),
        .mute_set            (mute_set),
        .current_scene       (current_scene),
        .beep_valid          (beep_valid),
        .beep_mode           (beep_mode),
        .ui_msg              (arb_ui_msg),
        .ui_msg_valid        (arb_ui_msg_valid),
        .ui_activity         (ui_activity),
        .last_voice_cmd      (last_voice_cmd),
        .manual_kind         (arb_manual_kind),
        .lock_status         (lock_status),
        .wake_mode           (wake_mode),
        .window_open         (window_open),
        .window_gen          (window_gen),
        .window_renew        (window_renew),
        .voice_mode          (voice_mode),
        .voice_mode_toggle   (voice_mode_toggle),
        .wake_mode_toggle    (wake_mode_toggle),
        .voice_off           (voice_off),
        .silent_active       (silent_active),
        .silent_sec          (silent_sec),
        .unrecog_count       (unrecog_count),
        .confirm_pending     (confirm_pending),
        .confirm_sel         (confirm_sel),
        .confirm_kind        (confirm_kind),
        .reject_reason       (reject_reason),
        .reject_valid        (reject_valid)
    );

    scene_sequencer #(
        .FAN_DELAY_MS    (200),
        .SOCKET_DELAY_MS (400)
    ) u_scene (
        .clk             (clk),
        .rst_n           (rst_n),
        .tick_1ms        (tick_1ms),
        .start           (scene_req),
        .start_force_all (scene_force_all),
        .scene_id        (scene_id),
        .preempt         (scene_preempt),
        .lock_status     (lock_status),
        .busy            (scene_busy),
        .done            (scene_done),
        .step_valid      (scene_step_valid),
        .step_obj        (scene_step_obj),
        .step_val        (scene_step_val),
        .mute_target     (scene_mute_target)
    );

    // ------------------------------------------------------------
    // 执行器
    // ------------------------------------------------------------
    // 灯光：扩展板灯珠（F2.0，L16 -> R1 100R -> LED 阳极 -> GND，高有效）
    // 档位：0 关 / 1 中 20% / 2 亮 100%。中档刻意压低，拉开肉眼可辨的档位差距
    // （2026-12-05 灯珠实测后定为 100% / 20%）。只做调光，无附加灯效。
    led_lamp_ctrl #(
        .PWM_PERIOD  (16384),        // 14bit，3.05kHz @50MHz
        .ACTIVE_LOW  (0),            // 高电平点亮
        .DUTY_LV1    (3277),         // 中档 20%
        .DUTY_LV2    (16384)         // 亮档 100%
    ) u_led (
        .clk      (clk),
        .rst_n    (rst_n),
        .level    (light_set),
        .lamp_pwm (light_pwm)
    );

    fan_ctrl #(
        .CLK_HZ        (CLK_HZ),
        .PWM_HZ        (25_000),
        .SOFT_START_MS (100)
    ) u_fan (
        .clk      (clk),
        .rst_n    (rst_n),
        .level    (fan_set),
        .fan_pwm  (fan_pwm),
        .fan_in1  (fan_in1),
        .fan_in2  (fan_in2),
        .active   ()
    );

    // 预告三短鸣必须可感知（2026-12-08 用户要求）：不受任何静音影响。
    //   场景默认静音（睡眠/离家）与手动静音（Q07/语音）均不得吞掉预告；
    //   预告窗口内蜂鸣器 mute 强制为 0，窗口外维持原有 Q07 语义。
    reg        prewarn_beep_window;
    reg [9:0]  prewarn_beep_win_ms;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            prewarn_beep_window  <= 1'b0;
            prewarn_beep_win_ms  <= 10'd0;
        end else begin
            if (prewarn_beep_issue) begin
                prewarn_beep_window <= 1'b1;
                prewarn_beep_win_ms <= 10'd700;   // 覆盖三短鸣 3×200ms
            end else if (prewarn_beep_window && tick_1ms) begin
                if (prewarn_beep_win_ms <= 10'd1) begin
                    prewarn_beep_window <= 1'b0;
                    prewarn_beep_win_ms <= 10'd0;
                end else begin
                    prewarn_beep_win_ms <= prewarn_beep_win_ms - 10'd1;
                end
            end
        end
    end

    // 预告窗口内：静音被完全绕过；窗口外维持原有 Q07 语义。
    // 注意：prewarn_beep_window 是寄存器输出，晚于 prewarn_beep_issue 一拍，
    // 而 issue 当拍就驱动 beep_valid_mux；故必须并入 issue 本身，
    // 否则预告请求会在窗口生效前被静音吞掉。
    wire beep_mute = (prewarn_beep_window || prewarn_beep_issue) ? 1'b0 : mute_set;

    beep_ctrl #(
        .CLK_HZ  (CLK_HZ),
        .BEEP_MS (100)
    ) u_beep (
        .clk         (clk),
        .rst_n       (rst_n),
        .beep_valid  (beep_valid_mux),
        .beep_mode   (beep_mode_mux),
        .mute        (beep_mute),
        .beep        (beep),
        .busy        (beep_busy)
    );

    socket_ctrl u_socket (
        .clk       (clk),
        .rst_n     (rst_n),
        .socket_on (socket_set),
        .relay_out (relay_out)
    );

    // ------------------------------------------------------------
    // UI / 显示
    // ------------------------------------------------------------
    wire [4:0] screen_id;
    wire       main_active;
    wire [7:0] rtc_hour_bcd;
    wire [7:0] rtc_min_bcd;
    wire [7:0] rtc_sec_bcd;
    wire       render_busy;
    wire       render_done;
    wire       frame_busy;

    reg        inj_valid;
    reg [3:0]  inj_msg;
    wire [3:0] ui_msg_comb  = inj_valid ? inj_msg : arb_ui_msg;
    wire       ui_msg_valid_comb = inj_valid | arb_ui_msg_valid;

    // P2 主页面布局验收构建：屏蔽临时消息切屏，让主页面常显（语音/按键执行仍生效）
`ifdef M8_MAIN_FORCE
    wire ui_msg_valid_eff = 1'b0;
`else
`ifdef M8_MAIN_STATIC
    wire ui_msg_valid_eff = 1'b0;
`else
`ifdef M8_MAIN_ONLY
    wire ui_msg_valid_eff = 1'b0;
`else
    wire ui_msg_valid_eff = ui_msg_valid_comb;
`endif
`endif
`endif

    // P2 静态版式验收：固定字段，便于与仿真图逐项比对
`ifdef M8_MAIN_FORCE
    wire [1:0] ui_scene  = 2'd1;
    wire [1:0] ui_light  = 2'd1;
    wire [1:0] ui_fan    = 2'd2;
    wire       ui_socket = 1'b1;
    wire       ui_mute   = 1'b1;
    wire [7:0] ui_hour   = 8'h12;
    wire [7:0] ui_min    = 8'h34;
    wire [7:0] ui_sec    = 8'h56;
    wire [3:0] ui_lock   = 4'd0;
    wire [3:0] ui_vstate = 4'd0;
    wire       ui_vevent = 1'b0;
`else
`ifdef M8_MAIN_STATIC
    wire [1:0] ui_scene  = 2'd1;
    wire [1:0] ui_light  = 2'd1;
    wire [1:0] ui_fan    = 2'd2;
    wire       ui_socket = 1'b1;
    wire       ui_mute   = 1'b1;
    wire [7:0] ui_hour   = 8'h12;
    wire [7:0] ui_min    = 8'h34;
    wire [7:0] ui_sec    = 8'h56;
    wire [3:0] ui_lock   = 4'd0;
    wire [3:0] ui_vstate = 4'd0;
    wire       ui_vevent = 1'b0;
`else
    wire [1:0] ui_scene  = current_scene;
    wire [1:0] ui_light  = light_set;
    wire [1:0] ui_fan    = fan_set;
    wire       ui_socket = socket_set;
    wire       ui_mute   = mute_set;
    wire [7:0] ui_hour   = rtc_hour_bcd;
    wire [7:0] ui_min    = rtc_min_bcd;
    wire [7:0] ui_sec    = rtc_sec_bcd;
    wire [3:0] ui_lock   = lock_status;
    wire [3:0] ui_vstate = voice_state;
    wire       ui_vevent = voice_event && !voice_off;
`endif
`endif

    wire       fb_we;
    wire [9:0] fb_waddr;
    wire [7:0] fb_wdata;
    wire [9:0] fb_raddr;
    wire [7:0] fb_rdata;

    // 当前渲染请求（供 ILA 观测）
    wire       render_req;

    // gfx_engine 通路
    wire        gfx_eng_sel;
    wire [9:0]  gfx_fb_raddr;
    wire [7:0]  gfx_fb_rdata;
    wire        gfx_engine_busy;
    wire        gfx_refresh_done;
    wire        gfx_fb_we;
    wire [9:0]  gfx_fb_waddr;
    wire [7:0]  gfx_fb_wdata;

    wire        gl_we;
    wire [6:0]  gl_waddr;
    wire [23:0] gl_wdata;
    wire [6:0]  gl_raddr;
    wire [23:0] gl_rdata;
    wire        rl_we;
    wire [4:0]  rl_waddr;
    wire [26:0] rl_wdata;
    wire [4:0]  rl_raddr;
    wire [26:0] rl_rdata;

    // 主页面显示列表（ui_ctrl -> gfx_list）
    wire        main_glyph_we;
    wire [6:0]  main_glyph_waddr;
    wire [23:0] main_glyph_wdata;
    wire        main_rect_we;
    wire [4:0]  main_rect_waddr;
    wire [26:0] main_rect_wdata;
    wire        main_refresh_req;

    // 消息页显示列表（ui_ctrl -> gfx_list）
    wire        msg_glyph_we;
    wire [6:0]  msg_glyph_waddr;
    wire [23:0] msg_glyph_wdata;
    wire        msg_rect_we;
    wire [4:0]  msg_rect_waddr;
    wire [26:0] msg_rect_wdata;
    wire        msg_refresh_req;

`ifdef M8_FONT_TEST
    // P0 字模验证构建：整屏由测试页生成器接管
    wire ft_refresh_done;
    assign render_busy = 1'b0;
    assign render_done = ft_refresh_done;
    assign render_req  = 1'b0;
    assign screen_id   = 5'd0;
    assign main_active = 1'b0;
    assign gfx_eng_sel = 1'b0;
    assign gfx_fb_raddr= 10'd0;

    ui_font_test #(
        .CLK_HZ  (CLK_HZ),
        .PAGE_MS (3000)
    ) u_font_test (
        .clk          (clk),
        .rst_n        (rst_n),
        .display_busy (frame_busy),
        .refresh_done (ft_refresh_done),
        .fb_we        (fb_we),
        .fb_addr      (fb_waddr),
        .fb_wdata     (fb_wdata)
    );
`else
`ifdef M8_GFX_TEST
    // P1 渲染架构验证构建：静态测试场景 -> 显示列表 -> gfx_engine
    wire gfx_refresh_req;
    assign render_busy = gfx_engine_busy;
    assign render_done = gfx_refresh_done;
    assign render_req  = gfx_refresh_req;
    assign screen_id   = 5'd0;
    assign main_active = 1'b1;

    gfx_list u_gfx_list (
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
        .CLK_HZ    (CLK_HZ),
        .PERIOD_MS (1000)
    ) u_gfx_scene (
        .clk         (clk),
        .rst_n       (rst_n),
        .glyph_we    (gl_we),
        .glyph_waddr (gl_waddr),
        .glyph_wdata (gl_wdata),
        .rect_we     (rl_we),
        .rect_waddr  (rl_waddr),
        .rect_wdata  (rl_wdata),
        .refresh_req (gfx_refresh_req),
        .engine_busy (gfx_engine_busy)
    );

    gfx_engine u_gfx_engine (
        .clk          (clk),
        .rst_n        (rst_n),
        .refresh_req  (gfx_refresh_req),
        .engine_busy  (gfx_engine_busy),
        .refresh_done (gfx_refresh_done),
        .display_busy (frame_busy),
        .gl_raddr     (gl_raddr),
        .gl_rdata     (gl_rdata),
        .rl_raddr     (rl_raddr),
        .rl_rdata     (rl_rdata),
        .fb_we        (fb_we),
        .fb_waddr     (fb_waddr),
        .fb_wdata     (fb_wdata),
        .fb_raddr     (gfx_fb_raddr),
        .fb_rdata     (gfx_fb_rdata),
        .eng_sel      (gfx_eng_sel)
    );
`else
    // ---------------- P3 正式路径 ----------------
    // 主页面 / 消息页：ui_* -> 显示列表写口 mux -> gfx_list -> gfx_engine
    ui_ctrl #(
        .IDLE_MS (10000),
        .MSG_MS  (1500)
    ) u_ui (
        .clk              (clk),
        .rst_n            (rst_n),
        .tick_1ms         (tick_1ms),
        .ui_msg_valid     (ui_msg_valid_eff),
        .ui_msg           (ui_msg_comb),
        .manual_kind      (arb_manual_kind),
        .activity         (ui_activity),
        .last_voice_cmd   (last_voice_cmd),
        .silent_active    (silent_active),
        .silent_sec       (silent_sec),
        .confirm_pending  (confirm_pending),
        .confirm_sel      (confirm_sel),
        .confirm_kind     (confirm_kind),
        .scene_busy       (scene_busy),
        .scene_start      (scene_req),
        .scene_done       (scene_done),
        .lock_status      (ui_lock),
        .wake_mode        (wake_mode),
        .window_open      (window_open),
        .voice_mode       (voice_mode),
        .voice_off        (voice_off),
        .voice_state      (ui_vstate),
        .voice_event      (ui_vevent),
        .scene            (ui_scene),
        .light_level      (ui_light),
        .fan_level        (ui_fan),
        .socket_on        (ui_socket),
        .mute             (ui_mute),
        .rtc_hour_bcd     (ui_hour),
        .rtc_min_bcd      (ui_min),
        .rtc_sec_bcd      (ui_sec),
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
        .render_busy      (render_busy),
        .render_done      (render_done),
        .display_busy     (frame_busy),
        .screen_id        (screen_id),
        .main_active      (main_active),
        .main_glyph_we    (main_glyph_we),
        .main_glyph_waddr (main_glyph_waddr),
        .main_glyph_wdata (main_glyph_wdata),
        .main_rect_we     (main_rect_we),
        .main_rect_waddr  (main_rect_waddr),
        .main_rect_wdata  (main_rect_wdata),
        .main_refresh_req (main_refresh_req),
        .msg_glyph_we     (msg_glyph_we),
        .msg_glyph_waddr  (msg_glyph_waddr),
        .msg_glyph_wdata  (msg_glyph_wdata),
        .msg_rect_we      (msg_rect_we),
        .msg_rect_waddr   (msg_rect_waddr),
        .msg_rect_wdata   (msg_rect_wdata),
        .msg_refresh_req  (msg_refresh_req)
    );

    // 显示列表写口按 main_active 选择；两页互斥，非活动页处于复位
    assign gl_we    = main_active ? main_glyph_we    : msg_glyph_we;
    assign gl_waddr = main_active ? main_glyph_waddr : msg_glyph_waddr;
    assign gl_wdata = main_active ? main_glyph_wdata : msg_glyph_wdata;
    assign rl_we    = main_active ? main_rect_we     : msg_rect_we;
    assign rl_waddr = main_active ? main_rect_waddr  : msg_rect_waddr;
    assign rl_wdata = main_active ? main_rect_wdata  : msg_rect_wdata;
    assign render_req = main_active ? main_refresh_req : msg_refresh_req;

    gfx_list u_gfx_list (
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

    gfx_engine u_gfx_engine (
        .clk          (clk),
        .rst_n        (rst_n),
        .refresh_req  (render_req),
        .engine_busy  (gfx_engine_busy),
        .refresh_done (gfx_refresh_done),
        .display_busy (frame_busy),
        .gl_raddr     (gl_raddr),
        .gl_rdata     (gl_rdata),
        .rl_raddr     (rl_raddr),
        .rl_rdata     (rl_rdata),
        .fb_we        (gfx_fb_we),
        .fb_waddr     (gfx_fb_waddr),
        .fb_wdata     (gfx_fb_wdata),
        .fb_raddr     (gfx_fb_raddr),
        .fb_rdata     (gfx_fb_rdata),
        .eng_sel      (gfx_eng_sel)
    );

    assign fb_we       = gfx_fb_we;
    assign fb_waddr    = gfx_fb_waddr;
    assign fb_wdata    = gfx_fb_wdata;
    assign render_busy = gfx_engine_busy;
    assign render_done = gfx_refresh_done;
`endif
`endif

    framebuffer_128x64 u_fb (
        .clk       (clk),
        .we        (fb_we),
        .waddr     (fb_waddr),
        .wdata     (fb_wdata),
        .raddr     (fb_raddr),
        .rdata     (fb_rdata),
        .raddr_eng (gfx_fb_raddr),
        .eng_sel   (gfx_eng_sel),
        .rdata_eng (gfx_fb_rdata)
    );

    wire frame_req;
    wire frame_done;
    wire oled_init_done;
    reg  frame_pending;

    assign frame_req = frame_pending && !frame_busy && oled_init_done;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frame_pending <= 1'b0;
        end else begin
            if (frame_req) begin
                frame_pending <= 1'b0;
            end
            if (render_done) begin
                frame_pending <= 1'b1;
            end
        end
    end

    oled_ssd1309_spi #(
        .CLK_HZ   (CLK_HZ),
        .CLK_DIV  (OLED_CLK_DIV),
        .RESET_MS (10)
    ) u_oled (
        .clk       (clk),
        .rst_n     (rst_n),
        .frame_req (frame_req),
        .frame_busy(frame_busy),
        .frame_done(frame_done),
        .fb_addr   (fb_raddr),
        .fb_data   (fb_rdata),
        .oled_cs_n (oled_cs_n),
        .oled_sclk (oled_sclk),
        .oled_sdin (oled_sdin),
        .oled_dc   (oled_dc),
        .oled_res_n(oled_res_n),
        .init_done (oled_init_done)
    );

    // ------------------------------------------------------------
    // EEPROM（上电恢复 / 场景保存）
    // ------------------------------------------------------------
    wire        e_load_done;
    wire        e_load_error;
    wire [1:0]  e_current_scene;
    wire        e_mute;
    wire        e_wake;
    wire        e_voice_mode;
    wire [1:0]  e_s0_light, e_s0_fan;
    wire [1:0]  e_s1_light, e_s1_fan;
    wire [1:0]  e_s2_light, e_s2_fan;

    wire        e_save_req;
    wire [1:0]  e_save_scene;
    wire        e_save_mute;
    wire        e_save_wake;
    wire        e_save_voice_mode;
    wire [1:0]  e_save_s0_light, e_save_s0_fan;
    wire [1:0]  e_save_s1_light, e_save_s1_fan;
    wire [1:0]  e_save_s2_light, e_save_s2_fan;
    wire        e_save_busy;
    wire        e_save_done;
    wire        e_save_error;

    wire        e_rtc_enable;
    wire [7:0]  e_rtc_hour, e_rtc_min, e_rtc_sec;
    wire [1:0]  e_rtc_scene;
    wire        e_save_rtc_enable;
    wire [7:0]  e_save_rtc_hour, e_save_rtc_min, e_save_rtc_sec;
    wire [1:0]  e_save_rtc_scene;
    reg         rtc_cfg_save_pending;
    reg         e_save_is_cfg;
    wire        rtc_cfg_save_issue = rtc_cfg_save_pending && !e_save_busy && !scene_busy;
    // 配置控制只接收“配置保存”的结果，不能被场景保存结果提前解锁
    wire        rtc_cfg_save_done_w  = e_save_done  && e_save_is_cfg;
    wire        rtc_cfg_save_error_w = e_save_error && e_save_is_cfg;

    wire        e_i2c_req;
    wire [6:0]  e_i2c_dev;
    wire        e_i2c_rd;
    wire [15:0] e_i2c_addr;
    wire [1:0]  e_i2c_addr_bytes;
    wire [5:0]  e_i2c_len;
    wire        e_i2c_wr_en;
    wire [4:0]  e_i2c_wr_addr;
    wire [7:0]  e_i2c_wr_data;
    wire [4:0]  e_i2c_rd_addr;
    wire [7:0]  e_i2c_rd_data;
    wire        e_i2c_done;
    wire        e_i2c_ack_error;

    eeprom_store #(
        .CLK_HZ  (CLK_HZ),
        .DEV_ADDR(7'h50),
        .ADDR_A  (16'h0000),
        .ADDR_B  (16'h0020)
    ) u_eeprom (
        .clk           (clk),
        .rst_n         (rst_n),
        .load_done     (e_load_done),
        .load_error    (e_load_error),
        .current_scene (e_current_scene),
        .mute_out      (e_mute),
        .wake_out      (e_wake),
        .voice_mode_out(e_voice_mode),
        .rtc_enable_out(e_rtc_enable),
        .rtc_hour_out  (e_rtc_hour),
        .rtc_min_out   (e_rtc_min),
        .rtc_sec_out   (e_rtc_sec),
        .rtc_scene_out (e_rtc_scene),
        .scene0_light  (e_s0_light),
        .scene0_fan    (e_s0_fan),
        .scene1_light  (e_s1_light),
        .scene1_fan    (e_s1_fan),
        .scene2_light  (e_s2_light),
        .scene2_fan    (e_s2_fan),
        .save_req      (e_save_req),
        .save_scene    (e_save_scene),
        .save_mute     (e_save_mute),
        .save_wake     (e_save_wake),
        .save_voice_mode(e_save_voice_mode),
        .save_rtc_valid(1'b1),
        .save_rtc_enable(e_save_rtc_enable),
        .save_rtc_hour (e_save_rtc_hour),
        .save_rtc_min  (e_save_rtc_min),
        .save_rtc_sec  (e_save_rtc_sec),
        .save_rtc_scene(e_save_rtc_scene),
        .save_s0_light (e_save_s0_light),
        .save_s0_fan   (e_save_s0_fan),
        .save_s1_light (e_save_s1_light),
        .save_s1_fan   (e_save_s1_fan),
        .save_s2_light (e_save_s2_light),
        .save_s2_fan   (e_save_s2_fan),
        .save_busy     (e_save_busy),
        .save_done     (e_save_done),
        .save_error    (e_save_error),
        .i2c_req       (e_i2c_req),
        .i2c_dev       (e_i2c_dev),
        .i2c_rd        (e_i2c_rd),
        .i2c_addr      (e_i2c_addr),
        .i2c_addr_bytes(e_i2c_addr_bytes),
        .i2c_len       (e_i2c_len),
        .i2c_wr_en     (e_i2c_wr_en),
        .i2c_wr_addr   (e_i2c_wr_addr),
        .i2c_wr_data   (e_i2c_wr_data),
        .i2c_rd_addr   (e_i2c_rd_addr),
        .i2c_rd_data   (e_i2c_rd_data),
        .i2c_done      (e_i2c_done),
        .i2c_ack_error (e_i2c_ack_error)
    );

    // 配置保存请求挂起/保存类型选择：用户显式保存优先，场景保存等待其完成
    assign e_save_rtc_enable = e_save_is_cfg ? rtc_save_enable : rtc_cfg_enable;
    assign e_save_rtc_hour   = e_save_is_cfg ? rtc_save_hour   : rtc_cfg_hour;
    assign e_save_rtc_min    = e_save_is_cfg ? rtc_save_min    : rtc_cfg_min;
    assign e_save_rtc_sec    = e_save_is_cfg ? rtc_save_sec    : rtc_cfg_sec;
    assign e_save_rtc_scene  = e_save_is_cfg ? rtc_save_scene  : rtc_cfg_scene;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rtc_cfg_save_pending <= 1'b0;
            e_save_is_cfg        <= 1'b0;
        end else begin
            if (rtc_cfg_save_req)
                rtc_cfg_save_pending <= 1'b1;
            // 先清旧保存结果，再由新发出的配置保存置位，避免旧 save_done 电平误清类型
            if (e_save_done || e_save_error)
                e_save_is_cfg <= 1'b0;
            if (rtc_cfg_save_issue) begin
                rtc_cfg_save_pending <= 1'b0;
                e_save_is_cfg        <= 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // RTC
    // ------------------------------------------------------------
    wire [7:0] rtc_day_bcd;
    wire [7:0] rtc_month_bcd;
    wire [7:0] rtc_year_bcd;
    wire       rtc_read_error;

    wire        r_i2c_req;
    wire [6:0]  r_i2c_dev;
    wire        r_i2c_rd;
    wire [15:0] r_i2c_addr;
    wire [1:0]  r_i2c_addr_bytes;
    wire [5:0]  r_i2c_len;
    wire [4:0]  r_i2c_rd_addr;
    wire [7:0]  r_i2c_rd_data;
    wire        r_i2c_done;
    wire        r_i2c_ack_error;
    wire        r_i2c_wr_en;
    wire [4:0]  r_i2c_wr_addr;
    wire [7:0]  r_i2c_wr_data;

    pcf8563_rtc #(
        .CLK_HZ  (CLK_HZ),
        .DEV_ADDR(7'h51)
    ) u_rtc (
        .clk          (clk),
        .rst_n        (rst_n),
        .hour_bcd     (rtc_hour_bcd),
        .min_bcd      (rtc_min_bcd),
        .sec_bcd      (rtc_sec_bcd),
        .day_bcd      (rtc_day_bcd),
        .month_bcd    (rtc_month_bcd),
        .year_bcd     (rtc_year_bcd),
        .valid        (rtc_valid),
        .sample_valid (rtc_sample_valid),
        .read_error   (rtc_read_error),
        .set_req      (rtc_set_req),
        .set_hour     (rtc_set_hour),
        .set_min      (rtc_set_min),
        .set_sec      (rtc_set_sec),
        .set_done     (rtc_set_done),
        .set_error    (rtc_set_error),
        .set_busy     (rtc_set_busy),
        .i2c_req      (r_i2c_req),
        .i2c_dev      (r_i2c_dev),
        .i2c_rd       (r_i2c_rd),
        .i2c_addr     (r_i2c_addr),
        .i2c_addr_bytes(r_i2c_addr_bytes),
        .i2c_len      (r_i2c_len),
        .i2c_wr_en    (r_i2c_wr_en),
        .i2c_wr_addr  (r_i2c_wr_addr),
        .i2c_wr_data  (r_i2c_wr_data),
        .i2c_rd_addr  (r_i2c_rd_addr),
        .i2c_rd_data  (r_i2c_rd_data),
        .i2c_done     (r_i2c_done),
        .i2c_ack_error(r_i2c_ack_error)
    );

    // ------------------------------------------------------------
    // RTC 定时调度 / 配置控制（M9）
    // ------------------------------------------------------------
    rtc_scheduler u_rtc_sched (
        .clk             (clk),
        .rst_n           (rst_n),
        .rtc_valid       (rtc_valid),
        .sample_valid    (rtc_sample_valid),
        .hour_bcd        (rtc_hour_bcd),
        .min_bcd         (rtc_min_bcd),
        .sec_bcd         (rtc_sec_bcd),
        .cfg_enable      (rtc_cfg_enable),
        .cfg_hour        (rtc_cfg_hour),
        .cfg_min         (rtc_cfg_min),
        .cfg_sec         (rtc_cfg_sec),
        .cfg_scene       (rtc_cfg_scene),
        .cfg_change      (rtc_cfg_change),
        .time_set        (rtc_time_set),
        .schedule_inhibit(rtc_schedule_inhibit),
        .cancel_req      (rtc_cancel_req),
        .scene_accept    (rtc_scene_accept),
        .prewarn_req     (rtc_prewarn),
        .countdown_active(rtc_countdown_active),
        .countdown_sec   (rtc_countdown_sec),
        .countdown_scene (rtc_countdown_scene),
        .scene_req       (rtc_scene_req),
        .scene_id        (rtc_scene_id)
    );

    rtc_config_ctrl u_rtc_cfg (
        .clk             (clk),
        .rst_n           (rst_n),
        .key_event       (key_to_cfg),
        .key_id          (key_id),
        .load_valid      (e_load_done),
        .load_enable     (e_rtc_enable),
        .load_hour       (e_rtc_hour),
        .load_min        (e_rtc_min),
        .load_sec        (e_rtc_sec),
        .load_scene      (e_rtc_scene),
        .rtc_hour_bcd    (rtc_hour_bcd),
        .rtc_min_bcd     (rtc_min_bcd),
        .rtc_sec_bcd     (rtc_sec_bcd),
        .save_done       (rtc_cfg_save_done_w),
        .save_error      (rtc_cfg_save_error_w),
        .settings_active (rtc_settings_active),
        .cal_active      (rtc_cal_active),
        .schedule_inhibit(rtc_schedule_inhibit),
        .cfg_enable      (rtc_cfg_enable),
        .cfg_hour        (rtc_cfg_hour),
        .cfg_min         (rtc_cfg_min),
        .cfg_sec         (rtc_cfg_sec),
        .cfg_scene       (rtc_cfg_scene),
        .edit_enable     (rtc_edit_enable),
        .edit_hour       (rtc_edit_hour),
        .edit_min        (rtc_edit_min),
        .edit_sec        (rtc_edit_sec),
        .edit_scene      (rtc_edit_scene),
        .cal_hour        (rtc_cal_hour),
        .cal_min         (rtc_cal_min),
        .cal_sec         (rtc_cal_sec),
        .cfg_change      (rtc_cfg_change),
        .rtc_set_req     (rtc_set_req_cfg),
        .rtc_set_hour    (rtc_set_hour_cfg),
        .rtc_set_min     (rtc_set_min_cfg),
        .rtc_set_sec     (rtc_set_sec_cfg),
        .save_req        (rtc_cfg_save_req),
        .save_enable     (rtc_save_enable),
        .save_hour       (rtc_save_hour),
        .save_min        (rtc_save_min),
        .save_sec        (rtc_save_sec),
        .save_scene      (rtc_save_scene)
    );

    // 校时完成（成功）后通知调度器重建基线，避免时间跳变误触发
    assign rtc_time_set = rtc_set_done && !rtc_set_error;

    // ------------------------------------------------------------
    // PC 串口授时（9600 8N1，帧 "T" + HHMMSS + 换行）
    // 设置页打开时手动校时优先，串口帧不打断设置
    // ------------------------------------------------------------
    wire       uart_rx_valid;
    wire [7:0] uart_rx_data;

    uart_rx #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (9600)
    ) u_uart_rx (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx       (uart_rxd),
        .rx_valid (uart_rx_valid),
        .rx_data  (uart_rx_data)
    );

    uart_time_sync #(
        .CLK_HZ (CLK_HZ)
    ) u_uart_time (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx_valid (uart_rx_valid),
        .rx_data  (uart_rx_data),
        .set_req  (rtc_set_req_uart),
        .set_hour (rtc_set_hour_uart),
        .set_min  (rtc_set_min_uart),
        .set_sec  (rtc_set_sec_uart)
    );

    // ------------------------------------------------------------
    // JTAG/VIO 授时（下载器）
    // ------------------------------------------------------------
    vio_time_sync u_vio_time (
        .clk        (clk),
        .rst_n      (rst_n),
        .vio_hour   (vio_set_hour),
        .vio_min    (vio_set_min),
        .vio_sec    (vio_set_sec),
        .vio_commit (vio_set_commit),
        .set_req    (rtc_set_req_vio),
        .set_hour   (rtc_set_hour_vio),
        .set_min    (rtc_set_min_vio),
        .set_sec    (rtc_set_sec_vio)
    );

    wire uart_set_gated = rtc_set_req_uart && !rtc_settings_active;
    wire vio_set_gated  = rtc_set_req_vio && !rtc_settings_active &&
                          (rtc_set_hour_vio <= 8'd23) &&
                          (rtc_set_min_vio  <= 8'd59) &&
                          (rtc_set_sec_vio  <= 8'd59);
    assign rtc_set_req  = rtc_set_req_cfg | uart_set_gated | vio_set_gated;
    assign rtc_set_hour = rtc_set_req_cfg ? rtc_set_hour_cfg :
                          (uart_set_gated  ? rtc_set_hour_uart : rtc_set_hour_vio);
    assign rtc_set_min  = rtc_set_req_cfg ? rtc_set_min_cfg :
                          (uart_set_gated  ? rtc_set_min_uart : rtc_set_min_vio);
    assign rtc_set_sec  = rtc_set_req_cfg ? rtc_set_sec_cfg :
                          (uart_set_gated  ? rtc_set_sec_uart : rtc_set_sec_vio);

    // ------------------------------------------------------------
    // I2C 总线：请求保持 + 仲裁 + 两台开漏主机
    // ------------------------------------------------------------
    wire i2c_e_grant;
    wire i2c_r_grant;
    wire i2c_e_done;
    wire i2c_r_done;

    reg e_req_hold;
    reg r_req_hold;
    reg e_block;
    reg r_block;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            e_req_hold <= 1'b0;
            r_req_hold <= 1'b0;
            e_block    <= 1'b0;
            r_block    <= 1'b0;
        end else begin
            e_block <= i2c_e_done;
            r_block <= i2c_r_done;

            if (e_i2c_req) begin
                e_req_hold <= 1'b1;
            end else if (i2c_e_done) begin
                e_req_hold <= 1'b0;
            end

            if (r_i2c_req) begin
                r_req_hold <= 1'b1;
            end else if (i2c_r_done) begin
                r_req_hold <= 1'b0;
            end
        end
    end

    bus_arbiter #(
        .GAP_CYCLES (32)
    ) u_i2c_arb (
        .clk     (clk),
        .rst_n   (rst_n),
        .req_a   (e_req_hold),
        .done_a  (i2c_e_done),
        .req_b   (r_req_hold),
        .done_b  (i2c_r_done),
        .grant_a (i2c_e_grant),
        .grant_b (i2c_r_grant)
    );

    wire e_m_req = e_req_hold && i2c_e_grant && !e_block && !i2c_e_done;
    wire r_m_req = r_req_hold && i2c_r_grant && !r_block && !i2c_r_done;

    i2c_master #(
        .CLK_HZ (CLK_HZ),
        .SCL_HZ (I2C_SCL_HZ)
    ) u_i2c_e (
        .clk          (clk),
        .rst_n        (rst_n),
        .req          (e_m_req),
        .dev_addr     (e_i2c_dev),
        .rd           (e_i2c_rd),
        .word_addr    (e_i2c_addr),
        .addr_bytes   (e_i2c_addr_bytes),
        .len          (e_i2c_len),
        .wr_en        (e_i2c_wr_en),
        .wr_addr      (e_i2c_wr_addr),
        .wr_data      (e_i2c_wr_data),
        .rd_addr      (e_i2c_rd_addr),
        .rd_data      (e_i2c_rd_data),
        .busy         (),
        .done         (i2c_e_done),
        .ack_error    (e_i2c_ack_error),
        .scl          (iic_scl),
        .sda          (iic_sda)
    );

    i2c_master #(
        .CLK_HZ (CLK_HZ),
        .SCL_HZ (I2C_SCL_HZ)
    ) u_i2c_r (
        .clk          (clk),
        .rst_n        (rst_n),
        .req          (r_m_req),
        .dev_addr     (r_i2c_dev),
        .rd           (r_i2c_rd),
        .word_addr    (r_i2c_addr),
        .addr_bytes   (r_i2c_addr_bytes),
        .len          (r_i2c_len),
        .wr_en        (r_i2c_wr_en),
        .wr_addr      (r_i2c_wr_addr),
        .wr_data      (r_i2c_wr_data),
        .rd_addr      (r_i2c_rd_addr),
        .rd_data      (r_i2c_rd_data),
        .busy         (),
        .done         (i2c_r_done),
        .ack_error    (r_i2c_ack_error),
        .scl          (iic_scl),
        .sda          (iic_sda)
    );

    assign e_i2c_done = i2c_e_done;
    assign r_i2c_done = i2c_r_done;

    // ------------------------------------------------------------
    // 上电恢复 / 场景后台保存 / 错误提示
    // ------------------------------------------------------------
    reg load_done_d;
    reg load_err_d;
    reg save_err_d;
    reg rtc_err_d;
    wire load_done_rise = e_load_done && !load_done_d;
    wire load_err_rise  = e_load_error && !load_err_d;
    wire save_err_rise  = e_save_error && !save_err_d;
    wire rtc_err_rise   = rtc_read_error && !rtc_err_d;

    // 语音初始化等待 EEPROM 装载完成：扩展板先上电时 ESP 会先发 READY，
    // 若 FPGA 立即回 SET_CONFIG 会把默认降噪模式下发给实际应为灵敏的配置
    assign voice_init_hold = !e_load_done;


    reg [8:0]  save_delay_ms;
    reg        save_wait;
    reg        save_req_r;
    reg [1:0]  last_saved_scene;
    reg        last_saved_mute;
    reg        last_saved_wake;
    reg        last_saved_voice_mode;

    assign e_save_req      = save_req_r | rtc_cfg_save_issue;
    assign e_save_scene    = current_scene;
    // 记录中的 mute 始终写场景默认值：场景 0 可鸣，场景 1/2 静音
    assign e_save_mute     = (current_scene == 2'd0) ? 1'b0 : 1'b1;
    // 唤醒模式属于全局设置，单独落盘并随上电恢复
    assign e_save_wake     = wake_mode;
    // 语音模态（降噪/灵敏）属于全局设置，单独落盘并随上电恢复
    assign e_save_voice_mode = voice_mode;
    assign e_save_s0_light = 2'd1;
    assign e_save_s0_fan   = 2'd1;
    assign e_save_s1_light = 2'd0;
    assign e_save_s1_fan   = 2'd1;
    assign e_save_s2_light = 2'd0;
    assign e_save_s2_fan   = 2'd0;

    // 与上次落盘值比较：场景号、唤醒模式或语音模态变化才保存。
    // 手动静音/灯光/风扇等设备状态不落盘，上电按场景默认参数恢复。
    wire params_dirty = (current_scene != last_saved_scene) ||
                        (wake_mode != last_saved_wake) ||
                        (voice_mode != last_saved_voice_mode);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            load_done_d      <= 1'b0;
            load_err_d       <= 1'b0;
            save_err_d       <= 1'b0;
            rtc_err_d        <= 1'b0;
            inj_valid        <= 1'b0;
            inj_msg          <= 4'd0;
            preset_valid_r   <= 1'b0;
            preset_scene_r   <= 2'd0;
            preset_light_r   <= 2'd0;
            preset_fan_r     <= 2'd0;
            preset_socket_r  <= 1'b0;
            preset_mute_r    <= 1'b0;
            preset_wake_r    <= 1'b0;
            preset_voice_mode_r <= 1'b1;
            save_delay_ms    <= 9'd0;
            save_wait        <= 1'b0;
            save_req_r       <= 1'b0;
            last_saved_scene <= 2'd0;
            last_saved_mute  <= 1'b0;
            last_saved_wake  <= 1'b0;
            last_saved_voice_mode <= 1'b1;
        end else begin
            load_done_d <= e_load_done;
            load_err_d  <= e_load_error;
            save_err_d  <= e_save_error;
            // RTC 上电首次读可能与 EEPROM 装载并行；装载完成前不记录错误边沿，
            // 若装载后仍持续读错，则在此时给出一次 RTC 外设超时提示
            if (!e_load_done) rtc_err_d <= 1'b0;
            else              rtc_err_d <= rtc_read_error;

            preset_valid_r <= 1'b0;
            save_req_r     <= 1'b0;
            inj_valid      <= 1'b0;

            // 配置保存发出时，当前场景/唤醒/语音模态也随记录写入，更新已落盘基准
            if (rtc_cfg_save_issue) begin
                last_saved_scene <= current_scene;
                last_saved_mute  <= (current_scene == 2'd0) ? 1'b0 : 1'b1;
                last_saved_wake  <= wake_mode;
                last_saved_voice_mode <= voice_mode;
            end

            // 上电恢复：锁存场景参数，下一拍送入仲裁器
            if (load_done_rise) begin
                preset_valid_r  <= 1'b1;
                preset_scene_r  <= e_current_scene;
                preset_socket_r <= 1'b0;
                preset_mute_r   <= (e_current_scene == 2'd0) ? 1'b0 : 1'b1;
                preset_wake_r   <= e_wake;
                preset_voice_mode_r <= e_voice_mode;
                last_saved_scene<= e_current_scene;
                last_saved_mute <= (e_current_scene == 2'd0) ? 1'b0 : 1'b1;
                last_saved_wake <= e_wake;
                last_saved_voice_mode <= e_voice_mode;
                case (e_current_scene)
                    2'd0: begin
                        preset_light_r <= e_s0_light;
                        preset_fan_r   <= e_s0_fan;
                    end
                    2'd1: begin
                        preset_light_r <= e_s1_light;
                        preset_fan_r   <= e_s1_fan;
                    end
                    default: begin
                        preset_light_r <= e_s2_light;
                        preset_fan_r   <= e_s2_fan;
                    end
                endcase
            end

            // 参数变更后台保存：场景完成后 200ms；仅场景/唤醒模式/语音模态变更触发保存。
            // 手动灯/风扇/插座/静音不落盘，上电按场景默认参数恢复。
            // 场景执行期间不保存，等场景完成后统一写最终状态。
            if (scene_done) begin
                save_wait     <= 1'b1;
                save_delay_ms <= 9'd200;
            end else if (save_wait && tick_1ms) begin
                if (save_delay_ms > 9'd1) begin
                    save_delay_ms <= save_delay_ms - 9'd1;
                end else if (!e_save_busy && !scene_busy) begin
                    save_wait <= 1'b0;
                    if (params_dirty && !rtc_cfg_save_pending) begin
                        save_req_r       <= 1'b1;
                        last_saved_scene <= current_scene;
                        last_saved_mute  <= (current_scene == 2'd0) ? 1'b0 : 1'b1;
                        last_saved_wake  <= wake_mode;
                        last_saved_voice_mode <= voice_mode;
                    end
                end
            end else if (!save_wait && !scene_busy && params_dirty &&
                         !rtc_cfg_save_pending) begin
                save_wait     <= 1'b1;
                save_delay_ms <= 9'd200;
            end

            // 错误提示：存储异常 / RTC 外设超时（各一次上升沿）
            if (load_err_rise || save_err_rise) begin
                inj_valid <= 1'b1;
                inj_msg   <= 4'd8;   // STORAGE
            end else if (rtc_err_rise && e_load_done) begin
                // 上电首次 RTC 读与 EEPROM 装载并行时可能失败；1s 轮询会恢复，
                // 装载完成前的 RTC 错误不提示 UI，避免误报
                inj_valid <= 1'b1;
                inj_msg   <= 4'd11;  // RTC_ERR
            end
        end
    end

    // ------------------------------------------------------------
    // 调试输出
    // ------------------------------------------------------------
    assign dbg_light_level  = light_set;
    assign dbg_fan_level    = fan_set;
    assign dbg_socket       = socket_set;
    assign dbg_mute         = mute_set;
    assign dbg_scene        = current_scene;
    assign dbg_screen       = screen_id;
    assign dbg_lock_status  = lock_status;
    assign dbg_silent       = silent_active;
    assign dbg_confirm      = confirm_pending;
    assign dbg_unrecog_count= unrecog_count;
    assign dbg_voice_state  = voice_state;
    assign dbg_voice_cmd    = voice_cmd_id;
    assign dbg_voice_event  = voice_event;
    assign dbg_key_event    = key_valid;
    assign dbg_key_id       = key_id;
    assign dbg_key_valid    = key_valid;
    assign dbg_scene_busy   = scene_busy;
    assign dbg_eeprom_loaded= e_load_done;
    assign dbg_eeprom_error = e_load_error | e_save_error;
    assign dbg_rtc_valid    = rtc_valid;
    assign dbg_rtc_error    = rtc_read_error;
    assign dbg_frame_busy   = frame_busy;
    assign dbg_engine_busy  = render_busy;
    assign dbg_render_req   = render_req;
    assign dbg_render_done  = render_done;
    assign dbg_oled_init    = oled_init_done;

endmodule
