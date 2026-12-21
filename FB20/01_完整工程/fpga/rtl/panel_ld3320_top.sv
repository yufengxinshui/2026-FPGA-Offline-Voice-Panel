// ============================================================================
// 答辩导读：语音接口集成层，把“芯片寄存器事务”与“系统业务控制”连接起来。
// 数据通路：panel_logic_top 发出初始化/读取/释放请求，ld3320_adapter 转成 SPI 寄存器访问并返回识别结果。
// 接口划分：语音请求握手位于本层两侧，LCD、I2C 和板级引脚适配由更外层顶层负责。
// 参数作用：时钟、PWM、语音 SPI 分频、场景来源、风扇档位数及可选功能均从此处向下传递。
// 设计价值：语音芯片可以替换为仿真模型，业务层无需感知 SPI 位级波形，便于分层验证。
// 验证入口：tb_panel_ld3320 覆盖语音接口集成，tb_panel_integration 覆盖整机数据流。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

// 连接物理语音引脚；显示、I²C 和键盘的板级适配由外层顶层完成。
module panel_ld3320_top #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer PWM_HZ = `PANEL_PWM_HZ,
    parameter integer SPI_HALF_CYCLES = CLK_HZ / (2 * `PANEL_LD_SPI_HZ),
    parameter integer WAKE_WINDOW_MS = 10000,
    parameter bit ENABLE_VOICE_PROMPTS = 0,
    parameter bit USE_EEPROM_PROFILES = 0,
    parameter logic [87:0] FACTORY_PROFILES = `PANEL_FACTORY_PROFILES,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS,
    parameter bit USE_RUNTIME_TUNING = 0,
    parameter bit ENABLE_REVIEW = 0,
    parameter bit ENABLE_SCHEDULE = 0,
    parameter bit DYNAMIC_WAKE_VOCAB = 0,
    parameter bit ASRPRO_BACKEND = 0,
    parameter bit OLED_KEYPAD = 0,
    parameter bit ASR_TRUE_READBACK = 0
) (
    input  wire clk, rst,
    input wire fpga_acoustic_guard,
    input wire asr_link_healthy,asr_link_fault,verified_cmd_valid,input wire [6:0] verified_cmd,
    input wire asr_filtered_valid,asr_filtered_error,input wire [7:0] asr_filtered_byte,
    input wire asr_read_tx_valid,input wire [63:0] asr_read_tx_frame,
    output wire asr_read_tx_ready,output wire [3:0] asr_expected_flags,
    input wire web_valid,
    input wire [5:0] web_cmd,
    input wire web_volume_valid, input wire [2:0] web_volume_level,
    output wire [2:0] asr_volume_level, output wire asr_volume_busy,
    input wire oled_key_valid, physical_board_key,
    output wire manual_key_protect_active, manual_key_badge_hidden,
    input wire [5:0] oled_key_command,
    input  wire [3:0] keypad_col_n,
    output wire [3:0] keypad_row_drive_low,
    input  wire ld_irq_n, ld_sdo,
    input  wire fan_running,
    output wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi,
    input  wire restore_valid,
    input  wire [2:0] restore_scene,
    input  wire storage_ready,
    input  wire [87:0] scene_profiles,
    input wire actuator_fault_valid,
    input wire scheduled_valid, setup_active,
    input wire [2:0] scheduled_scene,
    input wire [2:0] scheduled_devices,
    input wire [17:0] scheduled_device_cmds,
    input wire [1:0] warning_beep,
    input wire [1:0] review_mode,
    input wire voice_reconfigure,
    input wire [71:0] tune_values,
    output wire tick_ms, compare_valid, event_valid,
    output wire [5:0] compare_code, event_code,
    output wire [2:0] voice_apply,
    output wire [1:0] key_page,
    output wire key_valid, key_long,
    output wire [5:0] key_cmd,
    output wire save_valid,
    output wire [2:0] save_scene,
    output wire [1:0] light_level, fan_level,
    output wire [2:0] scene,
    output wire [3:0] room_relays,
    output wire [1:0] living_level,
    output wire socket_on, muted, scene_busy,
    output wire [3:0] ui_status,
    output wire [5:0] last_voice,
    output wire confirm_pending, quiet_active,
    output wire parameter_wait, parameter_is_fan,
    output wire voice_awake,
    output wire wake_required,
    output wire speech_enabled,
    output wire [1:0] oled_brightness,
    output wire asr_config_synced,
    output wire [6:0] confirm_mask,
    output wire confirm_open,
    output wire light_pwm, fan_pwm, relay_enable, buzzer_enable
);
    (* KEEP = "TRUE", MARK_DEBUG = "TRUE" *) wire [63:0] voice_diag;
    wire voice_pending, voice_reset, voice_req_valid, voice_req_ready;
    wire [1:0] voice_req_op;
    wire voice_rsp_valid, voice_rsp_ok;
    wire [15:0] voice_rsp_result;
    wire [6:0] voice_rsp_cmd;
    wire [5:0] spi_voice_rsp_cmd;
    wire confirmation_result_valid;
    wire [3:0] confirmation_result;
    wire voice_volume_valid,voice_volume_up;
    wire volume_reply_valid;
    wire [7:0] volume_reply_data;
    wire volume_tx_valid,volume_tx_ready;
    wire [7:0] volume_tx_data;
    wire mp3_busy, mp3_done, mp3_error, mp3_start;
    wire [1:0] mp3_clip, mp3_active_clip;

    wire voice_link_block=ASR_TRUE_READBACK && !asr_link_healthy;
    wire voice_link_fault=ASR_TRUE_READBACK && asr_link_fault;
    panel_logic_top #(
        .CLK_HZ(CLK_HZ), .PWM_HZ(PWM_HZ), .VOICE_INIT_TIMEOUT_MS(`PANEL_VOICE_INIT_MS), .WAKE_WINDOW_MS(WAKE_WINDOW_MS),
        .ENABLE_VOICE_PROMPTS(ENABLE_VOICE_PROMPTS),
        .USE_EEPROM_PROFILES(USE_EEPROM_PROFILES), .FACTORY_PROFILES(FACTORY_PROFILES), .ENABLE_SCHEDULE(ENABLE_SCHEDULE), .ENABLE_REVIEW(ENABLE_REVIEW), .USE_RUNTIME_TUNING(USE_RUNTIME_TUNING), .FAN_LEVELS(FAN_LEVELS), .DYNAMIC_WAKE_VOCAB(DYNAMIC_WAKE_VOCAB), .OLED_KEYPAD(OLED_KEYPAD)
    ) panel (.*);
    wire config_valid;
    wire [3:0] config_flags;
    wire [3:0] requested_flags={manual_key_protect_active,speech_enabled && !quiet_active && !manual_key_protect_active,voice_awake && !manual_key_protect_active,wake_required};
    assign asr_expected_flags=requested_flags;
    reg [3:0] acknowledged_flags;
    reg [$clog2(CLK_HZ+1)-1:0] ack_age;
    always @(posedge clk) begin
        if(rst || voice_reset)begin acknowledged_flags<=0;ack_age<=CLK_HZ;end
        else if(config_valid)begin acknowledged_flags<=config_flags;ack_age<=0;end
        else if(ack_age<CLK_HZ)ack_age<=ack_age+1'b1;
    end
    assign asr_config_synced=ASRPRO_BACKEND && !voice_reset && ack_age<CLK_HZ && acknowledged_flags==requested_flags;
    generate if (ASRPRO_BACKEND) begin : asrpro_voice
        // ASR-PRO 5.0 复用 J5 的 LD3320 引脚：ld_sdo 作为 UART RX，ld_rst_n 复位模块。
        // 其余 SPI 输出保持安全电平，避免板上 LD3320 干扰共享网络。
        uart_voice_adapter #(.CLK_HZ(CLK_HZ), .BAUD(115_200), .INIT_MS(100),.VERIFIED_INPUT(ASR_TRUE_READBACK)) asr (
            .clk(clk), .chip_reset(voice_reset), .tick_ms(tick_ms),
            .uart_rx(ld_sdo), .module_rst_n(ld_rst_n),
            .wire_valid(asr_filtered_valid),.wire_error(asr_filtered_error),.wire_byte(asr_filtered_byte),
            .asr_link_healthy(asr_link_healthy),.asr_verified_valid(verified_cmd_valid),.asr_verified_cmd(verified_cmd),
            .req_valid(voice_req_valid), .req_ready(voice_req_ready), .req_op(voice_req_op),
            .rsp_valid(voice_rsp_valid), .rsp_ok(voice_rsp_ok),
            .rsp_result(voice_rsp_result), .rsp_cmd(voice_rsp_cmd),
            .result_pending(voice_pending), .voice_diag(voice_diag),
            .config_valid(config_valid),.config_flags(config_flags),.voice_inhibit(manual_key_protect_active),
            .volume_reply_valid(volume_reply_valid),.volume_reply_data(volume_reply_data)
        );
        // 四线风扇与四路继电器改接 J5 的 LD3320 空脚：
        // ld_sck(J5-6) 输出风扇 25 kHz PWM，ld_cs_n(J5-5) 作为备用继电器 R4。
        // 前提是板上 LD3320 模块已拔除，否则这两脚会与芯片争用。
        assign ld_sck = fan_pwm && fan_running;
        assign ld_cs_n = !rst && room_relays[3];
        asr_control_tx #(.CLK_HZ(CLK_HZ)) config_tx(.clk(clk),.rst(rst),.flags({fpga_acoustic_guard===1'b1,requested_flags}),.result_valid(confirmation_result_valid),.result_data(confirmation_result),.scene_valid(save_valid && requested_flags[2] && asr_link_healthy),.scene_id(save_scene),.volume_valid(volume_tx_valid),
            .volume_data(volume_tx_data),.volume_ready(volume_tx_ready),.tx(ld_sdi),
            .ext_valid(ASR_TRUE_READBACK && asr_read_tx_valid),.ext_frame(asr_read_tx_frame),.ext_ready(asr_read_tx_ready));
        home8_volume_controller volume_control(
            .clk(clk),.rst(rst || voice_reset),.tick_ms(tick_ms),
            .web_valid(web_volume_valid),.web_level(web_volume_level),
            .voice_valid(voice_volume_valid),.voice_up(voice_volume_up),
            .voice_inhibit(manual_key_protect_active || key_valid || key_long || physical_board_key===1'b1 || quiet_active),
            .reply_valid(volume_reply_valid),.reply_data(volume_reply_data),
            .tx_valid(volume_tx_valid),.tx_ready(volume_tx_ready),.tx_data(volume_tx_data),
            .reported_level(asr_volume_level),.volume_busy(asr_volume_busy));
        assign mp3_busy = 1'b0;
        assign mp3_done = 1'b0;
        assign mp3_error = 1'b0;
        assign mp3_active_clip = 2'd0;
    end else begin : ld3320_voice
        assign voice_rsp_cmd={1'b0,spi_voice_rsp_cmd};
        assign asr_volume_level=0;assign asr_volume_busy=0;assign asr_read_tx_ready=0;
        assign config_valid=0;assign config_flags=0;
        ld3320_adapter #(.CLK_HZ(CLK_HZ), .SPI_HALF_CYCLES(SPI_HALF_CYCLES), .USE_RUNTIME_TUNING(USE_RUNTIME_TUNING), .ENABLE_MP3(ENABLE_VOICE_PROMPTS), .DYNAMIC_WAKE_VOCAB(DYNAMIC_WAKE_VOCAB)) asr (
            .gain(tune_values[63:56]), .sensitivity(tune_values[55:48]), .voice_awake(voice_awake),
            .clk(clk), .chip_reset(voice_reset), .tick_ms(tick_ms), .req_valid(voice_req_valid),
            .req_ready(voice_req_ready), .req_op(voice_req_op), .rsp_valid(voice_rsp_valid),
            .rsp_ok(voice_rsp_ok), .rsp_result(voice_rsp_result), .rsp_cmd(spi_voice_rsp_cmd),
            .result_pending(voice_pending), .voice_diag(voice_diag),
            .mp3_start(mp3_start), .mp3_clip(mp3_clip), .mp3_busy(mp3_busy),
            .mp3_done(mp3_done), .mp3_error(mp3_error), .mp3_active_clip(mp3_active_clip),
            .irq_n(ld_irq_n), .sdo(ld_sdo),
            .rst_n(ld_rst_n), .cs_n(ld_cs_n), .sck(ld_sck), .sdi(ld_sdi)
        );
    end endgenerate
endmodule
