`timescale 1ns / 1ps
// ============================================================================
// testbench : tb_system_core
// 验证对象 : system_core + model_ld3320 + model_keypad_4x4 + model_i2c_dev + model_ssd1309
// 覆盖     : 上电默认/EEPROM 空白/OLED/RTC、语音端到端、键盘端到端、
//            三场景 0/200/400ms、响应 ≤500ms、静音、歧义确认、静默 5s、
//            EEPROM 场景保存与掉电恢复、UI 界面出现
// 自检     : 末尾输出 SELFCHECK: PASS/FAIL, checks=N, fails=M
// ============================================================================

module tb_system_core;

    localparam integer CLK_HZ = 1_000_000;   // 1MHz，1ms=1000 拍

    reg clk;
    reg rst_n;

    // 键盘
    wire [3:0] key_row;
    wire [3:0] key_col;
    reg [15:0] pressed;

    // PC 授时串口
    reg uart_rxd;

    // JTAG/VIO 授时
    reg [7:0] vio_set_hour;
    reg [7:0] vio_set_min;
    reg [7:0] vio_set_sec;
    reg       vio_set_commit;

    // 语音
    wire voice_cs_n;
    wire voice_sclk;
    wire voice_mosi;
    wire voice_miso;
    wire voice_int_n;
    wire voice_rst_n;

    // OLED
    wire oled_cs_n;
    wire oled_sclk;
    wire oled_sdin;
    wire oled_dc;
    wire oled_res_n;

    // 执行器/总线
    wire light_pwm;
    wire fan_pwm;
    wire fan_in1;
    wire fan_in2;
    wire relay_out;
    wire beep;
    wire iic_scl;
    wire iic_sda;

    // I2C 开漏总线仿真上拉（实物为 4.7K 外部上拉）
    pullup (iic_scl);
    pullup (iic_sda);

    // 调试
    wire [1:0] dbg_light_level;
    wire [1:0] dbg_fan_level;
    wire       dbg_socket;
    wire       dbg_mute;
    wire [1:0] dbg_scene;
    wire [4:0] dbg_screen;
    wire [3:0] dbg_lock_status;
    wire       dbg_silent;
    wire       dbg_confirm;
    wire [2:0] dbg_unrecog_count;
    wire [3:0] dbg_voice_state;
    wire [7:0] dbg_voice_cmd;
    wire       dbg_voice_event;
    wire       dbg_key_event;
    wire       dbg_scene_busy;
    wire       dbg_eeprom_loaded;
    wire       dbg_eeprom_error;
    wire       dbg_rtc_valid;
    wire       dbg_rtc_error;
    wire       dbg_frame_busy;
    wire       dbg_oled_init;

    // 语音模型注入
    reg        inject_valid;
    reg        inject_hold;
    reg        inject_unrecog;
    reg        inject_status_mismatch;
    reg [3:0]  inject_mismatch_times;
    reg        inject_illegal_id;
    reg [7:0]  inject_word_id;
    reg [7:0]  inject_ba;
    reg        inject_no_irq;
    reg        inject_spi_dead;
    reg        inject_reset_stuck;
    reg        rtc_inject_nack;

    wire [7:0]  word_count;
    wire [7:0]  last_word_id;
    wire [7:0]  reset_count;
    wire [15:0] trans_count;
    wire        protocol_error;
    wire        word_overflow;

    wire oled_display_on;

    system_core #(
        .CLK_HZ            (CLK_HZ),
        .VOICE_DELAY_SCALE (1000),
        .VOICE_SCLK_HZ     (125_000),
        .OLED_CLK_DIV      (8),
        .I2C_SCL_HZ        (100_000)
    ) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .tune_mic_gain      (8'h38),
        .tune_vad           (8'h38),
        .tune_vad_start     (8'h28),
        .tune_pass_frame    (8'h05),
        .tune_apply         (1'b0),
        .key_row            (key_row),
        .key_col            (key_col),
        .uart_rxd           (uart_rxd),
        .vio_set_hour       (vio_set_hour),
        .vio_set_min        (vio_set_min),
        .vio_set_sec        (vio_set_sec),
        .vio_set_commit     (vio_set_commit),
        .voice_cs_n         (voice_cs_n),
        .voice_sclk         (voice_sclk),
        .voice_mosi         (voice_mosi),
        .voice_miso         (voice_miso),
        .voice_int_n        (voice_int_n),
        .voice_rst_n        (voice_rst_n),
        .oled_cs_n          (oled_cs_n),
        .oled_sclk          (oled_sclk),
        .oled_sdin          (oled_sdin),
        .oled_dc            (oled_dc),
        .oled_res_n         (oled_res_n),
        .light_pwm          (light_pwm),
        .fan_pwm            (fan_pwm),
        .fan_in1            (fan_in1),
        .fan_in2            (fan_in2),
        .relay_out          (relay_out),
        .beep               (beep),
        .iic_scl            (iic_scl),
        .iic_sda            (iic_sda),
        .dbg_light_level    (dbg_light_level),
        .dbg_fan_level      (dbg_fan_level),
        .dbg_socket         (dbg_socket),
        .dbg_mute           (dbg_mute),
        .dbg_scene          (dbg_scene),
        .dbg_screen         (dbg_screen),
        .dbg_lock_status    (dbg_lock_status),
        .dbg_silent         (dbg_silent),
        .dbg_confirm        (dbg_confirm),
        .dbg_unrecog_count  (dbg_unrecog_count),
        .dbg_voice_state    (dbg_voice_state),
        .dbg_voice_cmd      (dbg_voice_cmd),
        .dbg_voice_event    (dbg_voice_event),
        .dbg_key_event      (dbg_key_event),
        .dbg_scene_busy     (dbg_scene_busy),
        .dbg_eeprom_loaded  (dbg_eeprom_loaded),
        .dbg_eeprom_error   (dbg_eeprom_error),
        .dbg_rtc_valid      (dbg_rtc_valid),
        .dbg_rtc_error      (dbg_rtc_error),
        .dbg_frame_busy     (dbg_frame_busy),
        .dbg_oled_init      (dbg_oled_init)
    );

    // ---------------- 外设模型 ----------------
    model_ld3320 #(
        .IRQ_DELAY_CYCLES (2000)
    ) u_voice_model (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .cs_n                  (voice_cs_n),
        .sclk                  (voice_sclk),
        .mosi                  (voice_mosi),
        .miso                  (voice_miso),
        .rstb                  (voice_rst_n),
        .irq_n                 (voice_int_n),
        .inject_valid          (inject_valid),
        .inject_hold           (inject_hold),
        .inject_unrecog        (inject_unrecog),
        .inject_status_mismatch(inject_status_mismatch),
        .inject_mismatch_times (inject_mismatch_times),
        .inject_illegal_id     (inject_illegal_id),
        .inject_word_id        (inject_word_id),
        .inject_ba             (inject_ba),
        .inject_no_irq         (inject_no_irq),
        .inject_spi_dead       (inject_spi_dead),
        .inject_reset_stuck    (inject_reset_stuck),
        .word_count            (word_count),
        .last_word_id          (last_word_id),
        .reset_count           (reset_count),
        .trans_count           (trans_count),
        .protocol_error        (protocol_error),
        .word_overflow         (word_overflow)
    );

    model_keypad_4x4 u_keypad (
        .row     (key_row),
        .pressed (pressed),
        .col     (key_col)
    );

    model_i2c_dev #(
        .DEV_ADDR  (7'h50),
        .IS_EEPROM (1),
        .MEM_BYTES (8192)
    ) u_eeprom_mem (
        .clk                (clk),
        .scl                (iic_scl),
        .sda                (iic_sda),
        .inject_nack        (1'b0),
        .inject_abort_write (1'b0),
        .inject_read_fail   (1'b0)
    );

    model_i2c_dev #(
        .DEV_ADDR  (7'h51),
        .IS_EEPROM (0),
        .MEM_BYTES (256)
    ) u_rtc_mem (
        .clk                (clk),
        .scl                (iic_scl),
        .sda                (iic_sda),
        .inject_nack        (rtc_inject_nack),
        .inject_abort_write (1'b0),
        .inject_read_fail   (1'b0)
    );

    model_ssd1309 u_oled_model (
        .cs_n       (oled_cs_n),
        .sclk       (oled_sclk),
        .sdin       (oled_sdin),
        .dc         (oled_dc),
        .res_n      (oled_res_n),
        .display_on (oled_display_on)
    );

    // ---------------- 监视 ----------------
    integer checks;
    integer fails;
    integer voice_ev_cnt;
    integer unrecog_ev_cnt;
    integer beep_rise_cnt;
    integer screen_main_seen;
    integer screen_manual_seen;
    integer screen_scene_seen;
    integer screen_confirm_seen;
    integer screen_silent_seen;
    integer screen_storage_seen;
    integer screen_rtc_err_seen;
    integer scene_start_cnt;
    integer scene_req_cnt;
    time    t_voice_ev;
    time    t_scene0;
    time    t_light_chg;
    time    t_fan_chg;
    time    t_socket_chg;
    time    t_mute_chg;
    reg [1:0] light_d;
    reg [1:0] fan_d;
    reg       socket_d;
    reg       mute_d;
    reg       busy_d;
    reg       beep_d;
    reg [1:0] last_sys_beep_mode;
    reg [7:0] last_voice_before;
    reg [7:0] voice_mode_before;
    reg       mute_before;
    integer   scene_before;
    integer   beep_before;

    // 记录送进 beep_ctrl 的最近蜂鸣模式（含 RTC 预告/取消/设置键）
    always @(posedge clk) begin
        if (dut.beep_valid_mux)
            last_sys_beep_mode <= dut.beep_mode_mux;
    end

    initial begin
        checks = 0;
        fails  = 0;
        voice_ev_cnt = 0;
        unrecog_ev_cnt = 0;
        beep_rise_cnt = 0;
        screen_main_seen = 0;
        screen_manual_seen = 0;
        screen_scene_seen = 0;
        screen_confirm_seen = 0;
        screen_silent_seen = 0;
        screen_storage_seen = 0;
        screen_rtc_err_seen = 0;
        scene_start_cnt = 0;
        scene_req_cnt = 0;
        t_voice_ev = 0;
        t_scene0 = 0;
        t_light_chg = 0;
        t_fan_chg = 0;
        t_socket_chg = 0;
        t_mute_chg = 0;
        light_d = 2'd0;
        fan_d = 2'd0;
        socket_d = 1'b0;
        mute_d = 1'b0;
        busy_d = 1'b0;
        beep_d = 1'b0;
        uart_rxd = 1'b1;
        vio_set_hour   = 8'd0;
        vio_set_min    = 8'd0;
        vio_set_sec    = 8'd0;
        vio_set_commit = 1'b0;
        last_sys_beep_mode = 2'd0;
        last_voice_before = 8'd0;
        voice_mode_before = 8'd0;
        mute_before = 1'b0;
        scene_before = 0;
        beep_before = 0;
    end

    always @(negedge clk) begin
        if (dbg_voice_event) begin
            voice_ev_cnt = voice_ev_cnt + 1;
            t_voice_ev = $time;
        end
        if (dut.u_voice.unrecog_event) begin
            unrecog_ev_cnt = unrecog_ev_cnt + 1;
        end
        if (beep && !beep_d) begin
            beep_rise_cnt = beep_rise_cnt + 1;
        end
        beep_d = beep;

        case (dbg_screen)
            4'd0: screen_main_seen = 1;
            4'd2: screen_manual_seen = 1;
            4'd6: screen_confirm_seen = 1;
            4'd7: screen_scene_seen = 1;
            4'd8: screen_storage_seen = 1;
            4'd5: screen_silent_seen = 1;
            4'd10: screen_rtc_err_seen = 1;
            default: ;
        endcase

        if (dbg_scene_busy && !busy_d) begin
            scene_start_cnt = scene_start_cnt + 1;
            t_scene0 = $time;
            t_light_chg = 0;
            t_fan_chg = 0;
            t_socket_chg = 0;
            t_mute_chg = 0;
        end
        busy_d = dbg_scene_busy;
        if (dut.scene_req)
            scene_req_cnt = scene_req_cnt + 1;

        if (dbg_light_level != light_d) begin
            light_d = dbg_light_level;
            if ((t_scene0 != 0) && (($time - t_scene0) < 1_000_000_000)) t_light_chg = $time;
        end
        if (dbg_fan_level != fan_d) begin
            fan_d = dbg_fan_level;
            if ((t_scene0 != 0) && (($time - t_scene0) < 1_000_000_000)) t_fan_chg = $time;
        end
        if (dbg_socket != socket_d) begin
            socket_d = dbg_socket;
            if ((t_scene0 != 0) && (($time - t_scene0) < 1_000_000_000)) t_socket_chg = $time;
        end
        if (dbg_mute != mute_d) begin
            mute_d = dbg_mute;
            if ((t_scene0 != 0) && (($time - t_scene0) < 1_000_000_000)) t_mute_chg = $time;
        end
    end

    // ---------------- 任务 ----------------
    task check;
        input cond;
        input integer id;
        begin
            checks = checks + 1;
            if (!cond) begin
                fails = fails + 1;
                $display("FAIL[%0d] t=%0t", id, $time);
            end else begin
                $display("PASS[%0d] t=%0t", id, $time);
            end
        end
    endtask

    task wait_ms;
        input integer n;
        integer i;
        begin
            for (i = 0; i < n * (CLK_HZ / 1000); i = i + 1) begin
                @(negedge clk);
            end
        end
    endtask

    task press_key;
        input [3:0] id;
        begin
            @(negedge clk);
            pressed[id] = 1'b1;
            wait_ms(8);
            @(negedge clk);
            pressed[id] = 1'b0;
            wait_ms(8);   // 确保释放被 4ms 判稳窗口识别，连续同键可再次触发
        end
    endtask

    task uart_send_byte;
        input [7:0] b;
        integer i;
        begin
            uart_rxd = 1'b0;          // 起始位
            #104166;
            for (i = 0; i < 8; i = i + 1) begin
                uart_rxd = b[i];      // LSB 先发
                #104166;
            end
            uart_rxd = 1'b1;          // 停止位
            #104166;
        end
    endtask

    task voice_cmd;
        input [7:0] id;
        integer t;
        integer ev0;
        begin
            @(negedge clk);
            inject_hold    = 1'b1;
            inject_valid   = 1'b1;
            inject_word_id = id;
            inject_ba      = 8'd1;
            wait_ms(2);
            ev0 = voice_ev_cnt;
            @(negedge clk);
            inject_hold = 1'b0;
            t = 0;
            while ((voice_ev_cnt == ev0) && (t < 50000)) begin
                @(negedge clk);
                t = t + 1;
            end
            inject_hold = 1'b1;
            wait_ms(3);
        end
    endtask

    task voice_unrecog;
        integer t;
        integer ev0;
        begin
            @(negedge clk);
            inject_hold    = 1'b1;
            inject_unrecog = 1'b1;
            inject_valid   = 1'b1;
            wait_ms(2);
            ev0 = unrecog_ev_cnt;
            @(negedge clk);
            inject_hold = 1'b0;
            t = 0;
            while ((unrecog_ev_cnt == ev0) && (t < 50000)) begin
                @(negedge clk);
                t = t + 1;
            end
            inject_hold    = 1'b1;
            inject_unrecog = 1'b0;
            wait_ms(3);
        end
    endtask

    task wait_voice_ready;
        integer t;
        begin
            t = 0;
            while ((dbg_voice_state != 4'd5) && (t < 200000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(dbg_voice_state == 4'd5, 800);
        end
    endtask

    task wait_eeprom_load;
        integer t;
        begin
            t = 0;
            while ((dbg_eeprom_loaded != 1'b1) && (t < 500000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(dbg_eeprom_loaded == 1'b1, 801);
        end
    endtask

    task wait_rtc_valid;
        integer t;
        begin
            t = 0;
            while ((dbg_rtc_valid != 1'b1) && (t < 1500000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(dbg_rtc_valid == 1'b1, 802);
        end
    endtask

    task reset_system;
        begin
            @(negedge clk);
            rst_n = 1'b0;
            pressed = 16'd0;
            inject_hold = 1'b1;
            repeat (20) @(negedge clk);
            rst_n = 1'b1;
        end
    endtask

    task rtc_set_time;
        input [7:0] h;
        input [7:0] m;
        input [7:0] s;
        begin
            u_rtc_mem.mem[2] = s;
            u_rtc_mem.mem[3] = m;
            u_rtc_mem.mem[4] = h;
            u_rtc_mem.mem[5] = 8'h01;
            u_rtc_mem.mem[6] = 8'h01;
            u_rtc_mem.mem[7] = 8'h01;
            u_rtc_mem.mem[8] = 8'h25;
        end
    endtask

    task rtc_poll;
        begin
            @(negedge clk);
            force dut.u_rtc.u_tick.tick_1s = 1'b1;
            @(negedge clk);
            release dut.u_rtc.u_tick.tick_1s;
            wait_ms(5);
        end
    endtask

    initial clk = 1'b0;
    always #500 clk = ~clk;   // 1MHz

    initial begin
        rst_n = 1'b0;
        pressed = 16'd0;
        inject_valid = 1'b1;
        inject_hold = 1'b1;
        inject_unrecog = 1'b0;
        inject_status_mismatch = 1'b0;
        inject_mismatch_times = 4'd0;
        inject_illegal_id = 1'b0;
        inject_word_id = 8'd1;
        inject_ba = 8'd1;
        inject_no_irq = 1'b0;
        inject_spi_dead = 1'b0;
        inject_reset_stuck = 1'b0;
        rtc_inject_nack = 1'b0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;

        // ------------------------------------------------------------------
        // T1 上电：EEPROM 空白 -> 默认参数 + 存储异常界面
        // ------------------------------------------------------------------
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dbg_light_level == 2'd1, 1);
        check(dbg_fan_level == 2'd1, 2);
        check(dbg_socket == 1'b0, 3);
        check(dbg_mute == 1'b0, 4);
        check(dbg_scene == 2'd0, 5);
        check(dbg_eeprom_error == 1'b1, 6);
        check(screen_storage_seen == 1, 7);
        check(dbg_rtc_valid == 1'b1, 8);
        wait_voice_ready;
        wait_ms(300);
        check(oled_display_on == 1'b1, 9);
        check(u_oled_model.data_count > 0, 10);
        check(screen_main_seen == 1, 11);
        check(dbg_oled_init == 1'b1, 12);

        // 等存储异常临时界面结束
        wait_ms(2200);
        check(dbg_screen == 4'd0, 13);

        // ------------------------------------------------------------------
        // T2 语音端到端与响应时间
        // ------------------------------------------------------------------
        voice_cmd(8'h02);                    // 关闭灯
        check(dbg_light_level == 2'd0, 14);
        check(($time - t_voice_ev) <= 500_000_000, 15);   // ≤500ms
        voice_cmd(8'h01);                    // 打开灯
        check(dbg_light_level == 2'd1, 16);
        voice_cmd(8'h05);                    // 打开风扇
        check(dbg_fan_level == 2'd1, 17);
        voice_cmd(8'h09);                    // 打开插座
        check(dbg_socket == 1'b1, 18);
        check(beep_rise_cnt >= 1, 19);
        check(dbg_voice_cmd == 8'h09, 20);
        check(word_count == 8'd20, 21);
        check(protocol_error == 1'b0, 22);

        // ------------------------------------------------------------------
        // T3 场景（离家）：0/200/400ms + 静音 500ms
        // ------------------------------------------------------------------
        t_scene0 = 0;
        voice_cmd(8'h0D);                    // 进入离家模式
        check(scene_start_cnt >= 1, 23);
        check(screen_scene_seen == 1, 24);
        wait_ms(650);
        check(dbg_light_level == 2'd0, 25);
        check(dbg_fan_level == 2'd0, 26);
        check(dbg_socket == 1'b0, 27);
        check(dbg_mute == 1'b1, 28);
        check(t_light_chg != 0 && (t_light_chg - t_scene0) <= 5_000_000, 29);
        check(t_fan_chg != 0 && (t_fan_chg - t_scene0) >= 195_000_000 &&
              (t_fan_chg - t_scene0) <= 210_000_000, 30);
        check(t_socket_chg != 0 && (t_socket_chg - t_scene0) >= 395_000_000 &&
              (t_socket_chg - t_scene0) <= 410_000_000, 31);
        check(t_mute_chg != 0 && (t_mute_chg - t_scene0) >= 490_000_000 &&
              (t_mute_chg - t_scene0) <= 520_000_000, 32);

        // ------------------------------------------------------------------
        // T4 EEPROM 场景保存（B 副本）
        // ------------------------------------------------------------------
        wait_ms(350);
        check(u_eeprom_mem.mem[8'h20] == 8'h56 && u_eeprom_mem.mem[8'h21] == 8'h50, 33);
        check(u_eeprom_mem.mem[8'h24] == 8'd2, 34);
        check(u_eeprom_mem.mem[8'h25] == 8'd1, 35);
        check(u_eeprom_mem.mem[8'h28] == 8'd1 && u_eeprom_mem.mem[8'h29] == 8'd1, 36);   // 场景0 灯中/风扇低

        // ------------------------------------------------------------------
        // T5 复位/掉电恢复：从 B 副本恢复场景 2 + 静音
        // ------------------------------------------------------------------
        reset_system;
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dbg_scene == 2'd2, 37);
        check(dbg_light_level == 2'd0, 38);
        check(dbg_fan_level == 2'd0, 39);
        check(dbg_socket == 1'b0, 40);
        check(dbg_mute == 1'b1, 41);
        check(dbg_eeprom_error == 1'b0, 42);
        check(dbg_rtc_valid == 1'b1, 43);
        wait_voice_ready;

        voice_cmd(8'h0F);                    // 取消静音
        check(dbg_mute == 1'b0, 44);

        // ------------------------------------------------------------------
        // T6 歧义确认：语音 0x11 + 键盘 2 + *
        // ------------------------------------------------------------------
        voice_cmd(8'h11);
        check(dbg_confirm == 1'b1, 45);
        check(screen_confirm_seen == 1, 46);
        press_key(4'd1);                     // 候选 2 风扇
        press_key(4'd12);                    // * 确认
        check(dbg_confirm == 1'b0, 47);
        check(dbg_fan_level == 2'd1, 48);

        // ------------------------------------------------------------------
        // T7 响应时间：语音关风扇
        // ------------------------------------------------------------------
        voice_cmd(8'h06);
        check(dbg_fan_level == 2'd0, 49);
        check(($time - t_voice_ev) <= 500_000_000, 50);

        // ------------------------------------------------------------------
        // T8 连续 3 次无法识别 -> 静默 5s（赛题原文）；语音屏蔽、键盘正常
        // ------------------------------------------------------------------
        voice_unrecog;
        check(dbg_unrecog_count == 3'd1, 51);
        wait_ms(2000);
        voice_unrecog;
        check(dbg_unrecog_count == 3'd2, 52);
        wait_ms(2000);
        voice_unrecog;
        check(dbg_silent == 1'b1, 53);
        check(screen_silent_seen == 1, 54);
        begin : silent_voice
            integer l0;
            l0 = dbg_light_level;
            voice_cmd(8'h01);                // 静默期语音被忽略
            check(dbg_light_level == l0, 55);
            press_key(4'd0);                 // 键盘照常
            check(dbg_light_level == ((l0 < 2'd2) ? (l0 + 2'd1) : l0), 56);
        end
        check(dbg_lock_status[0] == 1'b1, 57);
        wait_ms(5100);
        check(dbg_silent == 1'b0, 58);

        // ------------------------------------------------------------------
        // T9 键盘端到端 + 手动模式界面
        // ------------------------------------------------------------------
        press_key(4'd2);                     // 3 = 风扇加速：0→1
        check(dbg_fan_level == 2'd1, 59);
        wait_ms(10);                         // 等按键释放消抖，确保第二次按键产生新事件
        press_key(4'd2);                     // 3 = 风扇加速：1→2
        check(dbg_fan_level == 2'd2, 204);
        check(dbg_lock_status[1] == 1'b1, 60);
        press_key(4'd4);                     // 4 = 插座切换
        check(dbg_socket == 1'b1, 61);
        check(dbg_lock_status[2] == 1'b1, 62);
        check(screen_manual_seen == 1, 63);
        check(dbg_key_event == 1'b0, 64);    // 事件为单周期

        // ------------------------------------------------------------------
        // T10 显示/时钟/总线健康
        // ------------------------------------------------------------------
        check(u_oled_model.data_count > 0, 65);
        check(oled_display_on == 1'b1, 66);
        check(dbg_rtc_valid == 1'b1, 67);
        check(dbg_rtc_error == 1'b0, 68);
        check(dbg_oled_init == 1'b1, 69);
        check(protocol_error == 1'b0, 70);
        check(word_overflow == 1'b0, 71);

        // ------------------------------------------------------------------
        // T11 RTC 读错误提示与恢复（NACK 注入 + 强制一次轮询）
        // ------------------------------------------------------------------
        rtc_inject_nack = 1'b1;
        @(negedge clk); force dut.u_rtc.u_tick.tick_1s = 1'b1;
        @(negedge clk); release dut.u_rtc.u_tick.tick_1s;
        wait_ms(5);
        check(dbg_rtc_error == 1'b1, 72);
        check(screen_rtc_err_seen == 1, 73);
        rtc_inject_nack = 1'b0;
        @(negedge clk); force dut.u_rtc.u_tick.tick_1s = 1'b1;
        @(negedge clk); release dut.u_rtc.u_tick.tick_1s;
        wait_ms(5);
        check(dbg_rtc_error == 1'b0, 74);
        wait_ms(2100);
        check(dbg_screen == 4'd0, 75);

        // ------------------------------------------------------------------
        // T12 场景掉电恢复：手动静音不落盘，恢复场景默认参数
        // ------------------------------------------------------------------
        press_key(4'd5);                     // 普通场景（灯中/风扇低/插座断/可鸣）
        wait_ms(1000);                       // 场景 400ms + 保存延迟 + 写周期
        check(dbg_scene == 2'd0, 76);
        press_key(4'd8);                     // 手动静音 -> mute=1
        wait_ms(700);
        check(dbg_mute == 1'b1, 77);
        reset_system;
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dbg_scene == 2'd0, 78);        // 场景保持
        check(dbg_mute == 1'b0, 79);         // 普通场景默认：可鸣
        check(dbg_light_level == 2'd1, 80);  // 普通默认：灯中
        check(dbg_fan_level == 2'd1, 81);    // 普通默认：风扇低
        check(dbg_socket == 1'b0, 82);       // 插座默认断

        // ------------------------------------------------------------------
        // T12b 睡眠场景：手动调整灯/风扇/插座/铃后断电，仍恢复睡眠默认
        // ------------------------------------------------------------------
        press_key(4'd6);                     // 睡眠场景
        wait_ms(1000);
        check(dbg_scene == 2'd1, 85);
        check(dbg_mute == 1'b1, 86);         // 睡眠默认静音
        press_key(4'd0);                     // 灯 +
        press_key(4'd2);                     // 风扇加速 1→2
        press_key(4'd4);                     // 插座切换 -> 通
        press_key(4'd8);                     // 取消静音
        wait_ms(50);
        check(dbg_light_level == 2'd1, 87);
        check(dbg_fan_level == 2'd2, 88);
        check(dbg_socket == 1'b1, 89);
        check(dbg_mute == 1'b0, 90);
        wait_ms(700);                        // 手调状态不应触发落盘
        reset_system;
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dbg_scene == 2'd1, 91);        // 场景仍是睡眠
        check(dbg_light_level == 2'd0, 92);  // 睡眠默认：灯关
        check(dbg_fan_level == 2'd1, 93);    // 睡眠默认：风扇低
        check(dbg_socket == 1'b0, 94);       // 睡眠默认：插座断
        check(dbg_mute == 1'b1, 95);         // 睡眠默认：静音

        // ------------------------------------------------------------------
        // T13 唤醒模式全局设置掉电保存
        // ------------------------------------------------------------------
        press_key(4'd10);                    // 9：唤醒增强模式开
        wait_ms(700);                        // 200ms 保存延迟 + 写周期
        check(dut.u_arb.wake_en == 1'b1, 83);
        reset_system;
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dut.u_arb.wake_en == 1'b1, 84);

        // ------------------------------------------------------------------
        // T14 语音模态全局设置掉电保存
        // ------------------------------------------------------------------
        check(dut.u_arb.voice_mode == 1'b1, 96);   // T13 重启后默认降噪
        press_key(4'd9);                     // 8：降噪 -> 灵敏
        wait_ms(700);                        // 200ms 保存延迟 + 写周期
        check(dut.u_arb.voice_mode == 1'b0, 97);
        reset_system;
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dut.u_arb.voice_mode == 1'b0, 98);   // 模态掉电保持
        check(dut.u_arb.wake_en == 1'b1, 99);      // 唤醒模式同时保持

        // ==================================================================
        // T15 RTC 完整链路：预告→倒计时→到点→睡眠场景→保存
        // ==================================================================
        check(dut.u_rtc_cfg.cfg_enable == 1'b1, 100);
        check((dut.u_rtc_cfg.cfg_hour == 8'd22) && (dut.u_rtc_cfg.cfg_min == 8'd0), 101);
        check(dut.u_rtc_cfg.cfg_scene == 2'd1, 102);
        last_voice_before = dut.last_voice_cmd;

        rtc_set_time(8'h21, 8'h59, 8'h49);
        rtc_poll;
        rtc_set_time(8'h21, 8'h59, 8'h50);
        rtc_poll;
        check(dut.u_rtc_sched.countdown_active == 1'b1, 103);
        check(dut.u_rtc_sched.countdown_sec == 4'd10, 104);
        check(dut.u_rtc_sched.countdown_scene == 2'd1, 105);
        check(dbg_screen == 4'd12, 106);           // 倒计时页
        check(last_sys_beep_mode == 2'd3, 107);    // 三短鸣
        rtc_set_time(8'h21, 8'h59, 8'h55);
        rtc_poll;
        check(dut.u_rtc_sched.countdown_sec == 4'd5, 108);
        rtc_set_time(8'h21, 8'h59, 8'h59);
        rtc_poll;
        check(dut.u_rtc_sched.countdown_sec == 4'd1, 109);

        scene_before = scene_start_cnt;
        rtc_set_time(8'h22, 8'h00, 8'h00);
        rtc_poll;
        check(scene_start_cnt > scene_before, 110);
        check(dbg_scene == 2'd1, 111);
        check(dbg_scene_busy == 1'b1, 112);
        check(dbg_screen == 4'd7, 113);            // 场景页接管
        check(dut.last_voice_cmd == last_voice_before, 114); // 不刷新最近语音
        wait_ms(520);
        check(dbg_light_level == 2'd0, 115);
        check(dbg_fan_level == 2'd1, 116);
        check(dbg_socket == 1'b0, 117);
        check(dbg_mute == 1'b1, 118);
        wait_ms(400);                              // 场景保存延迟 + 写周期
        check(((u_eeprom_mem.mem[2] == 8'h03) &&
               (u_eeprom_mem.mem[22] == 8'd1) &&
               (u_eeprom_mem.mem[23] == 8'd22) &&
               (u_eeprom_mem.mem[24] == 8'd0) &&
               (u_eeprom_mem.mem[25] == 8'd1) &&
               (u_eeprom_mem.mem[26] == 8'd0)) ||
              ((u_eeprom_mem.mem[32+2] == 8'h03) &&
               (u_eeprom_mem.mem[32+22] == 8'd1) &&
               (u_eeprom_mem.mem[32+23] == 8'd22) &&
               (u_eeprom_mem.mem[32+24] == 8'd0) &&
               (u_eeprom_mem.mem[32+25] == 8'd1) &&
               (u_eeprom_mem.mem[32+26] == 8'd0)), 119); // 定时字段随 v3 记录保留

        // ==================================================================
        // T16 倒计时 # 取消本次，当天不再触发
        // ==================================================================
        rtc_set_time(8'h21, 8'h59, 8'h49);
        rtc_poll;
        rtc_set_time(8'h21, 8'h59, 8'h50);
        rtc_poll;
        check(dut.u_rtc_sched.countdown_active == 1'b1, 120);
        press_key(4'd14);                          // #
        wait_ms(2);
        check(dut.u_rtc_sched.countdown_active == 1'b0, 121);
        check(dbg_screen == 4'd0, 122);
        scene_before = scene_start_cnt;
        rtc_set_time(8'h22, 8'h00, 8'h00);
        rtc_poll;
        check(scene_start_cnt == scene_before, 123);
        check(dbg_scene_busy == 1'b0, 124);
        rtc_set_time(8'h22, 8'h00, 8'h03);         // 离开取消窗口
        rtc_poll;

        // ==================================================================
        // T17 设置页保存/放弃与按键不串命令
        // ==================================================================
        voice_mode_before = dut.u_arb.voice_mode;
        mute_before = dbg_mute;
        press_key(4'd11);                          // C 进入设置
        wait_ms(2);
        check(dut.rtc_settings_active == 1'b1, 125);
        check(dbg_screen == 4'd11, 126);
        check(dut.u_arb.voice_mode == voice_mode_before, 127); // C 键不切语音模态
        press_key(4'd0);                           // 1 小时+
        press_key(4'd2);                           // 3 分钟+
        press_key(4'd8);                           // 7 使能切换
        press_key(4'd9);                           // 8 场景循环
        check(dut.u_rtc_cfg.edit_hour == 8'd23, 128);
        check(dut.u_rtc_cfg.edit_min == 8'd1, 129);
        check(dut.u_rtc_cfg.edit_enable == 1'b0, 130);
        check(dut.u_rtc_cfg.edit_scene == 2'd2, 131);
        check(dbg_mute == mute_before, 132);       // 设置页 7 键不再切静音
        press_key(4'd12);                          // * 保存
        wait_ms(2);
        check(dut.rtc_settings_active == 1'b0, 133);
        check((dut.u_rtc_cfg.cfg_hour == 8'd23) &&
              (dut.u_rtc_cfg.cfg_min == 8'd1), 134);
        check((dut.u_rtc_cfg.cfg_enable == 1'b0) &&
              (dut.u_rtc_cfg.cfg_scene == 2'd2), 135);
        wait_ms(50);
        check(dut.rtc_cfg_save_pending == 1'b0, 136);
        reset_system;
        wait_eeprom_load;
        wait_rtc_valid;
        wait_ms(1);
        check(dut.u_rtc_cfg.cfg_enable == 1'b0, 137);
        check((dut.u_rtc_cfg.cfg_hour == 8'd23) &&
              (dut.u_rtc_cfg.cfg_min == 8'd1), 138);
        check(dut.u_rtc_cfg.cfg_scene == 2'd2, 139);

        // 设置页 # 放弃：有效配置不变
        press_key(4'd11);
        press_key(4'd0);                           // 小时+（影子值）
        press_key(4'd14);                          // # 放弃
        wait_ms(2);
        check(dut.rtc_settings_active == 1'b0, 140);
        check(dut.u_rtc_cfg.cfg_hour == 8'd23, 141);

        // 恢复默认定时配置：使能=1、22:00、睡眠
        press_key(4'd11);
        press_key(4'd8);                           // 7 使能 0->1
        press_key(4'd1);                           // 2 小时 23->22
        press_key(4'd3);                           // A 分钟 1->0
        press_key(4'd9);                           // 8 场景 2->0
        press_key(4'd9);                           // 8 场景 0->1
        check(dut.u_rtc_cfg.edit_enable == 1'b1, 142);
        check(dut.u_rtc_cfg.edit_hour == 8'd22, 143);
        check(dut.u_rtc_cfg.edit_min == 8'd0, 144);
        check(dut.u_rtc_cfg.edit_scene == 2'd1, 145);
        press_key(4'd12);                          // * 保存
        wait_ms(60);
        check((dut.u_rtc_cfg.cfg_enable == 1'b1) &&
              (dut.u_rtc_cfg.cfg_hour == 8'd22) &&
              (dut.u_rtc_cfg.cfg_min == 8'd0) &&
              (dut.u_rtc_cfg.cfg_scene == 2'd1), 146);

        // ==================================================================
        // T18 静音时倒计时照常，预告声音被屏蔽
        // ==================================================================
        if (!dbg_mute) press_key(4'd8);            // 确保静音
        check(dbg_mute == 1'b1, 147);
        beep_before = beep_rise_cnt;
        rtc_set_time(8'h21, 8'h59, 8'h49);
        rtc_poll;
        rtc_set_time(8'h21, 8'h59, 8'h50);
        rtc_poll;
        check(dut.u_rtc_sched.countdown_active == 1'b1, 148);
        check(dbg_screen == 4'd12, 149);
        check(beep_rise_cnt == beep_before, 150);  // 静音屏蔽预告
        press_key(4'd14);                          // # 取消
        rtc_set_time(8'h22, 8'h00, 8'h03);         // 离开取消窗口，次日重新武装
        rtc_poll;
        press_key(4'd8);                           // 取消静音
        check(dbg_mute == 1'b0, 151);

        // ==================================================================
        // T19 RTC 抢占旧场景、清锁；启动后键盘可接管
        // ==================================================================
        press_key(4'd6);                           // 睡眠场景
        wait_ms(10);
        check(dbg_scene_busy == 1'b1, 152);
        check(dbg_lock_status != 4'd0, 153);
        scene_before = scene_req_cnt;
        rtc_set_time(8'h21, 8'h59, 8'h49);
        rtc_poll;
        rtc_set_time(8'h21, 8'h59, 8'h50);
        rtc_poll;
        rtc_set_time(8'h22, 8'h00, 8'h00);
        rtc_poll;
        check(scene_req_cnt > scene_before, 154);
        check(dbg_scene == 2'd1, 155);
        check(dbg_lock_status == 4'd0, 156);
        check(dbg_scene_busy == 1'b1, 157);
        press_key(4'd0);                           // 灯+ 接管
        wait_ms(5);
        check(dbg_scene_busy == 1'b0, 158);
        check(dbg_light_level == 2'd1, 159);
        check(dbg_lock_status[0] == 1'b1, 160);

        // ==================================================================
        // T20 PC 串口授时：T235958\n 写入 RTC 并回读
        // ==================================================================
        uart_send_byte(8'h54);   // 'T'
        uart_send_byte(8'h32);   // 2
        uart_send_byte(8'h33);   // 3
        uart_send_byte(8'h35);   // 5
        uart_send_byte(8'h39);   // 9
        uart_send_byte(8'h35);   // 5
        uart_send_byte(8'h38);   // 8
        uart_send_byte(8'h0A);   // \n
        wait_ms(40);             // 写控制+时分秒+10ms 回读
        check((dut.u_rtc.hour_bcd == 8'h23) &&
              (dut.u_rtc.min_bcd  == 8'h59) &&
              (dut.u_rtc.sec_bcd  == 8'h58), 161);
        check(dut.u_rtc.valid === 1'b1, 162);

        // ==================================================================
        // T21 JTAG/VIO 授时：07:08:09 写入并回读
        // ==================================================================
        vio_set_hour = 8'd7;
        vio_set_min  = 8'd8;
        vio_set_sec  = 8'd9;
        wait_ms(1);
        vio_set_commit = 1'b1;
        wait_ms(2);
        vio_set_commit = 1'b0;
        wait_ms(40);
        check((dut.u_rtc.hour_bcd == 8'h07) &&
              (dut.u_rtc.min_bcd  == 8'h08) &&
              (dut.u_rtc.sec_bcd  == 8'h09), 163);

        if (fails == 0) begin
            $display("SELFCHECK: PASS, checks=%0d, fails=0", checks);
        end else begin
            $display("SELFCHECK: FAIL, checks=%0d, fails=%0d", checks, fails);
        end
        $finish;
    end

    initial begin
        repeat (30000) #1_000_000;   // 30s 超时
        $display("SELFCHECK: FAIL, checks=%0d, fails=%0d, GLOBAL_TIMEOUT", checks, fails);
        $finish;
    end

endmodule
