// ============================================================================
// 答辩导读：系统逻辑调度层，负责毫秒使能、输入隔离、命令仲裁和执行器连接。
// 数据通路：键盘与 voice_guard 的可靠识别事件进入 panel_core，核心状态再驱动 panel_outputs。
// 时间基准：CLK_HZ 分频得到单周期 tick_ms；tick_ms 只是时钟使能，所有 always_ff 仍统一使用 clk。
// 命令门控：存储未就绪、设置页打开或自测页占用输入时，普通设备命令被隔离，防止误动作和数据覆盖。
// 优先级：执行器故障提示优先于普通提示音；键盘与语音的仲裁细节在 panel_core 内完成。
// 答辩重点：用本层说明“分层、单时钟、输入门控”三项工程设计，而不是把语音结果直接接到执行器。
// 验证入口：tb_panel_compound 与 tb_panel_integration 检查门控和组合业务场景。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"
module panel_logic_top #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer PWM_HZ = `PANEL_PWM_HZ,
    parameter integer VOICE_INIT_TIMEOUT_MS = 100,
    parameter integer WAKE_WINDOW_MS = 10000,
    parameter bit ENABLE_VOICE_PROMPTS = 0,
    parameter bit USE_EEPROM_PROFILES = 0,
    parameter logic [87:0] FACTORY_PROFILES = `PANEL_FACTORY_PROFILES,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS,
    parameter bit USE_RUNTIME_TUNING = 0,
    parameter bit ENABLE_REVIEW = 0,
    parameter bit ENABLE_SCHEDULE = 0,
    parameter bit DYNAMIC_WAKE_VOCAB = 0,
    parameter bit OLED_KEYPAD = 0
) (
    input logic clk, rst,
    input wire web_valid,
    input wire [5:0] web_cmd,
    input wire oled_key_valid, physical_board_key,
    output wire manual_key_protect_active, manual_key_badge_hidden,
    input wire [5:0] oled_key_command,
    input logic [3:0] keypad_col_n,
    output logic [3:0] keypad_row_drive_low,
    input logic voice_pending,
    output logic voice_reset, voice_req_valid,
    input logic voice_req_ready,
    output logic [1:0] voice_req_op,
    input logic voice_rsp_valid, voice_rsp_ok,
    input logic [15:0] voice_rsp_result,
    input logic [6:0] voice_rsp_cmd,
    input logic restore_valid,
    input logic [2:0] restore_scene,
    input logic storage_ready,
    input logic [87:0] scene_profiles,
    input wire actuator_fault_valid,
    input wire scheduled_valid, setup_active,
    input wire [2:0] scheduled_scene,
    input wire [2:0] scheduled_devices,
    input wire [17:0] scheduled_device_cmds,
    input wire [1:0] warning_beep,
    input wire [1:0] review_mode,
    input wire voice_reconfigure,
    input wire voice_link_block,voice_link_fault,
    input wire [71:0] tune_values,
    input wire mp3_busy, mp3_done, mp3_error,
    output wire mp3_start,
    output wire [1:0] mp3_clip,
    output wire voice_awake,
    // 1=需要唤醒词；0=常驻直通。由网页命令 57 在进入核心前截获切换。
    output logic wake_required,
    output logic speech_enabled,
    output logic [1:0] oled_brightness,
    output wire tick_ms, compare_valid, event_valid,
    output wire [5:0] compare_code, event_code,
    output wire [2:0] voice_apply,
    output wire [1:0] key_page,
    output wire key_valid, key_long,
    output wire [5:0] key_cmd,
    output logic save_valid,
    output logic [2:0] save_scene,
    output logic [1:0] light_level, fan_level,
    output logic [2:0] scene,
    output logic [3:0] room_relays,
    output logic [1:0] living_level,
    output logic socket_on, muted, scene_busy,
    output logic [3:0] ui_status,
    output logic [5:0] last_voice,
    output logic confirm_pending, quiet_active,
    output wire parameter_wait, parameter_is_fan,
    output wire [6:0] confirm_mask,
    output wire confirmation_result_valid,
    output wire [3:0] confirmation_result,
    output wire voice_volume_valid, voice_volume_up,
    output logic confirm_open,
    output logic light_pwm, fan_pwm, relay_enable, buzzer_enable
);
    localparam integer MS_CYCLES = CLK_HZ / 1000;
    localparam integer MS_WIDTH = MS_CYCLES <= 1 ? 1 : $clog2(MS_CYCLES);
    logic [MS_WIDTH-1:0] ms_count;
    // 计数到一毫秒产生一个周期的使能；不要把 tick_ms 接到其他模块的时钟端。
    assign tick_ms = ms_count == MS_CYCLES - 1;
    always_ff @(posedge clk) begin
        if (rst || tick_ms) ms_count <= 0;
        else ms_count <= ms_count + 1'b1;
    end

    logic [1:0] beep_request;
    keypad_scan #(.CLK_HZ(CLK_HZ), .USE_RUNTIME_TUNING(USE_RUNTIME_TUNING), .REPEAT_NAV(OLED_KEYPAD)) keyboard (
        .clk(clk), .rst(rst), .tune_debounce(tune_values[71:64]), .col_n(keypad_col_n), .row_drive_low(keypad_row_drive_low),
        .key_valid(key_valid), .key_cmd(key_cmd), .key_long(key_long)
    );
    // Debounced presses and actual repeats only. Web input never starts this timer.
    wire manual_key_event = key_valid || key_long || (physical_board_key === 1'b1);
    manual_voice_protect #(.CLK_HZ(CLK_HZ)) keyboard_protection (
        .clk(clk),.rst(rst),.key_event(manual_key_event),.active(manual_key_protect_active),
        .badge_hidden(manual_key_badge_hidden));
    wire guard_event_valid;
    wire [6:0] guard_event_code;
    assign event_valid = guard_event_valid && !manual_key_protect_active && voice_link_block!==1'b1;
    assign event_code = guard_event_code>7'd63 ? `CMD_CONFIRM : guard_event_code[5:0];
    voice_guard #(.INIT_TIMEOUT_MS(VOICE_INIT_TIMEOUT_MS),
                  .RELEASE_TIMEOUT_MS(DYNAMIC_WAKE_VOCAB ? VOICE_INIT_TIMEOUT_MS : `PANEL_RESPONSE_MS)) voice (
        .clk(clk), .rst(rst || (USE_RUNTIME_TUNING && voice_reconfigure)), .tick_ms(tick_ms), .result_pending(voice_pending), .chip_reset(voice_reset),
        .req_valid(voice_req_valid), .req_ready(voice_req_ready), .req_op(voice_req_op),
        .rsp_valid(voice_rsp_valid), .rsp_ok(voice_rsp_ok), .rsp_result(voice_rsp_result),
        .rsp_cmd(voice_rsp_cmd),
        .event_valid(guard_event_valid), .event_code(guard_event_code), .compare_valid(compare_valid), .compare_code(compare_code)
    );
    wire setup_block = (ENABLE_SCHEDULE || USE_RUNTIME_TUNING) && setup_active;
    // 存储恢复未完成或设置页打开时，暂停普通控制命令，避免默认值覆盖恢复值。
    wire allow_commands = (!USE_EEPROM_PROFILES || (storage_ready && !restore_valid)) && !setup_block;
    // 自测页独占键盘输入；识别率测试时也将语音结果从日常设备控制中隔离。
    wire review_keys = ENABLE_REVIEW && review_mode != 0;
    wire review_voice = ENABLE_REVIEW && review_mode == 2;
    wire setup_key_beep = (setup_block || review_keys) && key_valid;
    wire [1:0] scheduled_beep = ENABLE_SCHEDULE ? warning_beep : 2'd0;
    // 网页命令先打一拍：57 只切换语音入口，不进入核心命令链；增益/灵敏度和场景存档不受影响。
    // 打拍避免“命令比较器”串进 key_valid→lock_ms 的组合路径。
    reg web_valid_r, oled_key_valid_r;
    reg [5:0] web_cmd_r, oled_key_command_r;
    always_ff @(posedge clk) begin
        if (rst) begin
            web_valid_r <= 1'b0;
            web_cmd_r <= 6'd0;
            oled_key_valid_r <= 0; oled_key_command_r <= 0;
        end else begin
            web_valid_r <= web_valid;
            web_cmd_r <= web_cmd;
            oled_key_valid_r <= (oled_key_valid === 1'b1);
            oled_key_command_r <= oled_key_command;
        end
    end
    logic [5:0] routed_key;
    wire config_allowed = allow_commands && !review_keys;
    wire voice_setting = guard_event_code >= `CMD_WAKE_MODE && guard_event_code<=7'd63;
    wire web_setting = web_cmd_r >= `CMD_WAKE_MODE;
    wire physical_valid = OLED_KEYPAD ? oled_key_valid_r : key_valid;
    wire [5:0] physical_cmd = OLED_KEYPAD ? oled_key_command_r:routed_key;
    wire key_setting = physical_cmd >= `CMD_WAKE_MODE;

    // 设置与执行器命令分流。每条路径用同一个条件选择有效位和数据。
    wire keypad_config = physical_valid && key_setting;
    wire web_config = !physical_valid && web_valid_r && web_setting;
    wire voice_config = !physical_valid && !web_valid_r && event_valid && voice_setting &&
                        !review_voice && !quiet_active;
    wire setting_valid = config_allowed && (keypad_config || web_config || voice_config);
    wire [5:0] setting_cmd = keypad_config ? physical_cmd :
                             web_config ? web_cmd_r : guard_event_code[5:0];
    always_ff @(posedge clk) begin
        if (rst) begin wake_required<=1; speech_enabled<=1; oled_brightness<=1; end
        else if(setting_valid) case(setting_cmd)
            `CMD_WAKE_MODE: wake_required<=!wake_required;
            `CMD_ALWAYS_ON: wake_required<=0;
            `CMD_WAKE_NEEDED: wake_required<=1;
            `CMD_SPEECH_TOGGLE: speech_enabled<=!speech_enabled;
            `CMD_SPEECH_OFF: speech_enabled<=0;
            `CMD_SPEECH_ON: speech_enabled<=1;
            `CMD_BRIGHTNESS: oled_brightness<=oled_brightness+1'b1;
            default: ;
        endcase
    end
    wire wake_voice_valid;
    wire [6:0] wake_voice_code;
    ld3320_wake #(.WAKE_WINDOW_MS(WAKE_WINDOW_MS), .ENABLE_PROMPTS(ENABLE_VOICE_PROMPTS)) wake_control (
        .clk(clk), .rst(rst || manual_key_protect_active || voice_link_block===1'b1), .tick_ms(tick_ms),
        .wake_required(wake_required),
        .event_valid(event_valid && !physical_valid && !web_valid_r && !voice_setting && allow_commands && !review_voice),
        .event_code(guard_event_code),
        .core_voice_valid(wake_voice_valid), .core_voice_code(wake_voice_code),
        .prompt_start(mp3_start), .prompt_clip(mp3_clip),
        .prompt_busy(mp3_busy), .prompt_done(mp3_done), .prompt_error(mp3_error),
        .awake(voice_awake), .awake_led(), .voice_idle()
    );
    reg [1:0] menu;
    reg [13:0] menu_ms;
    wire menu_allowed = allow_commands && !review_keys && !confirm_pending;
    // 菜单页号打一拍再送命令路由：切断 setup_active→allow_commands→key_page→key_cmd→lock_ms 的长组合链。
    reg [1:0] key_page_r;
    assign key_page = key_page_r;
    always_ff @(posedge clk) begin
        if (rst) key_page_r <= 2'd0;
        else key_page_r <= menu_allowed ? menu : 2'd0;
    end
    always_ff @(posedge clk) begin
        if (rst || !menu_allowed || key_long) begin menu<=0; menu_ms<=0; end
        else if (key_valid && key_cmd == 16 && (menu!=0 || ui_status==0 || ui_status==1 || ui_status==8)) begin
            menu<=menu+1'b1; menu_ms<=10000;
        end else if (key_valid || (tick_ms && menu_ms==1)) begin menu<=0; menu_ms<=0; end
        else if (tick_ms && menu_ms!=0) menu_ms<=menu_ms-1'b1;
    end
    always_comb begin
        routed_key=key_cmd;
        case ({key_page,key_cmd})
            8'd77: routed_key=6'd57; // page1 R2C0: wake mode
            8'd76: routed_key=6'd60; // page1 R2C1: speech
            8'd78: routed_key=6'd63; // page1 R2C2: brightness
            8'd68: routed_key=6'd34;
            8'd69: routed_key=6'd35;
            8'd72: routed_key=6'd36;
            8'd73: routed_key=6'd37;
            8'd84: routed_key=6'd38;
            8'd67: routed_key=6'd39;
            8'd71: routed_key=6'd40;
            8'd75: routed_key=6'd41;
            8'd132: routed_key=6'd42;
            8'd133: routed_key=6'd43;
            8'd136: routed_key=6'd44;
            8'd137: routed_key=6'd45;
            8'd148: routed_key=6'd46;
            8'd131: routed_key=6'd47;
            8'd135: routed_key=6'd48;
            8'd139: routed_key=6'd49;
            8'd196: routed_key=6'd13;
            8'd197: routed_key=6'd12;
            8'd200: routed_key=6'd14;
            8'd201: routed_key=6'd52;
            8'd212: routed_key=6'd53;
            8'd195: routed_key=6'd54;
            8'd199: routed_key=6'd55;
            8'd203: routed_key=6'd56;
            8'd202: routed_key=6'd50;
            8'd198: routed_key=6'd51;
            default: ;
        endcase
    end
    // Keep a display-only record, including voice settings intercepted before the core.
    // 同类命令同时到达时优先选择键盘。语音由核心在手动命令之后仲裁。
    wire keypad_device = physical_valid && !key_setting;
    wire web_device = !physical_valid && web_valid_r && !web_setting;
    wire business_key_valid = (keypad_device || web_device) && allow_commands && !review_keys;
    wire [5:0] business_key_cmd = keypad_device ? physical_cmd : web_cmd_r;
    wire [5:0] core_last_voice;
    wire display_voice_setting = setting_valid && !keypad_config && !web_config;
    always @(posedge clk) begin
        if (rst) last_voice <= 0;
        else if (display_voice_setting) last_voice <= guard_event_code;
        else if (confirmation_result_valid) last_voice <= core_last_voice;
        else if (wake_voice_valid && !manual_key_protect_active && !business_key_valid && wake_voice_code<=7'd63 && `VALID_VOICE_CODE(wake_voice_code))
            last_voice <= wake_voice_code[5:0];
    end
    // Volume is not an actuator, a gear, or a confirmation candidate.
    wire volume_voice_code=wake_voice_code==7'd71 || wake_voice_code==7'd72;
    assign voice_volume_valid=wake_voice_valid && volume_voice_code && !manual_key_protect_active &&
           !manual_key_event && !physical_valid && !web_valid_r && !quiet_active;
    assign voice_volume_up=wake_voice_code==7'd71;
    panel_core #(.CYCLES_PER_MS(MS_CYCLES), .USE_EEPROM_PROFILES(USE_EEPROM_PROFILES), .FACTORY_PROFILES(FACTORY_PROFILES), .ENABLE_SCHEDULE(ENABLE_SCHEDULE), .FAN_LEVELS(FAN_LEVELS)) core (
        .voice_wake_notice(event_valid && guard_event_code == `CMD_WAKE && allow_commands && !review_voice && wake_required),
        .key_valid(business_key_valid),.key_is_web(web_device),
        .key_cmd(business_key_cmd),
        .voice_valid(wake_voice_valid && !volume_voice_code && !manual_key_protect_active && !physical_valid && !web_valid_r), .voice_cmd(wake_voice_code), .last_voice(core_last_voice), .*
    );
    panel_outputs #(.CLK_HZ(CLK_HZ), .PWM_HZ(PWM_HZ), .FAN_LEVELS(FAN_LEVELS), .USE_RUNTIME_TUNING(USE_RUNTIME_TUNING)) outputs (
        .beep_request(actuator_fault_valid ? 2'd2 :
                      beep_request != 0 ? beep_request :
                      (setup_key_beep || setting_valid) ? 2'd1 : scheduled_beep), .*
    );
endmodule
