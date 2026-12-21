// ============================================================================
// 答辩导读：业务控制核心，把统一命令码转换为灯、风扇、插座、静音和场景状态。
// 输入来源：键盘、双读校验后的语音、RTC 定时事件和 EEPROM 恢复事件共用一套命令判决。
// 核心机制：包含手动优先锁、语音静默窗口、开关全部设备的歧义确认、档位数字窗口及场景分步执行。
// 场景时序：先立即写入灯光，随后按 STEP_CYCLES 更新风扇，最后更新插座/静音并发布保存事件。
// 优先级：定时场景高于普通命令；同周期键盘优先于语音；场景运行期间拒绝会造成冲突的普通控制。
// 输出约定：save_valid、voice_apply、beep_request 均为单周期事件，稳态设备状态由电平信号表示。
// 答辩重点：强调“先仲裁、后执行、再保存”，避免语音歧义、恢复覆盖和场景半完成状态。
// 验证入口：tb_panel_core 覆盖命令边界，tb_panel_compound 覆盖组合优先级。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module panel_core #(
    parameter integer CYCLES_PER_MS = `PANEL_CLK_HZ / 1000,
    parameter logic [87:0] FACTORY_PROFILES = `PANEL_FACTORY_PROFILES,
    parameter integer CONFIRM_TIMEOUT_MS = `PANEL_CONFIRM_MS,
    parameter bit ALLOW_NUMBER_SELECTION = 1,
    parameter bit USE_EEPROM_PROFILES = 0,
    parameter bit ENABLE_SCHEDULE = 0,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS,
    parameter integer PARAM_WINDOW_MS = `PANEL_PARAM_MS
) (
    input logic clk, rst, tick_ms,
    input wire voice_link_fault,
    input logic key_valid, voice_valid,
    input wire key_is_web,
    input wire voice_wake_notice,
    input logic [5:0] key_cmd,
    input logic [6:0] voice_cmd,
    // EEPROM 记录通过完整性校验后，用一个时钟周期的脉冲通知核心恢复场景。
    input logic restore_valid,
    input logic [2:0] restore_scene,
    input logic [87:0] scene_profiles,
    input logic scheduled_valid,
    input logic [2:0] scheduled_scene,
    input logic [2:0] scheduled_devices,
    input logic [17:0] scheduled_device_cmds,
    output logic [1:0] light_level, fan_level,
    output logic [2:0] scene,
    output wire socket_on,
    output logic [3:0] room_relays,
    output logic [1:0] living_level,
    output logic muted, scene_busy,
    output logic [3:0] ui_status,
    output logic [5:0] last_voice,
    output logic confirm_pending, quiet_active,
    output wire parameter_wait, parameter_is_fan,
    output logic [6:0] confirm_mask,
    output logic confirmation_result_valid,
    output logic [3:0] confirmation_result,
    output logic confirm_open,
    output logic [1:0] beep_request,
    // 完整场景的三个设备动作均完成后，存储模块才消费此保存事件。
    output logic save_valid,
    output logic [2:0] save_scene,
    output logic [2:0] voice_apply
);
    localparam logic [13:0] UI_MS = 14'(`PANEL_UI_MS);
    localparam logic [13:0] LOCK_MS = 14'(`PANEL_MANUAL_LOCK_MS);
    localparam logic [12:0] QUIET_MS = 13'(`PANEL_QUIET_MS);
    localparam integer STEP_CYCLES = `PANEL_SCENE_STEP_MS * CYCLES_PER_MS;
    localparam integer STEP_WIDTH = $clog2(STEP_CYCLES + 1);
    localparam int LIGHT = 0, FAN = 1, SOCKET = 2, MODE = 3;

    logic [13:0] lock_ms [0:7];
    logic [7:0] lock_from_web;
    logic [1:0] phase_owner;
    wire is_web = key_valid && (key_is_web === 1'b1);
    wire [1:0] input_rank = !key_valid ? 2'd1 : is_web ? 2'd2 : 2'd3;
    logic [13:0] ui_ms;
    logic [12:0] quiet_ms;
    logic [1:0] failures;
    logic failure_semantic;
    logic [2:0] requested_scene;
    logic [3:0] next_relays;
    assign socket_on = room_relays[0];
    logic [1:0] phase;
    logic [STEP_WIDTH-1:0] step_left;
    logic [1:0] next_fan;
    logic next_socket, next_mute, persist_scene;
    logic [12:0] parameter_ms;
    logic parameter_fan;
    assign parameter_wait = parameter_ms != 0;
    assign parameter_is_fan = parameter_fan;

    reg link_fault_before;
    always @(posedge clk)if(rst)link_fault_before<=0;else link_fault_before<=voice_link_fault===1'b1;
    wire scheduled_event = ENABLE_SCHEDULE && scheduled_valid;
    wire event_valid = key_valid || (voice_valid && (!quiet_active || voice_cmd == `CMD_VOICE_FAULT));
    logic [6:0] raw_cmd;
    logic [5:0] cmd;
    // Confirmation remaps only device/selection codes, never a scene or bulk code.
    // Decode scenes before that mux to keep scene-control fanout off its long cone.
    wire [6:0] direct_cmd = key_valid ? {1'b0,key_cmd} : voice_cmd;
    function automatic logic is_scene_code(input logic [5:0] code);
        case (code)
            `CMD_NORMAL, `CMD_SLEEP, `CMD_AWAY,
            6'd52,6'd53,6'd54,6'd55,6'd56: is_scene_code = 1'b1;
            default: is_scene_code = 1'b0;
        endcase
    endfunction
    wire scene_command = key_valid ? is_scene_code(key_cmd) : (voice_cmd<=7'd63 && is_scene_code(voice_cmd[5:0]));
    wire [2:0] decoded_scene = direct_cmd >= 52 && direct_cmd <= 56 ? 3'(direct_cmd - 49) : direct_cmd == `CMD_SLEEP ? `SCENE_SLEEP :
                               direct_cmd == `CMD_AWAY ? `SCENE_AWAY : `SCENE_NORMAL;
    wire [6:0] active_devices = {room_relays, fan_level != 0, living_level != 0, light_level != 0};
    wire [6:0] eligible = raw_cmd == `CMD_OPEN ? ~active_devices : active_devices;
    wire exclusive_candidate = |confirm_mask && ((confirm_mask & (confirm_mask - 7'd1)) == 0);
    wire confirm_live = confirm_pending && !(tick_ms && ui_ms == 1);
    wire parameter_live = parameter_ms != 0 && !(tick_ms && parameter_ms == 1);
    wire explicit_level = cmd >= `CMD_LIGHT_1 && cmd <= `CMD_FAN_3;
    wire wait_for_level = cmd == `CMD_LIGHT_SET || cmd == `CMD_FAN_SET;
    wire ordinary_command = (cmd >= `CMD_LIGHT_ON && cmd <= `CMD_SOCKET_OFF) || explicit_level ||
                            cmd == `CMD_MUTE_TOGGLE || cmd == `CMD_SOCKET_TOGGLE || (cmd >= 34 && cmd <= 51);

    logic [6:0] chosen;
    logic [2:0] chosen_index;
    // A pending name selection must still be a valid candidate at the instant of execution.
    wire [6:0] still_eligible = confirm_open ? ~active_devices : active_devices;
    // 命令归一化是答辩时的关键组合逻辑：先把确认选择、数字档位和直接命令统一成 cmd，
    // 后续时序状态机只处理一种命令格式，避免同一设备动作在多个分支重复实现。
    always_comb begin
        raw_cmd = key_valid ? {1'b0,key_cmd} : voice_cmd;
        chosen = 0;
        chosen_index = 0;
        cmd = raw_cmd <= 63 ? raw_cmd[5:0] : 6'd0;
        if (confirm_live) begin
            if (raw_cmd == `CMD_CONFIRM && !is_web && exclusive_candidate)
                chosen = confirm_mask;
            // Physical keys carry a fixed device tag; no selection from the webpage.
            else if (key_valid && !is_web) case (key_cmd)
                6'd42: chosen[0]=1;
                6'd46: chosen[1]=1;
                `CMD_FAN_OFF: chosen[2]=1;
                6'd35: chosen[3]=1;
                6'd37: chosen[4]=1;
                6'd39: chosen[5]=1;
                6'd41: chosen[6]=1;
                default: ;
            endcase
            else if (!key_valid && raw_cmd>=7'd64 && raw_cmd<=7'd70)
                chosen = 7'b1 << (raw_cmd-7'd64);
            chosen = chosen & confirm_mask & still_eligible;
            case (chosen)
                7'b0000001: begin chosen_index=0;cmd=confirm_open ? 6'd43 : 6'd42;end
                7'b0000010: begin chosen_index=1;cmd=confirm_open ? 6'd47 : 6'd46;end
                7'b0000100: begin chosen_index=2;cmd=confirm_open ? `CMD_FAN_ON : `CMD_FAN_OFF;end
                7'b0001000: begin chosen_index=3;cmd=confirm_open ? 6'd34 : 6'd35;end
                7'b0010000: begin chosen_index=4;cmd=confirm_open ? 6'd36 : 6'd37;end
                7'b0100000: begin chosen_index=5;cmd=confirm_open ? 6'd38 : 6'd39;end
                7'b1000000: begin chosen_index=6;cmd=confirm_open ? 6'd40 : 6'd41;end
                default: ;
            endcase
        end else if (!key_valid && parameter_live && raw_cmd >= `CMD_ONE && raw_cmd <= `CMD_THREE) begin
            cmd = (parameter_fan ? `CMD_FAN_1 : `CMD_LIGHT_1) + (raw_cmd[5:0] - `CMD_ONE);
        end
    end

    function automatic logic [7:0] command_targets(input logic [5:0] code);
        case (code)
            `CMD_LIGHT_1, `CMD_LIGHT_2, `CMD_LIGHT_3, `CMD_LIGHT_SET,
            `CMD_LIGHT_ON, `CMD_LIGHT_OFF, `CMD_LIGHT_UP, `CMD_LIGHT_DOWN: command_targets = 8'b00010001;
            `CMD_FAN_1, `CMD_FAN_2, `CMD_FAN_3, `CMD_FAN_SET,
            `CMD_FAN_ON, `CMD_FAN_OFF, `CMD_FAN_UP, `CMD_FAN_DOWN: command_targets = 4'b0010;
            `CMD_SOCKET_ON, `CMD_SOCKET_OFF, `CMD_SOCKET_TOGGLE: command_targets = 4'b0100;
            `CMD_MUTE_TOGGLE: command_targets = 4'b1000;
            6'd34,6'd35: command_targets = 8'h04;
            6'd36,6'd37: command_targets = 8'h20;
            6'd38,6'd39: command_targets = 8'h40;
            6'd40,6'd41: command_targets = 8'h80;
            6'd42,6'd43,6'd44,6'd45: command_targets = 8'h01;
            6'd46,6'd47,6'd48,6'd49: command_targets = 8'h10;
            6'd50,6'd51: command_targets = 8'hFF;
            default: command_targets = 0;
        endcase
    endfunction

    function automatic logic [1:0] fan_after(input logic [5:0] code, input logic [1:0] level);
        case (code)
            `CMD_FAN_ON: fan_after = level == 0 ? 2'd1 : level;
            `CMD_FAN_OFF: fan_after = 0;
            `CMD_FAN_UP: fan_after = level < FAN_LEVELS ? level + 1'b1 : level;
            default: fan_after = level != 0 ? level - 1'b1 : 2'd0;
        endcase
    endfunction

    wire [7:0] targets = command_targets(cmd);
    wire [7:0] locked = {lock_ms[7] != 0, lock_ms[6] != 0, lock_ms[5] != 0, lock_ms[4] != 0, lock_ms[MODE] != 0, lock_ms[SOCKET] != 0,
                         lock_ms[FAN] != 0, lock_ms[LIGHT] != 0};
    wire [7:0] higher_locks = is_web ? (locked & ~lock_from_web) :
                                         key_valid ? 8'd0 : locked;
    wire blocked_by_manual = (higher_locks & (scene_command ? 8'hFF : targets)) != 0;
    wire blocked_by_scene_owner = scene_busy && scene_command && input_rank < phase_owner;
    // Independent timers respect active manual locks; prior scene semantics unchanged.
    wire [7:0] timer_foreground_targets = !event_valid ? 8'd0 :
        (scene_command || direct_cmd==7'd50 || direct_cmd==7'd51) ? 8'hff : targets;
    reg [7:0] timer_claimed,timer_target;
    reg [2:0] timer_apply;
    reg [5:0] timer_cmd;
    always_comb begin
        timer_claimed=0;timer_target=0;timer_apply=0;timer_cmd=0;
        for(integer i=0;i<3;i++)begin
            timer_cmd=scheduled_device_cmds[6*i +:6];
            timer_target=command_targets(timer_cmd);
            if(ENABLE_SCHEDULE && !scheduled_event && !scene_busy && scheduled_devices[i]===1'b1 &&
               |timer_target && !(|(timer_target & (timer_claimed | locked | timer_foreground_targets))) &&
               (FAN_LEVELS==3 || timer_cmd!=6'd33))begin
                timer_apply[i]=1;timer_claimed=timer_claimed|timer_target;
            end
        end
    end
    wire preempt_scene_for_manual = event_valid && key_valid && !blocked_by_manual &&
              scene_busy && input_rank > phase_owner && ordinary_command &&
              (!confirm_live || chosen!=0) && !(cmd == `CMD_FAN_3 && FAN_LEVELS == 2);
    wire accept_scene = (event_valid && scene_command && !blocked_by_manual && !blocked_by_scene_owner) || scheduled_event;
    // Distinguish recognized unsupported appliances from acoustic rejects:
    // two failures of one type plus one of the other must never count as three.
    wire same_failure_kind = failure_semantic == (raw_cmd == `CMD_UNSUPPORTED);
    wire third_failure = failures == 2 && same_failure_kind;
    assign quiet_active = quiet_ms != 0;
    assign scene_busy = phase != 0;

    // 从第一步动作起直接计主时钟周期，使联动间隔不受毫秒使能相位影响。
    task automatic begin_scene(input logic [2:0] id, input logic persist);
        logic [10:0] profile;
        logic [87:0] profiles;
        profiles = USE_EEPROM_PROFILES ? scene_profiles : FACTORY_PROFILES;
        profile = profiles[11*id +: 11];
        requested_scene <= id;
        persist_scene <= persist;
        phase <= 1;
        phase_owner <= scheduled_event || !event_valid ? 2'd1 : input_rank;
        {next_mute, next_relays, next_fan, living_level, light_level} <= profile;
    endtask

    // Decode counter loads independently of UI and device-output priority muxes.
    // 50/51 are valid direct bulk commands; confirmation, busy and voice locks
    // are the only rejection branches that can apply to these two codes.
    wire bulk_step_start = !scheduled_event && event_valid &&
                           (direct_cmd == 6'd50 || direct_cmd == 6'd51) &&
                           (!scene_busy || preempt_scene_for_manual) && !confirm_live && !blocked_by_manual;
    wire restore_step_start = !scheduled_event && !event_valid && restore_valid &&
                              restore_scene <= 7 && !scene_busy;
    wire step_start = accept_scene ||
                      bulk_step_start || restore_step_start;
    wire step_running = scene_busy && !accept_scene && !preempt_scene_for_manual;
    always_ff @(posedge clk) begin
        if (rst) step_left <= 0;
        else if (step_start || (step_running && step_left == 1 && phase == 1))
            step_left <= STEP_CYCLES;
        else if (step_running) step_left <= step_left - 1'b1;
    end

    // Remember the last nonzero applied brightness, including manual and scene changes.
    // Power-on default is level 1; switching off never erases the setting.
    logic [1:0] remembered_light_level;
    always_ff @(posedge clk) begin
        if (rst) remembered_light_level <= 2'd1;
        else if (light_level != 0) remembered_light_level <= light_level;
    end

    // Lock updates have their own priority cone. Scene commands are valid voice codes,
    // and manual ordinary commands bypass all voice-only rejection branches.
    wire clear_locks = accept_scene && (scheduled_event || (key_valid && !is_web));
    wire manual_lock_load = key_valid && !scheduled_event && !blocked_by_manual &&
                            (!scene_busy || preempt_scene_for_manual) &&
                            ordinary_command && (!confirm_live || chosen != 0) &&
                            !(cmd == `CMD_FAN_3 && FAN_LEVELS == 2);
    for (genvar lock_id = 0; lock_id < 8; lock_id = lock_id + 1) begin : manual_locks
        always_ff @(posedge clk) begin
            if (rst || clear_locks)begin lock_ms[lock_id] <= 0;lock_from_web[lock_id]<=0;end
            else if (manual_lock_load && targets[lock_id])begin
              lock_ms[lock_id] <= LOCK_MS;lock_from_web[lock_id]<=is_web;
            end
            else if (tick_ms && lock_ms[lock_id] != 0)
                lock_ms[lock_id] <= lock_ms[lock_id] - 1'b1;
        end
    end
    // 主时序过程分为三段：毫秒窗口递减、场景步进、事件判决。
    // 非阻塞赋值保证同一时钟沿统一更新；后面的场景/事件分支可覆盖前面的默认事件脉冲。
    always_ff @(posedge clk) begin
        if (rst) begin
            light_level <= 0;
            fan_level <= 0;
            room_relays <= 0;
            living_level <= 0;
            next_relays <= 0;
            muted <= 0;
            scene <= `SCENE_NORMAL;
            requested_scene <= `SCENE_NORMAL;
            phase <= 0;
            next_fan <= 0;
            next_socket <= 0;
            next_mute <= 0;
            persist_scene <= 0;
            ui_status <= `UI_HOME;
            last_voice <= 0;
            confirmation_result_valid <= 0;
            confirmation_result <= 0;
            confirm_pending <= 0;
            confirm_mask <= 0;
            confirm_open <= 0;
            parameter_ms <= 0;
            parameter_fan <= 0;
            failures <= 0;failure_semantic <= 0;
            ui_ms <= 0;
            quiet_ms <= 0;
            beep_request <= 0;
            save_valid <= 0;
            voice_apply <= 0;
            save_scene <= `SCENE_NORMAL;
            phase_owner <= 0;
        end else begin
            beep_request <= 0;
            confirmation_result_valid <= 0;
            save_valid <= 0;
            voice_apply <= 0;
            // 毫秒级窗口只在 tick_ms 有效时递减；主逻辑仍由 50 MHz 时钟驱动。
            if (tick_ms) begin
                if (parameter_ms != 0) begin
                    parameter_ms <= parameter_ms - 1'b1;
                    if (parameter_ms == 1) begin
                        ui_status <= `UI_PARAM_TIMEOUT;
                        beep_request <= muted ? 2'd0 : 2'd2;
                        ui_ms <= UI_MS;
                    end
                end
                if (quiet_ms != 0) begin
                    quiet_ms <= quiet_ms - 1'b1;
                    if (quiet_ms == 1 && ui_status == `UI_QUIET) begin ui_status<=`UI_HOME;ui_ms<=0;end
                end
                if (ui_ms != 0) begin
                    ui_ms <= ui_ms - 1'b1;
                    if (ui_ms == 1) begin
                        ui_status <= `UI_HOME;
                        confirm_pending <= 0;
                    end
                end
            end
            // A confirmed wake clears stale result text without issuing a device command.
            // Active confirmation, parameter entry and faults retain priority.
            if (voice_wake_notice && !quiet_active && !confirm_pending && !scene_busy &&
                parameter_ms == 0 && ui_status != `UI_MANUAL) begin
                ui_status <= `UI_HOME;
                ui_ms <= 0;
                quiet_ms <= 0;
                failures <= 0;
            end
            // 正在联动时按主时钟精确计步；若受理新场景，旧步骤让位给新场景。
            if (scene_busy && !accept_scene && !preempt_scene_for_manual) begin
                if (step_left == 1) begin
                    if (phase == 1) begin
                        fan_level <= next_fan;
                        phase <= 2;
                    end else begin
                        room_relays <= next_relays;
                        muted <= next_mute;
                        scene <= requested_scene;
                        phase <= 0;
                        save_valid <= persist_scene;
                        save_scene <= requested_scene;
                        // 睡眠场景不发成功提示音，其他已受理场景按逻辑发声。
                        beep_request <= persist_scene && !next_mute ? 2'd1 : 2'd0;
                    end
                end
            end

            // 此分支体现事件优先级：定时任务优先进入场景，不受手动锁和语音静默限制。
            // Commit multiple non-overlapping device targets without rewriting scene/EEPROM.
            if(|timer_apply)begin
                ui_status<=`UI_SCHEDULED;ui_ms<=UI_MS;beep_request<=muted ? 2'd0 : 2'd1;
                for(integer i=0;i<3;i++)if(timer_apply[i])begin
                    case(scheduled_device_cmds[6*i +:6])
                        42:light_level<=0;43:light_level<=1;44:light_level<=2;45:light_level<=3;
                        46:living_level<=0;47:living_level<=1;48:living_level<=2;49:living_level<=3;
                        7:fan_level<=0;31:fan_level<=1;32:fan_level<=2;33:fan_level<=3;
                        34:room_relays[0]<=1;35:room_relays[0]<=0;
                        36:room_relays[1]<=1;37:room_relays[1]<=0;
                        38:room_relays[2]<=1;39:room_relays[2]<=0;
                        40:room_relays[3]<=1;41:room_relays[3]<=0;
                        default: ;
                    endcase
                end
            end
            if (scheduled_event) begin
                parameter_ms <= 0;
                ui_ms <= UI_MS;
                ui_status <= `UI_SCHEDULED;
                confirm_pending <= 0;
                save_valid <= 0;
                begin_scene(scheduled_scene, 1'b1);
            // 进入命令处理；键盘与语音同周期到达时，命令选择逻辑优先采用键盘。
            end else if (event_valid && !(raw_cmd>=7'd64 && raw_cmd<=7'd70 && !confirm_live)) begin
                // A failed utterance may be retried within the original parameter deadline.
                // Do not extend the deadline; cancel, other valid commands and faults still end it.
                if (key_valid || (voice_cmd != `CMD_UNRECOGNIZED && voice_cmd != `CMD_UNSUPPORTED)) parameter_ms <= 0;
                ui_ms <= UI_MS;
                if (!key_valid && `VALID_VOICE_CODE(voice_cmd) && voice_cmd != `CMD_UNSUPPORTED) begin
                    if (voice_cmd<=7'd63) last_voice <= voice_cmd[5:0];
                    failures <= 0;
                    quiet_ms <= 0; // Only accepted speech outside the fixed quiet period clears this counter.
                end
                if (!key_valid && cmd == `CMD_VOICE_FAULT) begin
                    failures <= 0;
                    ui_status <= `UI_VOICE_FAULT;
                    confirm_pending <= 0;
                    beep_request <= muted || quiet_active ? 2'd0 : 2'd2;
                end else if (!key_valid && (cmd == `CMD_UNRECOGNIZED || raw_cmd == `CMD_UNSUPPORTED)) begin
                    ui_status <= third_failure ? `UI_QUIET : raw_cmd == `CMD_UNSUPPORTED ? `UI_UNSUPPORTED : `UI_UNKNOWN;
                    beep_request <= muted ? 2'd0 : 2'd2;
                    confirm_pending <= 0;
                    failure_semantic <= raw_cmd == `CMD_UNSUPPORTED;
                    if (third_failure) begin
                        failures <= 0;
                        quiet_ms <= QUIET_MS;
                        parameter_ms <= 0; // quiet terminates the pending selection
                    end else failures <= same_failure_kind ? failures + 1'b1 : 2'd1;
                end else if (blocked_by_scene_owner || blocked_by_manual) begin
                    ui_status <= `UI_MANUAL;
                    confirm_pending <= 0;
                    beep_request <= muted ? 2'd0 : 2'd2;
                end else if (accept_scene) begin
                    confirm_pending <= 0;
                    ui_status <= `UI_OK;
                    save_valid <= 0;
                    beep_request <= decoded_scene == `SCENE_SLEEP && !muted ? 2'd1 : 2'd0;
                    if (!key_valid) voice_apply <= 3'b111;
                    begin_scene(decoded_scene, 1'b1);
                end else if (raw_cmd == `CMD_CANCEL) begin
                    confirm_pending <= 0;
                    ui_status <= `UI_CANCELLED;
                    beep_request <= muted ? 2'd0 : 2'd1;
                end else if (scene_busy && !preempt_scene_for_manual && (ordinary_command || wait_for_level || raw_cmd == `CMD_CLOSE ||
                                            raw_cmd == `CMD_OPEN)) begin
                    ui_status <= `UI_BUSY;
                    beep_request <= muted ? 2'd0 : 2'd2;
                end else if (!key_valid && (raw_cmd == `CMD_CLOSE || raw_cmd == `CMD_OPEN)) begin
                    confirm_mask <= eligible;
                    confirm_open <= raw_cmd == `CMD_OPEN;
                    confirm_pending <= eligible != 0;
                    ui_status <= eligible != 0 ? `UI_CONFIRM : `UI_NO_ACTION;
                    beep_request <= eligible == 0 && !muted ? 2'd2 : 2'd0;
                    if (eligible != 0) ui_ms <= 14'(CONFIRM_TIMEOUT_MS);
                end else if (confirm_live && chosen == 0) begin
                    ui_status <= `UI_CONFIRM;
                    ui_ms <= tick_ms && ui_ms != 0 ? ui_ms - 1'b1 : ui_ms;
                // 只检查本命令实际涉及的设备位；其他设备的手动锁不会阻断此命令。

                // 先收到设备前缀时打开数字窗口；后续数字由前面的归一化逻辑转成指定档位。
                end else if (!key_valid && wait_for_level) begin
                    parameter_ms <= 13'(PARAM_WINDOW_MS);
                    parameter_fan <= cmd == `CMD_FAN_SET;
                    ui_status <= `UI_WAIT_NUMBER;
                end else if (cmd == `CMD_FAN_3 && FAN_LEVELS == 2) begin
                    ui_status <= `UI_BAD_LEVEL;
                    beep_request <= muted ? 2'd0 : 2'd2;
                end else if (ordinary_command) begin
                    if (confirm_live && chosen!=0) begin
                        last_voice <= cmd;
                        if (!key_valid) begin
                            confirmation_result_valid <= 1;
                            confirmation_result <= {confirm_open,chosen_index};
                        end
                    end
                    if(preempt_scene_for_manual)begin phase<=0;save_valid<=0;persist_scene<=0;end
                    confirm_pending <= 0;
                    ui_status <= `UI_OK;
                    if (!key_valid) voice_apply <= targets[2:0];
                    // 手动锁由上方独立时序块更新；设备动作保持本周期执行。
                    beep_request <= muted ? 2'd0 : 2'd1;
                    if (cmd >= 34 && cmd <= 41) room_relays[(cmd-34)/2] <= !cmd[0];
                    if (cmd >= 42 && cmd <= 45)
                        light_level <= (confirm_live && chosen[0] && confirm_open) ? remembered_light_level : 2'(cmd-42);
                    if (cmd >= 46 && cmd <= 49) living_level <= 2'(cmd-46);
                    if (cmd == 50 || cmd == 51) begin
                        light_level <= cmd == 50 ? 3 : 0;
                        living_level <= cmd == 50 ? 3 : 0;
                        next_fan <= cmd == 50 ? 1 : 0;
                        next_relays <= cmd == 50 ? 15 : 0;
                        next_mute <= muted;
                        requested_scene <= scene;
                        persist_scene <= 0;
                        phase <= 1;
                        phase_owner<=input_rank;
                    end
                    // Legacy generic lamp commands operate both room lights.
                    case (cmd)
                        `CMD_LIGHT_1: living_level <= 1;
                        `CMD_LIGHT_2: living_level <= 2;
                        `CMD_LIGHT_3: living_level <= 3;
                        `CMD_LIGHT_ON: if (living_level == 0) living_level <= 1;
                        `CMD_LIGHT_OFF: living_level <= 0;
                        `CMD_LIGHT_UP: if (living_level < 3) living_level <= living_level + 1'b1;
                        `CMD_LIGHT_DOWN: if (living_level != 0) living_level <= living_level - 1'b1;
                        default: ;
                    endcase
                    case (cmd)
                        `CMD_LIGHT_1: light_level <= 1;
                        `CMD_LIGHT_2: light_level <= 2;
                        `CMD_LIGHT_3: light_level <= 3;
                        `CMD_FAN_1: fan_level <= 1;
                        `CMD_FAN_2: fan_level <= 2;
                        `CMD_FAN_3: fan_level <= 3;
                        `CMD_LIGHT_ON: if (light_level == 0) light_level <= remembered_light_level;
                            `CMD_LIGHT_OFF: light_level <= 0;
                            `CMD_LIGHT_UP: if (light_level < 3) light_level <= light_level + 1'b1;
                            `CMD_LIGHT_DOWN: if (light_level != 0) light_level <= light_level - 1'b1;
                            `CMD_FAN_ON, `CMD_FAN_OFF, `CMD_FAN_UP, `CMD_FAN_DOWN:
                                fan_level <= fan_after(cmd, fan_level);
                            `CMD_SOCKET_ON: room_relays[0] <= 1;
                            `CMD_SOCKET_OFF: room_relays[0] <= 0;
                            `CMD_SOCKET_TOGGLE: room_relays[0] <= !socket_on;
                            `CMD_MUTE_TOGGLE: begin
                                muted <= !muted;
                                beep_request <= muted ? 2'd1 : 2'd0;
                            end
                            default: ;
                    endcase
                end else begin
                    ui_status <= `UI_UNKNOWN;
                    beep_request <= muted ? 2'd0 : 2'd2;
                end
            end else if (restore_valid && restore_scene <= 7 && !scene_busy) begin
                begin_scene(restore_scene, 1'b0);
            end
            if(voice_link_fault===1'b1 && !link_fault_before)begin
              confirm_pending<=0;parameter_ms<=0;
              if(!muted && !event_valid && !scheduled_event && !(|timer_apply))beep_request<=2;
            end
        end
    end
endmodule




