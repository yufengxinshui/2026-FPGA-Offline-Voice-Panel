`timescale 1ns / 1ps
// M6 r02 物理顶层：按同事《引脚划分与外设接口表（阶段一·最终版）》修正
// 说明：
//   1. LD3320 六线顺序：SDI=M13、SDO=R17、SCK=N15、CS=M17、RST=M16、IRQ=L15；
//   2. 继电器模块跳线设为高电平触发：socket_on=1 → relay_in1=1（吸合）；0=释放；
//   3. 显示仍为已采购的 1.54 寸 OLED（SSD1309），J21 为 DC；
//      若最终改用 12864B（ST7920），J21 需改为 PSB 并重写显示驱动；
//   4. 灯光改用扩展板灯珠 F2.0：lamp_pwm=L16（L16→100R→LED阳极→GND，高电平点亮）；
//      板载 LED0 作为同一路 PWM 的镜像指示，LED1/LED2 仍表示中/亮档；
//   5. ILA 仅在综合（USE_ILA）时例化，仿真不例化。
module top (
    input  wire        sys_clk,       // 50MHz，R4
    input  wire        sys_rst_n,     // 低有效复位，U2

    // 4x4 键盘（J2）
    output wire [3:0]  key_row,       // J17/K18/H19/F20
    input  wire [3:0]  key_col,       // G20/L18/F21/E17，内部上拉

    // 板载 UART（PC 授时）：仅接收，9600 8N1
    input  wire        uart_rxd,      // U5

    // ESP32-S3 语音（J2）：UART0 + EN
    output wire        esp_uart_tx,   // M13，FPGA → ESP RXD（GPIO44）
    input  wire        esp_uart_rx,   // R17，ESP TXD（GPIO43）→ FPGA
    output wire        esp_en,        // M16，推挽复位，高有效

    // OLED SSD1309（J2；若换 ST7920，J21 功能由 DC 改为 PSB）
    output wire        oled_cs_n,     // K16
    output wire        oled_sclk,     // N19
    output wire        oled_sdin,     // L20
    output wire        oled_dc,       // J21
    output wire        oled_res_n,    // M20

    // TB6612 风扇电机（J2）
    output wire        motor_pwm,     // M15，PWMA
    output wire        motor_ain1,    // M18，AIN1
    output wire        motor_ain2,    // M21，AIN2

    // 继电器/插座（J2；模块跳线=高电平触发）
    output wire        relay_in1,     // N22，1=吸合、0=释放

    // 板载资源
    output wire        beep,          // P16，高有效
    output wire        iic_scl,       // R6，外部 4.7K 上拉
    inout  wire        iic_sda,       // T4，外部 4.7K 上拉
    output wire        lamp_pwm,      // L16，扩展板灯珠 PWM（F2.0，高有效）
    output wire [3:0]  led            // R2/R3/V2/Y2，高电平点亮
);

    // 调试观测信号（仅用于 LED 指示与 ILA）
    wire [1:0] dbg_light_level;
    wire       dbg_voice_event;
    wire       dbg_key_event;
    wire [3:0] dbg_key_id;
    wire       dbg_key_valid;
    wire       dbg_eeprom_loaded;
    wire       dbg_eeprom_error;
    wire       dbg_rtc_valid;
    wire       dbg_rtc_error;
    wire       dbg_frame_busy;
    wire       dbg_engine_busy;
    wire       dbg_render_req;
    wire       dbg_render_done;
    wire [1:0] dbg_ui_state;          // {display_busy, engine_busy}
    wire       relay_on_high;         // system_core 的逻辑插座状态（1=通）

    assign dbg_ui_state = {dbg_frame_busy, dbg_engine_busy};

    // 内部上电复位：FPGA 配置完成后保持 10ms 复位，保证从 Flash 冷启动时
    // EEPROM/RTC/OLED/语音等外设都收到一次干净复位（即使扩展板先于核心板上电）
    reg [19:0] por_cnt;
    reg        por_done;
    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            por_cnt  <= 20'd0;
            por_done <= 1'b0;
        end else if (!por_done) begin
            if (por_cnt >= 20'd499_999) por_done <= 1'b1;
            else                        por_cnt  <= por_cnt + 20'd1;
        end
    end
    wire rst_n_int = sys_rst_n && por_done;

    // 系统集成：语音 + 键盘 + 仲裁 + 场景 + EEPROM/RTC + 显示 + 执行器
    // 运行时调参（VIO）：仅调试构建使用
    // 正式版（无 VIO）按 voice_mode 在「降噪 / 灵敏」两套参数间选择（键盘 8 切换）
    wire [7:0] tune_mic_gain;
    wire [7:0] tune_vad;
    wire [7:0] tune_vad_start;
    wire [7:0] tune_pass_frame;
    wire       tune_apply;
    wire       voice_mode;            // 1=降噪模态（默认），0=灵敏模态

    // JTAG/VIO 授时（USE_ILA 构建有效；无 ILA 时接 0，仍可键盘/串口校时）
    wire [7:0] vio_time_hour;
    wire [7:0] vio_time_min;
    wire [7:0] vio_time_sec;
    wire       vio_time_commit;

`ifndef USE_ILA
    // 双模态参数（键盘 8 切换）：
    //   降噪：MIC 0x38 / VAD 0x3C / B4 0x28 / B7 0x05（10~15cm 近场软门限，留档定稿值）
    //   灵敏：MIC 0x43 / VAD 0x18 / B4 0x0C / B7 0x00（约 40cm 安静环境实测最稳；
    //         注意 B4=0x0C/B7=0x01 曾出现无指令自触发）
    // voice_mode 变化时打一拍 apply，触发 LD3320 整芯片复位并重初始化
    assign tune_mic_gain   = voice_mode ? 8'h38 : 8'h43;
    assign tune_vad        = voice_mode ? 8'h3C : 8'h18;
    assign tune_vad_start  = voice_mode ? 8'h28 : 8'h0C;
    assign tune_pass_frame = voice_mode ? 8'h05 : 8'h00;
    assign vio_time_hour   = 8'd0;
    assign vio_time_min    = 8'd0;
    assign vio_time_sec    = 8'd0;
    assign vio_time_commit = 1'b0;

    reg voice_mode_d;
    always @(posedge sys_clk or negedge rst_n_int) begin
        if (!rst_n_int) voice_mode_d <= 1'b1;
        else            voice_mode_d <= voice_mode;
    end
    assign tune_apply = voice_mode ^ voice_mode_d;
