`timescale 1ns / 1ps
// 命令仲裁器：语音/键盘统一映射、手动锁 10s、静默 5s、歧义确认 10s、场景调度、蜂鸣与 UI 事件
// 依据：command_dictionary.md §2~§6；interface.md §5/§6；m5_plan.md §3
// 说明：
//   1. 键盘（手动）> 语音直接命令 > 语音场景命令；键盘场景命令为手动优先，忽略既有锁并刷新四锁
//   2. 语音直接命令只受同对象手动锁影响；场景忙时直接命令抢占并取消剩余步骤
//   3. 静音命令/静音场景先鸣叫，100ms 后再置 mute=1（Q07/A19）
//   4. 歧义确认：#/0x12 确认、*/0x13 取消、1~4 选择、10s 超时取消；r17.13 确认期支持语音数字 0x31~0x34
//   5. 设备状态唯一由本模块持有，场景时序只提供步骤请求
module cmd_arbiter #(
    parameter integer LOCK_MS        = 10000,
    parameter integer SILENT_MS      = 5000,
    parameter integer CONFIRM_MS     = 10000,
    parameter integer MUTE_DELAY_MS  = 100,
    parameter integer VOICE_HOLD_MS  = 1200    // D 关唤醒双短鸣后的语音屏蔽窗口
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        tick_1ms,

    // 语音（M4）
    input  wire        voice_event,
    input  wire [7:0]  voice_cmd_id,
    input  wire        voice_unrecog_event,
    input  wire        voice_abnormal,

    // 键盘（M3）
    input  wire        key_event,
    input  wire [3:0]  key_id,

    // 场景序列
    input  wire        scene_busy,
    input  wire        scene_done,
    input  wire        scene_step_valid,
    input  wire [1:0]  scene_step_obj,
    input  wire [1:0]  scene_step_val,
    output reg         scene_req,
    output reg  [1:0]  scene_id,
    output reg         scene_force_all,
    output reg         scene_preempt,

    // RTC 定时场景（M9-RTC）
    input  wire        rtc_scene_req,   // 保持电平，直到 rtc_scene_accept
    input  wire [1:0]  rtc_scene_id,
    input  wire        rtc_prewarn,     // 预告单周期：退出旧确认态
    output reg         rtc_scene_accept,// 真正启动 RTC 场景时单周期

    // EEPROM 上电恢复
    input  wire        preset_valid,
    input  wire [1:0]  preset_scene,
    input  wire [1:0]  preset_light,
    input  wire [1:0]  preset_fan,
    input  wire        preset_socket,
    input  wire        preset_mute,
    input  wire        preset_wake,      // 唤醒增强模式（全局设置，掉电恢复）
    input  wire        preset_voice_mode,// 语音模态（全局设置，掉电恢复）

    // 设备设定值
    output reg  [1:0]  light_set,
    output reg  [1:0]  fan_set,
    output reg         socket_set,
    output reg         mute_set,
    output reg  [1:0]  current_scene,

    // 蜂鸣
    output reg         beep_valid,
    output reg  [1:0]  beep_mode,

    // UI
    output reg  [3:0]  ui_msg,
    output reg         ui_msg_valid,
    output reg         ui_activity,
    output reg  [7:0]  last_voice_cmd,
    output reg  [1:0]  manual_kind,    // 手动页设备：0=灯 1=风扇 2=继电器 3=铃声

    // 状态/错误
    output wire [3:0]  lock_status,
    output wire        wake_mode,      // 1=唤醒词增强模式，0=直接指令模式
    output wire        window_open,    // 10s 唤醒窗口当前是否打开
    output reg  [7:0]  window_gen,     // 窗口代次（仅 关闭→OPEN 时递增）
    output reg         window_renew,   // 窗口内消费有效命令的单周期脉冲
    output reg         voice_mode,     // 1=降噪模态（默认），0=灵敏模态
    output reg         voice_mode_toggle, // 键盘 8 切换的单周期脉冲（仅按键触发）
    output reg         wake_mode_toggle,  // 键盘 9 切换的单周期脉冲（仅按键触发）
    output reg         voice_off,         // 1=语音通道总开关关闭（全部语音输入失效）
    output reg         silent_active,
    output reg  [3:0]  silent_sec,
    output reg  [2:0]  unrecog_count,
    output reg         confirm_pending,
    output reg  [2:0]  confirm_sel,
    output reg         confirm_kind,     // 0=关闭候选 / 1=打开候选
    output reg  [3:0]  reject_reason,
    output reg         reject_valid
);

    // UI 消息编码（与 ui_ctrl 一致）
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
    localparam [3:0] MSG_MANUAL_LOCK = 4'd12;   // 手动锁拒绝页（锁图标＋手动模式）
    localparam [3:0] MSG_SNAP       = 4'd13;    // r17.17 0 键保存提示页（1.5s 临时消息）

    // 错误码（interface.md §6）
    localparam [3:0] ERR_OK         = 4'h0;
    localparam [3:0] ERR_UNRECOG    = 4'h3;
    localparam [3:0] ERR_SILENT     = 4'h4;
    localparam [3:0] ERR_MANUAL     = 4'h6;
    localparam [3:0] ERR_SCENE_BUSY = 4'h7;
    localparam [3:0] ERR_PARAM      = 4'h8;

    localparam [3:0] SILENT_SEC_INIT = (SILENT_MS + 999) / 1000;
    /* 无法识别事件级节流：任意两次完整提示（弹窗/双鸣/计数）间隔 >=2s。
     * 窗口内的多余噪声只丢弃，不弹窗、不双鸣、不累计第 3 次。 */
    localparam [13:0] UNREC_GAP_MS = 14'd2000;

    // 唤醒增强模式（键盘 9 切换）：默认关闭 = 演示模式，12 条指令可直呼
    localparam [13:0] WAKE_MS = 14'd10000;   // 唤醒后 10s 窗口
    localparam [7:0]  CMD_WAKE = 8'h14;      // 唤醒词「晓歌你好」
    reg        wake_en;
    reg [13:0] wake_ms;

    reg [13:0] lock_light_ms;
    reg [13:0] lock_fan_ms;
    reg [13:0] lock_socket_ms;
    reg [13:0] lock_mute_ms;

    reg [13:0] silent_ms;
    reg [9:0]  silent_frac;
    reg [13:0] unrec_gap_ms;
    reg [13:0] confirm_ms;
    reg [7:0]  mute_dly_ms;
    reg        mute_pending;

    // 蜂鸣后语音屏蔽：9 键关闭唤醒时是两短鸣（300ms），会越过 VAD 起始门限，
    // 蜂鸣结束后约 600ms 才出 ASR 结果；窗口内丢弃语音事件并停止 A19 计数
    reg [10:0] voice_hold_ms;

    // I2 第3轮：两段式复合命令（前缀 0x15/0x16 -> 5s 内数字 0x21/0x22）
    // 前缀只进入等待，不改变设备；数字到达才执行并退出等待
    localparam [13:0] COMPOSITE_MS = 14'd5000;
    reg        composite_pending;
    reg [7:0]  composite_prefix;
    reg [13:0] composite_ms;

    // r17.13：确认页语音数字词（0x31~0x34），只允许在 confirm_pending 打开期间生效；
    // 其余任何状态在语音入口最前端静默丢弃，不产生动作/蜂鸣/提示/无法识别计数。
    localparam [7:0] CMD_NUM_1 = 8'h31;
    localparam [7:0] CMD_NUM_2 = 8'h32;
    localparam [7:0] CMD_NUM_3 = 8'h33;
    localparam [7:0] CMD_NUM_4 = 8'h34;
    wire voice_num_cmd = (voice_cmd_id >= CMD_NUM_1) && (voice_cmd_id <= CMD_NUM_4);

    reg        scene_mute_allowed;
    reg        rtc_req_seen;       // 已接收当前保持型 RTC 请求，防止同一次请求重复启动
    reg        rtc_scene_active;   // RTC 场景启动至完成，屏蔽残留语音覆盖

    // system_core 尚未接入 RTC 时输入为 Z；按 0 处理，保持旧行为不回归
    wire rtc_scene_req_s = (rtc_scene_req === 1'b1);
    wire rtc_prewarn_s   = (rtc_prewarn   === 1'b1);

    reg        beep_req;
    reg [1:0]  beep_req_mode;

    reg        voice_lock_hit;

    assign lock_status[0] = (lock_light_ms  != 14'd0);
    assign lock_status[1] = (lock_fan_ms    != 14'd0);
    assign lock_status[2] = (lock_socket_ms != 14'd0);
    assign lock_status[3] = (lock_mute_ms   != 14'd0);
    assign wake_mode = wake_en;
    assign window_open = wake_en && (wake_ms != 14'd0);

    wire all_dev_locked = lock_status[2:0] == 3'b111;

    // 降噪模式静默门控：指令模式全程生效；唤醒模式仅在唤醒窗口内生效。
    // 灵敏模式及唤醒模式窗口外保持原行为。
    wire quiet_mode_active = voice_mode && (!wake_en || (wake_ms != 14'd0));

    // 歧义候选目标（1 灯 / 2 风扇 / 3 插座 / 4 全部；静音不变）
    wire [3:0] cand_mask  = (confirm_sel == 3'd1) ? 4'b0001 :
                            (confirm_sel == 3'd2) ? 4'b0010 :
                            (confirm_sel == 3'd3) ? 4'b0100 :
                            (confirm_sel == 3'd4) ? 4'b0111 : 4'b0000;
    wire [3:0] cand_apply = cand_mask & ~lock_status;
    wire       cand_any   = |cand_apply;

    // 语音直接命令的目标锁判定
    always @(*) begin
        case (voice_cmd_id)
            8'h01, 8'h02, 8'h03, 8'h04, 8'h16: voice_lock_hit = lock_status[0];
            8'h05, 8'h06, 8'h07, 8'h08, 8'h15: voice_lock_hit = lock_status[1];
            8'h09, 8'h0A:               voice_lock_hit = lock_status[2];
            8'h0E, 8'h0F:               voice_lock_hit = lock_status[3];
            default:                    voice_lock_hit = 1'b0;
        endcase
    end

    // 外设类直接语音命令（灯/风扇/插座/静音）：成功执行后走设备大图标页
    wire voice_dev_cmd = ((voice_cmd_id >= 8'h01) && (voice_cmd_id <= 8'h0A)) ||
                         (voice_cmd_id == 8'h0E) || (voice_cmd_id == 8'h0F);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lock_light_ms      <= 14'd0;
            lock_fan_ms        <= 14'd0;
            lock_socket_ms     <= 14'd0;
            lock_mute_ms       <= 14'd0;
            silent_ms          <= 13'd0;
            silent_frac        <= 10'd0;
            silent_active      <= 1'b0;
            silent_sec         <= 3'd0;
            unrec_gap_ms       <= 14'd0;
            unrecog_count      <= 3'd0;
            confirm_ms         <= 14'd0;
            confirm_pending    <= 1'b0;
            confirm_sel        <= 3'd0;
            confirm_kind       <= 1'b0;
            mute_dly_ms        <= 8'd0;
            mute_pending       <= 1'b0;
            voice_hold_ms      <= 11'd0;
            composite_pending  <= 1'b0;
            composite_prefix   <= 8'd0;
            composite_ms       <= 14'd0;
            wake_en            <= 1'b0;
            wake_ms            <= 14'd0;
            window_gen         <= 8'd0;
            window_renew       <= 1'b0;
            voice_mode         <= 1'b1;   // 上电默认降噪模态
            voice_off          <= 1'b0;   // 上电默认语音通道开启
            scene_req          <= 1'b0;
            scene_id           <= 2'd0;
            scene_force_all    <= 1'b0;
            scene_preempt      <= 1'b0;
            scene_mute_allowed <= 1'b0;
            rtc_scene_accept   <= 1'b0;
            rtc_req_seen       <= 1'b0;
            rtc_scene_active   <= 1'b0;
            light_set          <= 2'd0;
            fan_set            <= 2'd0;
            socket_set         <= 1'b0;
            mute_set           <= 1'b0;
            current_scene      <= 2'd0;
            beep_valid         <= 1'b0;
            beep_mode          <= 2'd0;
            beep_req           <= 1'b0;
            beep_req_mode      <= 2'd0;
            ui_msg             <= MSG_NONE;
            ui_msg_valid       <= 1'b0;
            ui_activity        <= 1'b0;
            last_voice_cmd     <= 8'd0;
            manual_kind        <= 2'd0;
            reject_reason      <= ERR_OK;
            reject_valid       <= 1'b0;
        end else begin
            // 单周期默认
            scene_req       <= 1'b0;
            scene_force_all <= 1'b0;
            scene_preempt   <= 1'b0;
            rtc_scene_accept<= 1'b0;
            if (!rtc_scene_req_s)
                rtc_req_seen <= 1'b0;
            ui_msg_valid    <= 1'b0;
            ui_msg          <= MSG_NONE;
            ui_activity     <= 1'b0;
            reject_valid    <= 1'b0;
            reject_reason   <= ERR_OK;
            window_renew    <= 1'b0;
            voice_mode_toggle <= 1'b0;
            wake_mode_toggle  <= 1'b0;

            // 蜂鸣请求统一延迟一拍发出，保证“取消静音”时 mute 已先归零
            beep_valid <= beep_req;
            beep_mode  <= beep_req_mode;
            beep_req   <= 1'b0;

            // 手动锁计时
            if (tick_1ms) begin
                if (lock_light_ms  != 14'd0) lock_light_ms  <= lock_light_ms  - 14'd1;
                if (lock_fan_ms    != 14'd0) lock_fan_ms    <= lock_fan_ms    - 14'd1;
                if (lock_socket_ms != 14'd0) lock_socket_ms <= lock_socket_ms - 14'd1;
                if (lock_mute_ms   != 14'd0) lock_mute_ms   <= lock_mute_ms   - 14'd1;
                if (wake_ms        != 14'd0) wake_ms        <= wake_ms        - 14'd1;
                if (voice_hold_ms  != 11'd0) voice_hold_ms  <= voice_hold_ms  - 11'd1;
                if (unrec_gap_ms   != 14'd0) unrec_gap_ms   <= unrec_gap_ms   - 14'd1;
            end

            // 静默 5s 倒计时
            if (silent_active && tick_1ms) begin
                if (silent_ms != 14'd0) silent_ms <= silent_ms - 14'd1;
                if (silent_frac >= 10'd999) begin
                    silent_frac <= 10'd0;
                    if (silent_sec > 4'd1) silent_sec <= silent_sec - 4'd1;
                end else begin
                    silent_frac <= silent_frac + 10'd1;
                end
                if (silent_ms <= 14'd1) begin
                    silent_active <= 1'b0;
                    silent_ms     <= 14'd0;
                    silent_frac   <= 10'd0;
                    silent_sec    <= 4'd0;
                end
            end

            // 歧义确认 10s 超时
            if (confirm_pending && tick_1ms) begin
                if (confirm_ms <= 14'd1) begin
                    confirm_pending <= 1'b0;
                    beep_req        <= 1'b1;
                    beep_req_mode   <= 2'd1;
                    ui_msg          <= MSG_CANCEL;
                    ui_msg_valid    <= 1'b1;
                end else begin
                    confirm_ms <= confirm_ms - 14'd1;
                end
            end

            // 两段式复合命令 5s 等待超时：退出等待，不动作，单鸣 + MSG_CANCEL
            if (composite_pending && tick_1ms) begin
                if (composite_ms <= 14'd1) begin
                    composite_pending <= 1'b0;
                    composite_prefix  <= 8'd0;
                    composite_ms      <= 14'd0;
                    if (!quiet_mode_active) begin
                        beep_req          <= 1'b1;
                        beep_req_mode     <= 2'd1;
                        ui_msg            <= MSG_CANCEL;
                        ui_msg_valid      <= 1'b1;
                    end
                end else begin
                    composite_ms <= composite_ms - 14'd1;
                end
            end

            // 置静音延迟（提示音后生效）
            if (mute_pending && tick_1ms) begin
                if (mute_dly_ms <= 8'd1) begin
                    mute_pending <= 1'b0;
                    mute_set     <= 1'b1;
                end else begin
                    mute_dly_ms <= mute_dly_ms - 8'd1;
                end
            end

            // EEPROM 上电恢复
            if (preset_valid) begin
                light_set     <= preset_light;
                fan_set       <= preset_fan;
                socket_set    <= preset_socket;
                mute_set      <= preset_mute;
                current_scene <= preset_scene;
                wake_en       <= preset_wake;
                wake_ms       <= 14'd0;
                voice_mode    <= preset_voice_mode;
                mute_pending  <= 1'b0;
            end

            // 场景步骤应用
            if (scene_step_valid) begin
                case (scene_step_obj)
                    2'd0: light_set  <= scene_step_val;
                    2'd1: fan_set    <= scene_step_val;
                    2'd2: socket_set <= scene_step_val[0];
                    default: ;
                endcase
            end

            // 场景完成：提示音；静音目标在提示音后应用
            if (scene_done) begin
                rtc_scene_active <= 1'b0;
                if (scene_id != 2'd0) begin
                    if (scene_mute_allowed) begin
                        if (!mute_set) begin
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                        mute_pending <= 1'b1;
                        mute_dly_ms  <= MUTE_DELAY_MS[7:0];
                    end else if (!mute_set) begin
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd1;
                    end
                end else begin
                    mute_set     <= 1'b0;
                    mute_pending <= 1'b0;
                    beep_req      <= 1'b1;
                    beep_req_mode <= 2'd1;
                end
            end

            // ---------------- RTC 定时场景优先（M9-RTC） ----------------
            if (rtc_prewarn_s && (confirm_pending || composite_pending)) begin
                // 进入 RTC 倒计时：只退出旧确认态/两段式等待，不执行候选动作
                confirm_pending   <= 1'b0;
                confirm_sel       <= 3'd0;
                composite_pending <= 1'b0;
                composite_prefix  <= 8'd0;
                composite_ms      <= 14'd0;
            end else if (rtc_scene_req_s && !rtc_req_seen) begin
                // 到点强制场景：优先于旧场景/确认态/手动锁/残留语音
                rtc_req_seen     <= 1'b1;
                rtc_scene_accept <= 1'b1;
                rtc_scene_active <= 1'b1;
                if (scene_busy) scene_preempt <= 1'b1;
                scene_req          <= 1'b1;
                scene_force_all    <= 1'b1;
                scene_id           <= rtc_scene_id;
                current_scene      <= rtc_scene_id;
                scene_mute_allowed <= 1'b1;
                // 忽略并清除旧手动锁，完整执行目标场景
                lock_light_ms      <= 14'd0;
                lock_fan_ms        <= 14'd0;
                lock_socket_ms     <= 14'd0;
                lock_mute_ms       <= 14'd0;
                // 退出旧确认态，不执行候选动作
                confirm_pending    <= 1'b0;
                confirm_sel        <= 3'd0;
                // RTC 到点必须取消两段式等待
                composite_pending  <= 1'b0;
                composite_prefix   <= 8'd0;
                composite_ms       <= 14'd0;
            end else if (key_event) begin
                ui_activity <= 1'b1;

                // 两段式等待中的键盘：先取消等待；# 键仅取消等待（单鸣 + MSG_CANCEL），
                // 其他键取消等待后继续执行原键盘功能
                if (composite_pending) begin
                    composite_pending <= 1'b0;
                    composite_prefix  <= 8'd0;
                    composite_ms      <= 14'd0;
                end

                if (key_id == 4'd15) begin
                    // 键盘 15：语音通道总开关；无蜂鸣、无消息页
                    voice_off         <= ~voice_off;
                    confirm_pending   <= 1'b0;
                    confirm_sel       <= 3'd0;
                    composite_pending <= 1'b0;
                    composite_prefix  <= 8'd0;
                    composite_ms      <= 14'd0;
                    wake_ms           <= 14'd0;
                end else if (composite_pending && (key_id == 4'd14)) begin
                    // # 取消两段式等待：不动作，单鸣 + MSG_CANCEL
                    beep_req      <= 1'b1;
                    beep_req_mode <= 2'd1;
                    ui_msg        <= MSG_CANCEL;
                    ui_msg_valid  <= 1'b1;
                end else if (key_id == 4'd10) begin
                    // 9：唤醒增强模式开关（单短鸣反馈）
                    // 提示音可能被麦克风拾取并触发 ASR，开 1.2s 语音屏蔽窗口
                    if (wake_en) voice_hold_ms <= VOICE_HOLD_MS[10:0];
                    wake_en          <= ~wake_en;
                    wake_mode_toggle <= 1'b1;
                    wake_ms          <= 14'd0;
                    beep_req      <= 1'b1;
                    beep_req_mode <= 2'd1;
                end else if (confirm_pending &&
                             ((key_id == 4'd0) || (key_id == 4'd1) ||
                              (key_id == 4'd2) || (key_id == 4'd4))) begin
                    // 物理数字键 1/2/3/4：M7 键盘 1/2/3 在行0，4 在行1
                    case (key_id)
                        4'd0:    confirm_sel <= 3'd1;
                        4'd1:    confirm_sel <= 3'd2;
                        4'd2:    confirm_sel <= 3'd3;
                        default: confirm_sel <= 3'd4;   // key_id == 4
                    endcase
                    beep_req      <= 1'b1;
                    beep_req_mode <= 2'd1;
                end else if (confirm_pending && (key_id == 4'd12)) begin
                    // * 确认
                    if (confirm_sel == 3'd0) begin
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd1;
                    end else if (!cand_any) begin
                        confirm_pending <= 1'b0;
                        reject_valid    <= 1'b1;
                        reject_reason   <= ERR_MANUAL;
                        manual_kind     <= (confirm_sel == 3'd2) ? 2'd1 :
                                           (confirm_sel == 3'd3) ? 2'd2 : 2'd0;
                        ui_msg          <= MSG_MANUAL_LOCK;
                        ui_msg_valid    <= 1'b1;
                    end else begin
                        if (cand_apply[0]) light_set  <= confirm_kind ? 2'd1 : 2'd0;
                        if (cand_apply[1]) fan_set    <= confirm_kind ? 2'd1 : 2'd0;
                        if (cand_apply[2]) socket_set <= confirm_kind;
                        confirm_pending <= 1'b0;
                        beep_req        <= 1'b1;
                        beep_req_mode   <= 2'd1;
                        ui_msg          <= MSG_LAST_VOICE;
                        ui_msg_valid    <= 1'b1;
                    end
                end else if (confirm_pending && (key_id == 4'd14)) begin
                    // # 取消
                    confirm_pending <= 1'b0;
                    beep_req        <= 1'b1;
                    beep_req_mode   <= 2'd1;
                    ui_msg          <= MSG_CANCEL;
                    ui_msg_valid    <= 1'b1;
                end else if ((key_id == 4'd14) && wake_en && (wake_ms != 14'd0)) begin
                    // # 退出唤醒待命页：关闭 10s 唤醒窗口，单鸣 + 「已取消」页，1.5s 后回主界面
                    wake_ms       <= 14'd0;
                    beep_req      <= 1'b1;
                    beep_req_mode <= 2'd1;
                    ui_msg        <= MSG_CANCEL;
                    ui_msg_valid  <= 1'b1;
                end else begin
                    // 非候选键：先取消候选（A18），再执行本键
                    if (confirm_pending) confirm_pending <= 1'b0;

                    // 直接命令抢占场景（A6）；场景键在各自分支内处理
                    if ((key_id <= 4'd4) || (key_id == 4'd8)) begin
                        rtc_scene_active <= 1'b0;   // 键盘接管 RTC 场景
                        if (scene_busy) scene_preempt <= 1'b1;
                    end

                    case (key_id)
                        4'd0: begin
                            light_set     <= (light_set < 2'd2) ? (light_set + 2'd1) : light_set;
                            lock_light_ms <= LOCK_MS[13:0];
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                        4'd1: begin
                            light_set     <= (light_set > 2'd0) ? (light_set - 2'd1) : 2'd0;
                            lock_light_ms <= LOCK_MS[13:0];
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                        4'd2: begin
                            // 3：风扇加速（0→1→2），不是直接置最高档
                            fan_set      <= (fan_set < 2'd2) ? (fan_set + 2'd1) : fan_set;
                            lock_fan_ms  <= LOCK_MS[13:0];
                            beep_req     <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                        4'd3: begin
                            // A：风扇减速（高→低→关）
                            fan_set      <= (fan_set > 2'd0) ? (fan_set - 2'd1) : 2'd0;
                            lock_fan_ms  <= LOCK_MS[13:0];
                            beep_req     <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                        4'd4: begin
                            // 4：继电器吸合/断开
                            socket_set     <= ~socket_set;
                            lock_socket_ms <= LOCK_MS[13:0];
                            beep_req       <= 1'b1;
                            beep_req_mode  <= 2'd1;
                        end
                        4'd5, 4'd6, 4'd7: begin
                            // 键盘场景：手动优先，忽略既有锁并刷新四锁
                            if (scene_busy) scene_preempt <= 1'b1;
                            scene_req          <= 1'b1;
                            scene_force_all    <= 1'b1;
                            scene_id           <= key_id[1:0] - 2'd1;
                            current_scene      <= key_id[1:0] - 2'd1;
                            scene_mute_allowed <= 1'b1;
                            rtc_scene_active   <= 1'b0;   // 键盘场景接管
                            lock_light_ms      <= LOCK_MS[13:0];
                            lock_fan_ms        <= LOCK_MS[13:0];
                            lock_socket_ms     <= LOCK_MS[13:0];
                            lock_mute_ms       <= LOCK_MS[13:0];
                        end
                        4'd8: begin
                            // 静音切换
                            lock_mute_ms <= LOCK_MS[13:0];
                            if (mute_set) begin
                                mute_set     <= 1'b0;
                                mute_pending <= 1'b0;
                            end else begin
                                mute_pending <= 1'b1;
                                mute_dly_ms  <= MUTE_DELAY_MS[7:0];
                            end
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                        4'd9: begin
                            // 8：语音模态切换（降噪 ↔ 灵敏），主页面顶栏同步显示
                            voice_mode        <= ~voice_mode;
                            voice_mode_toggle <= 1'b1;
                            beep_req          <= 1'b1;
                            beep_req_mode     <= 2'd1;
                        end
                        4'd11: begin
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                            ui_msg        <= MSG_BACK_MAIN;
                            ui_msg_valid  <= 1'b1;
                        end
                        4'd13: begin
                            // 0：保存提示（r17.17；单鸣 + 1.5s「已存储/低置信度数据已保存」页，
                            //    RTC 设置页内 0 键仍由 rtc_config_ctrl 走定时/校时切换）
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                            ui_msg        <= MSG_SNAP;
                            ui_msg_valid  <= 1'b1;
                        end
                        default: begin
                            // 无候选时的 1~4 键：仅反馈
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end
                    endcase

                    // 直接设备命令后显示 2s 手动模式界面（M7 优化）
                    if ((key_id <= 4'd4) || (key_id == 4'd8)) begin
                        case (key_id)
                            4'd0, 4'd1: manual_kind <= 2'd0;   // 灯 +/-
                            4'd2, 4'd3: manual_kind <= 2'd1;   // 风扇 3/A
                            4'd4:       manual_kind <= 2'd2;   // 继电器 4
                            default:    manual_kind <= 2'd3;   // 铃声（静音切换）
                        endcase
                        ui_msg       <= MSG_MANUAL;
                        ui_msg_valid <= 1'b1;
                    end
                end
            end else if (voice_event && !voice_off && (voice_hold_ms == 11'd0) && !rtc_scene_active) begin
                // ---------------- 语音 ----------------
                if (((voice_cmd_id == 8'h12) || (voice_cmd_id == 8'h13)) && !confirm_pending) begin
                    // r17.16「确认执行 / 取消操作」页面隔离：仅在歧义确认页（0x10/0x11 二级菜单）内有效。
                    // 其余任何状态（指令模式、唤醒待命页、两段式等待、静默页、RTC 页）完全静默：
                    // 不动作、不鸣叫、不提示、不计无法识别、不续窗、不打断两段式等待。
                end else if (voice_num_cmd && !confirm_pending) begin
                    // r17.13 页面隔离：数字词仅在确认页打开期间有效。
                    // 其余任何状态（主界面/其他页面/两段式等待/静默/唤醒窗口外）完全静默：
                    // 不动作、不鸣叫、不提示、不计无法识别、不进静默、不打断复合等待。
                end else if (composite_pending) begin
                    // 两段式等待中的语音
                    if ((voice_cmd_id == 8'h21) || (voice_cmd_id == 8'h22)) begin
                        // 数字：按前缀对象设置档位，1/2 直接作为档位参数；场景忙时此时才抢占
                        composite_pending <= 1'b0;
                        composite_prefix  <= 8'd0;
                        composite_ms      <= 14'd0;
                        ui_activity       <= 1'b1;
                        unrecog_count     <= 3'd0;
                        last_voice_cmd    <= composite_prefix;
                        if (composite_prefix == 8'h15)
                            fan_set   <= (voice_cmd_id == 8'h21) ? 2'd1 : 2'd2;
                        else
                            light_set <= (voice_cmd_id == 8'h21) ? 2'd1 : 2'd2;
                        if (scene_busy) scene_preempt <= 1'b1;
                        manual_kind   <= (composite_prefix == 8'h15) ? 2'd1 : 2'd0;
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd1;
                        ui_msg        <= MSG_MANUAL;
                        ui_msg_valid  <= 1'b1;
                    end else begin
                        // 其他语音 / 重复前缀：取消本次复合命令，不执行该语音
                        composite_pending <= 1'b0;
                        composite_prefix  <= 8'd0;
                        composite_ms      <= 14'd0;
                        if (!quiet_mode_active && (unrec_gap_ms == 14'd0)) begin
                            // 灵敏/唤醒模式：一次完整提示事件；降噪指令模式静默丢弃
                            unrec_gap_ms      <= UNREC_GAP_MS;
                            beep_req          <= 1'b1;
                            beep_req_mode     <= 2'd2;
                            if (unrecog_count >= 3'd2) begin
                                unrecog_count <= 3'd0;
                                silent_active <= 1'b1;
                                silent_ms     <= SILENT_MS[13:0];
                                silent_frac   <= 10'd0;
                                silent_sec    <= SILENT_SEC_INIT[3:0];
                                reject_valid  <= 1'b1;
                                reject_reason <= ERR_UNRECOG;
                            end else begin
                                unrecog_count <= unrecog_count + 3'd1;
                                ui_msg        <= MSG_UNRECOG;
                                ui_msg_valid  <= 1'b1;
                            end
                        end
                    end
                end else if (voice_cmd_id == CMD_WAKE) begin
                    // 唤醒词：仅在增强模式下开窗，一短鸣确认
                    if (wake_en) begin
                        if (wake_ms == 14'd0) window_gen <= window_gen + 8'd1;
                        wake_ms       <= WAKE_MS;
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd1;
                        ui_activity   <= 1'b1;
                    end
                end else if (wake_en && (wake_ms == 14'd0)) begin
                    // 增强模式未唤醒：静默丢弃（不提示、不计数、不进静默）
                end else if (silent_active) begin
                    reject_valid  <= 1'b1;
                    reject_reason <= ERR_SILENT;
                end else if (confirm_pending) begin
                    // 确认期：语音数字 1~4 选择候选，确认/取消沿用原逻辑（A17）
                    if (voice_num_cmd) begin
                        case (voice_cmd_id)
                            CMD_NUM_1: confirm_sel <= 3'd1;
                            CMD_NUM_2: confirm_sel <= 3'd2;
                            CMD_NUM_3: confirm_sel <= 3'd3;
                            default:   confirm_sel <= 3'd4;   // CMD_NUM_4
                        endcase
                        ui_activity    <= 1'b1;
                        beep_req       <= 1'b1;
                        beep_req_mode  <= 2'd1;
                    end else if ((voice_cmd_id == 8'h12) || (voice_cmd_id == 8'h13)) begin
                        last_voice_cmd <= voice_cmd_id;
                        ui_activity    <= 1'b1;
                        if (voice_cmd_id == 8'h13) begin
                            confirm_pending <= 1'b0;
                            beep_req        <= 1'b1;
                            beep_req_mode   <= 2'd1;
                            ui_msg          <= MSG_CANCEL;
                            ui_msg_valid    <= 1'b1;
                        end else if (confirm_sel == 3'd0) begin
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd1;
                        end else if (!cand_any) begin
                            confirm_pending <= 1'b0;
                            reject_valid    <= 1'b1;
                            reject_reason   <= ERR_MANUAL;
                            manual_kind     <= (confirm_sel == 3'd2) ? 2'd1 :
                                               (confirm_sel == 3'd3) ? 2'd2 : 2'd0;
                            ui_msg          <= MSG_MANUAL_LOCK;
                            ui_msg_valid    <= 1'b1;
                        end else begin
                            if (cand_apply[0]) light_set  <= confirm_kind ? 2'd1 : 2'd0;
                            if (cand_apply[1]) fan_set    <= confirm_kind ? 2'd1 : 2'd0;
                            if (cand_apply[2]) socket_set <= confirm_kind;
                            confirm_pending <= 1'b0;
                            beep_req        <= 1'b1;
                            beep_req_mode   <= 2'd1;
                            ui_msg          <= MSG_LAST_VOICE;
                            ui_msg_valid    <= 1'b1;
                        end
                    end
                end else if ((voice_cmd_id == 8'h21) || (voice_cmd_id == 8'h22)) begin
                    // 单独数字（非等待状态）：不动作；仅非降噪指令模式提示并计数
                    if (!quiet_mode_active && (unrec_gap_ms == 14'd0)) begin
                        unrec_gap_ms  <= UNREC_GAP_MS;
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd2;
                        if (unrecog_count >= 3'd2) begin
                            unrecog_count <= 3'd0;
                            silent_active <= 1'b1;
                            silent_ms     <= SILENT_MS[13:0];
                            silent_frac   <= 10'd0;
                            silent_sec    <= SILENT_SEC_INIT[3:0];
                            reject_valid  <= 1'b1;
                            reject_reason <= ERR_UNRECOG;
                        end else begin
                            unrecog_count <= unrecog_count + 3'd1;
                            ui_msg        <= MSG_UNRECOG;
                            ui_msg_valid  <= 1'b1;
                        end
                    end
                end else begin
                    last_voice_cmd <= voice_cmd_id;
                    unrecog_count  <= 3'd0;
                    ui_activity    <= 1'b1;
                    wake_ms        <= WAKE_MS;   // 有效命令续窗
                    window_renew   <= 1'b1;

                    if ((voice_cmd_id == 8'h10) || (voice_cmd_id == 8'h11)) begin
                        // 歧义命令
                        if (scene_busy) begin
                            reject_valid  <= 1'b1;
                            reject_reason <= ERR_SCENE_BUSY;
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd2;
                            ui_msg        <= MSG_SCENE_BUSY;
                            ui_msg_valid  <= 1'b1;
                        end else begin
                            confirm_pending <= 1'b1;
                            confirm_kind    <= (voice_cmd_id == 8'h11);
                            confirm_sel     <= 3'd0;
                            confirm_ms      <= CONFIRM_MS[13:0];
                            beep_req        <= 1'b1;
                            beep_req_mode   <= 2'd1;
                            ui_msg          <= MSG_CONFIRM;
                            ui_msg_valid    <= 1'b1;
                        end
                    end else if ((voice_cmd_id >= 8'h0B) && (voice_cmd_id <= 8'h0D)) begin
                        // 场景命令
                        if (scene_busy) begin
                            reject_valid  <= 1'b1;
                            reject_reason <= ERR_SCENE_BUSY;
                            beep_req      <= 1'b1;
                            beep_req_mode <= 2'd2;
                            ui_msg        <= MSG_SCENE_BUSY;
                            ui_msg_valid  <= 1'b1;
                        end else if (all_dev_locked) begin
                            reject_valid  <= 1'b1;
                            reject_reason <= ERR_MANUAL;
                            manual_kind   <= 2'd0;
                            ui_msg        <= MSG_MANUAL_LOCK;
                            ui_msg_valid  <= 1'b1;
                        end else begin
                            scene_req          <= 1'b1;
                            scene_force_all    <= 1'b0;
                            scene_mute_allowed <= ~lock_status[3];
                            if (voice_cmd_id == 8'h0B) begin
                                scene_id      <= 2'd0;
                                current_scene <= 2'd0;
                            end else if (voice_cmd_id == 8'h0C) begin
                                scene_id      <= 2'd1;
                                current_scene <= 2'd1;
                            end else begin
                                scene_id      <= 2'd2;
                                current_scene <= 2'd2;
                            end
                            ui_msg       <= MSG_LAST_VOICE;
                            ui_msg_valid <= 1'b1;
                        end
                    end else if (voice_lock_hit) begin
                        // 同对象手动锁拒绝（A3）：设备保持、不蜂鸣、走独立锁提示页
                        reject_valid  <= 1'b1;
                        reject_reason <= ERR_MANUAL;
                        case (voice_cmd_id)
                            8'h01, 8'h02, 8'h03, 8'h04, 8'h16: manual_kind <= 2'd0;
                            8'h05, 8'h06, 8'h07, 8'h08, 8'h15: manual_kind <= 2'd1;
                            8'h09, 8'h0A:                         manual_kind <= 2'd2;
                            default:                              manual_kind <= 2'd3;
                        endcase
                        ui_msg        <= MSG_MANUAL_LOCK;
                        ui_msg_valid  <= 1'b1;
                    end else if ((voice_cmd_id == 8'h15) || (voice_cmd_id == 8'h16)) begin
                        // 两段式前缀（无手动锁）：进入等待，记录对象，单鸣；
                        // 不改变设备、不抢占场景
                        composite_pending <= 1'b1;
                        composite_prefix  <= voice_cmd_id;
                        composite_ms      <= COMPOSITE_MS;
                        beep_req          <= 1'b1;
                        beep_req_mode     <= 2'd1;
                    end else begin
                        // 直接命令
                        if (scene_busy) scene_preempt <= 1'b1;
                        case (voice_cmd_id)
                            8'h01: light_set <= 2'd1;
                            8'h02: light_set <= 2'd0;
                            8'h03: light_set <= (light_set < 2'd2) ? (light_set + 2'd1) : light_set;
                            8'h04: light_set <= (light_set > 2'd0) ? (light_set - 2'd1) : 2'd0;
                            8'h05: fan_set   <= 2'd1;
                            8'h06: fan_set   <= 2'd0;
                            8'h07: fan_set   <= (fan_set < 2'd2) ? (fan_set + 2'd1) : fan_set;
                            8'h08: fan_set   <= (fan_set > 2'd0) ? (fan_set - 2'd1) : 2'd0;
                            8'h09: socket_set <= 1'b1;
                            8'h0A: socket_set <= 1'b0;
                            8'h0E: begin
                                if (!mute_set) begin
                                    mute_pending <= 1'b1;
                                    mute_dly_ms  <= MUTE_DELAY_MS[7:0];
                                end
                            end
                            8'h0F: begin
                                // 响铃：取消静音并给一声短鸣反馈
                                mute_set     <= 1'b0;
                                mute_pending <= 1'b0;
                                beep_req      <= 1'b1;
                                beep_req_mode <= 2'd1;
                            end
                            default: ;
                        endcase
                        // 正常外设语音成功：走设备大图标页（按对象设置 manual_kind）
                        if (voice_dev_cmd) begin
                            case (voice_cmd_id)
                                8'h01, 8'h02, 8'h03, 8'h04: manual_kind <= 2'd0;   // 灯
                                8'h05, 8'h06, 8'h07, 8'h08: manual_kind <= 2'd1;   // 风扇
                                8'h09, 8'h0A:               manual_kind <= 2'd2;   // 插座
                                default:                    manual_kind <= 2'd3;   // 铃声
                            endcase
                            ui_msg <= MSG_MANUAL;
                        end else begin
                            ui_msg <= MSG_LAST_VOICE;
                        end
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd1;
                        ui_msg_valid  <= 1'b1;
                    end
                end
            end else begin
                // ---------------- 无法识别 / 识别异常 ----------------
                if (voice_unrecog_event && !voice_off && !silent_active && !confirm_pending &&
                    !(wake_en && (wake_ms == 14'd0)) &&
                    (voice_hold_ms == 11'd0) && !rtc_scene_active &&
                    (unrec_gap_ms == 14'd0)) begin
                    // 两段式等待中收到无法识别：取消本次复合命令
                    if (composite_pending) begin
                        composite_pending <= 1'b0;
                        composite_prefix  <= 8'd0;
                        composite_ms      <= 14'd0;
                    end
                    if (!quiet_mode_active) begin
                        // 降噪指令模式的噪声无法识别不弹窗、不鸣叫、不累计静默
                        unrec_gap_ms <= UNREC_GAP_MS;
                        beep_req      <= 1'b1;
                        beep_req_mode <= 2'd2;
                        if (unrecog_count >= 3'd2) begin
                            unrecog_count <= 3'd0;
                            silent_active <= 1'b1;
                            silent_ms     <= SILENT_MS[13:0];
                            silent_frac   <= 10'd0;
                            silent_sec    <= SILENT_SEC_INIT[3:0];
                            reject_valid  <= 1'b1;
                            reject_reason <= ERR_UNRECOG;
                        end else begin
                            unrecog_count <= unrecog_count + 3'd1;
                            ui_msg        <= MSG_UNRECOG;
                            ui_msg_valid  <= 1'b1;
                        end
                    end
                end

                if (voice_abnormal && !voice_off && !rtc_scene_active) begin
                    beep_req      <= 1'b1;
                    beep_req_mode <= 2'd2;
                    ui_msg        <= MSG_ABNORMAL;
                    ui_msg_valid  <= 1'b1;
                end
            end
        end
    end

endmodule