`endif

    system_core #(
        .CLK_HZ            (50_000_000),
        .VOICE_DELAY_SCALE (1),
        .VOICE_SCLK_HZ     (1_000_000),
        .OLED_CLK_DIV      (8),
        .I2C_SCL_HZ        (100_000)
    ) u_system_core (
        .clk                (sys_clk),
        .rst_n              (rst_n_int),

        .tune_mic_gain      (tune_mic_gain),
        .tune_vad           (tune_vad),
        .tune_vad_start     (tune_vad_start),
        .tune_pass_frame    (tune_pass_frame),
        .tune_apply         (tune_apply),

        .key_row            (key_row),
        .key_col            (key_col),
        .uart_rxd           (uart_rxd),
        .vio_set_hour       (vio_time_hour),
        .vio_set_min        (vio_time_min),
        .vio_set_sec        (vio_time_sec),
        .vio_set_commit     (vio_time_commit),

        // ESP32-S3：UART + EN
        .voice_uart_tx      (esp_uart_tx),
        .voice_uart_rx      (esp_uart_rx),
        .voice_en           (esp_en),

        .oled_cs_n          (oled_cs_n),
        .oled_sclk          (oled_sclk),
        .oled_sdin          (oled_sdin),
        .oled_dc            (oled_dc),
        .oled_res_n         (oled_res_n),

        .light_pwm          (lamp_pwm),
        .fan_pwm            (motor_pwm),
        .fan_in1            (motor_ain1),
        .fan_in2            (motor_ain2),
        .relay_out          (relay_on_high),
        .beep               (beep),

        .iic_scl            (iic_scl),
        .iic_sda            (iic_sda),

        .voice_mode         (voice_mode),

        .dbg_light_level    (dbg_light_level),
        .dbg_voice_event    (dbg_voice_event),
        .dbg_key_event      (dbg_key_event),
        .dbg_key_id         (dbg_key_id),
        .dbg_key_valid      (dbg_key_valid),
        .dbg_eeprom_loaded  (dbg_eeprom_loaded),
        .dbg_eeprom_error   (dbg_eeprom_error),
        .dbg_rtc_valid      (dbg_rtc_valid),
        .dbg_rtc_error      (dbg_rtc_error),
        .dbg_frame_busy     (dbg_frame_busy),
        .dbg_engine_busy    (dbg_engine_busy),
        .dbg_render_req     (dbg_render_req),
        .dbg_render_done    (dbg_render_done)
    );

    // 继电器高电平触发：socket_on=1 → 吸合；复位 0 → 释放
    assign relay_in1 = relay_on_high;

    // 档位指示：LED0=灯光 PWM 同源镜像（板上调试用），LED1=中（50%），LED2=亮（100%），LED3 保留
    assign led[0] = lamp_pwm;
    assign led[1] = (dbg_light_level == 2'd1);
    assign led[2] = (dbg_light_level == 2'd2);
    assign led[3] = 1'b0;

`ifdef USE_ILA
    // 互锁计数：engine/display 上升沿计数 + 重叠计数（应恒为 0）
    reg [15:0] dbg_engine_runs;
    reg [15:0] dbg_frame_uploads;
    reg [15:0] dbg_overlap_cnt;
    reg        dbg_engine_d;
    reg        dbg_frame_d;

    always @(posedge sys_clk) begin
        dbg_engine_d <= dbg_engine_busy;
        dbg_frame_d  <= dbg_frame_busy;
        if (dbg_engine_busy && !dbg_engine_d) begin
            dbg_engine_runs <= dbg_engine_runs + 16'd1;
        end
        if (dbg_frame_busy && !dbg_frame_d) begin
            dbg_frame_uploads <= dbg_frame_uploads + 16'd1;
        end
        if (dbg_engine_busy && dbg_frame_busy) begin
            dbg_overlap_cnt <= dbg_overlap_cnt + 16'd1;
        end
    end

    // 运行时调参：MIC 增益 / VAD / B4 / B7 + apply 脉冲（JTAG 写入，不参与音频通路）
    vio_0 u_vio_0 (
        .clk        (sys_clk),
        .probe_in0  (dbg_overlap_cnt),
        .probe_in1  (dbg_engine_runs),
        .probe_in2  (dbg_frame_uploads),
        .probe_out0 (tune_mic_gain),
        .probe_out1 (tune_vad),
        .probe_out2 (tune_vad_start),
        .probe_out3 (tune_pass_frame),
        .probe_out4 (tune_apply)
    );

    // JTAG/VIO 授时：probe_out0~2=时/分/秒（二进制），probe_out3=commit
    vio_1 u_vio_1 (
        .clk        (sys_clk),
        .probe_in0  (16'd0),
        .probe_in1  (16'd0),
        .probe_in2  (16'd0),
        .probe_out0 (vio_time_hour),
        .probe_out1 (vio_time_min),
        .probe_out2 (vio_time_sec),
        .probe_out3 (vio_time_commit)
    );

    // M7 单模块探针（每组 4 探针，仅覆盖对应外设）
`ifdef M7_ILA_OLED
    // OLED：probe0={CS,SCLK}、SDIN、DC、RES
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 ({oled_cs_n, oled_sclk}),
        .probe1 (oled_sdin),
        .probe2 (oled_dc),
        .probe3 (oled_res_n)
    );
`else
`ifdef M7_ILA_KEY
    // 键盘：probe0=key_id[1:0]、probe1=key_id[2]、probe2=key_id[3]、probe3=key_valid
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 (dbg_key_id[1:0]),
        .probe1 (dbg_key_id[2]),
        .probe2 (dbg_key_id[3]),
        .probe3 (dbg_key_valid)
    );
`else
`ifdef M7_ILA_FAN
    // 风扇/继电器：probe0={PWM,AIN1}、AIN2、继电器、蜂鸣器
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 ({motor_pwm, motor_ain1}),
        .probe1 (motor_ain2),
        .probe2 (relay_on_high),
        .probe3 (beep)
    );
`else
`ifdef M7_ILA_I2C
    // I2C：probe0={SCL,SDA}、RTC valid、RTC error、EEPROM error
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 ({iic_scl, iic_sda}),
        .probe1 (dbg_rtc_valid),
        .probe2 (dbg_rtc_error),
        .probe3 (dbg_eeprom_error)
    );
`else
`ifdef M8_UI_ILA
    // M8 P3 上板探针：{display_busy, engine_busy}、render_req、render_done、ESP EN
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 (dbg_ui_state),
        .probe1 (dbg_render_req),
        .probe2 (dbg_render_done),
        .probe3 (esp_en)
    );
`else
`ifdef M8_GFX_TEST
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 (dbg_ui_state),
        .probe1 (dbg_render_req),
        .probe2 (dbg_render_done),
        .probe3 (dbg_frame_busy)
    );
`else
    // M7 语音调试探针：ESP UART TX/RX + EN
    ila_0 u_ila_0 (
        .clk    (sys_clk),
        .probe0 ({esp_uart_tx, esp_en}),
        .probe1 (esp_uart_rx),
        .probe2 (dbg_voice_event),
        .probe3 (dbg_ui_state)
    );
`endif
`endif
`endif
`endif
`endif
`endif
`endif

endmodule
