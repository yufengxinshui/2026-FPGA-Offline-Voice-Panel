`timescale 1ns / 1ps
// ============================================================================
// testbench : tb_cmd_arbiter
// 验证对象 : cmd_arbiter
// 覆盖     : 语音/键盘映射、幂等与边界、10s 手动锁、5s 静默、静音延迟、
//            歧义确认（1~4/*/#/超时/锁拒绝）、场景忙拒绝/抢占、蜂鸣模式、Q08 活动
// 自检     : 末尾输出 SELFCHECK: PASS/FAIL, checks=N, fails=M
// ============================================================================

module tb_cmd_arbiter;

    localparam integer CLK_HZ = 100_000;   // 10us 周期，1ms=100 拍

    reg clk;
    reg rst_n;

    reg         key_event;
    reg  [3:0]  key_id;
    reg         voice_event;
    reg  [7:0]  voice_cmd_id;
    reg         voice_unrecog_event;
    reg         voice_abnormal;

    reg         rtc_scene_req;
    reg  [1:0]  rtc_scene_id;
    reg         rtc_prewarn;
    wire        rtc_scene_accept;

    wire        scene_req;
    wire [1:0]  scene_id;
    wire        scene_force_all;
    wire        scene_preempt;

    wire [1:0]  light_set;
    wire [1:0]  fan_set;
    wire        socket_set;
    wire        mute_set;
    wire [1:0]  current_scene;

    wire        beep_valid;
    wire [1:0]  beep_mode;
    wire [3:0]  ui_msg;
    wire        ui_msg_valid;
    wire        ui_activity;
    wire [7:0]  last_voice_cmd;
    wire [1:0]  manual_kind;

    wire [3:0]  lock_status;
    wire        voice_mode;
    wire        wake_mode;
    wire        window_open;
    wire        voice_off;
    wire        silent_active;
    wire [3:0]  silent_sec;
    wire [2:0]  unrecog_count;
    wire        confirm_pending;
    wire [2:0]  confirm_sel;
    wire        confirm_kind;
    wire [3:0]  reject_reason;
    wire        reject_valid;

    // 场景模型（仅 400ms 后 done；步骤值由系统集成 TB 覆盖）
    reg         scene_busy_r;
    reg         scene_done_r;
    reg         scene_active;
    reg [15:0]  scene_ms;

    wire        scene_busy;
    assign scene_busy = scene_busy_r;

    wire tick_1ms;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    cmd_arbiter #(
        .LOCK_MS       (10000),
        .SILENT_MS     (5000),
        .CONFIRM_MS    (10000),
        .MUTE_DELAY_MS (100)
    ) dut (
        .clk                 (clk),
        .rst_n               (rst_n),
        .tick_1ms            (tick_1ms),
        .voice_event         (voice_event),
        .voice_cmd_id        (voice_cmd_id),
        .voice_unrecog_event (voice_unrecog_event),
        .voice_abnormal      (voice_abnormal),
        .key_event           (key_event),
        .key_id              (key_id),
        .scene_busy          (scene_busy),
        .scene_done          (scene_done_r),
        .scene_step_valid    (1'b0),
        .scene_step_obj      (2'd0),
        .scene_step_val      (2'd0),
        .scene_req           (scene_req),
        .scene_id            (scene_id),
        .scene_force_all     (scene_force_all),
        .scene_preempt       (scene_preempt),
        .rtc_scene_req       (rtc_scene_req),
        .rtc_scene_id        (rtc_scene_id),
        .rtc_prewarn         (rtc_prewarn),
        .rtc_scene_accept    (rtc_scene_accept),
        .preset_valid        (1'b0),
        .preset_scene        (2'd0),
        .preset_light        (2'd0),
        .preset_fan          (2'd0),
        .preset_socket       (1'b0),
        .preset_mute         (1'b0),
        .preset_wake         (1'b0),
        .preset_voice_mode   (1'b0),
        .light_set           (light_set),
        .fan_set             (fan_set),
        .socket_set          (socket_set),
        .mute_set            (mute_set),
        .current_scene       (current_scene),
        .beep_valid          (beep_valid),
        .beep_mode           (beep_mode),
        .ui_msg              (ui_msg),
        .ui_msg_valid        (ui_msg_valid),
        .ui_activity         (ui_activity),
        .last_voice_cmd      (last_voice_cmd),
        .manual_kind         (manual_kind),
        .lock_status         (lock_status),
        .voice_mode          (voice_mode),
        .wake_mode           (wake_mode),
        .window_open         (window_open),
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

    // ---------------- 监视 ----------------
    integer checks;
    integer fails;
    integer beep_cnt;
    integer beep1_cnt;
    integer beep2_cnt;
    integer reject_cnt;
    integer ui_cnt;
    integer act_cnt;
    integer preempt_cnt;
    integer scene_req_cnt;
    integer rtc_accept_cnt;
    integer rtc_wait_cycles;
    reg [1:0]  last_beep_mode;
    reg [3:0]  last_reject;
    reg [3:0]  last_msg;
    reg [1:0]  last_scene_req_id;
    reg        last_scene_force;

    initial begin
        checks = 0;
        fails  = 0;
        beep_cnt = 0;
        beep1_cnt = 0;
        beep2_cnt = 0;
        reject_cnt = 0;
        ui_cnt = 0;
        act_cnt = 0;
        preempt_cnt = 0;
        scene_req_cnt = 0;
        rtc_accept_cnt = 0;
        rtc_wait_cycles = 0;
        last_beep_mode = 2'd0;
        last_reject = 4'd0;
        last_msg = 4'd0;
        last_scene_req_id = 2'd0;
        last_scene_force = 1'b0;
    end

    always @(negedge clk) begin
        if (beep_valid) begin
            beep_cnt = beep_cnt + 1;
            last_beep_mode = beep_mode;
            if (beep_mode == 2'd1) beep1_cnt = beep1_cnt + 1;
            if (beep_mode == 2'd2) beep2_cnt = beep2_cnt + 1;
        end
        if (reject_valid) begin
            reject_cnt = reject_cnt + 1;
            last_reject = reject_reason;
        end
        if (ui_msg_valid) begin
            ui_cnt = ui_cnt + 1;
            last_msg = ui_msg;
        end
        if (ui_activity) begin
            act_cnt = act_cnt + 1;
        end
        if (scene_preempt) begin
            preempt_cnt = preempt_cnt + 1;
        end
        if (scene_req) begin
            scene_req_cnt = scene_req_cnt + 1;
            last_scene_req_id = scene_id;
            last_scene_force = scene_force_all;
        end
        if (rtc_scene_accept) begin
            rtc_accept_cnt = rtc_accept_cnt + 1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scene_busy_r <= 1'b0;
            scene_done_r <= 1'b0;
            scene_active <= 1'b0;
            scene_ms     <= 16'd0;
        end else begin
            scene_done_r <= 1'b0;
            if (scene_req) begin
                scene_busy_r <= 1'b1;
                scene_active <= 1'b1;
                scene_ms     <= 16'd0;
            end else if (scene_preempt) begin
                scene_busy_r <= 1'b0;
                scene_active <= 1'b0;
            end else if (scene_active && tick_1ms) begin
                if (scene_ms >= 16'd399) begin
                    scene_busy_r <= 1'b0;
                    scene_active <= 1'b0;
                    scene_done_r <= 1'b1;
                end else begin
                    scene_ms <= scene_ms + 16'd1;
                end
            end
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

    task pulse_key;
        input [3:0] id;
        begin
            @(negedge clk);
            key_event = 1'b1;
            key_id    = id;
            @(negedge clk);
            key_event = 1'b0;
            @(negedge clk);
            @(negedge clk);
        end
    endtask

    task pulse_voice;
        input [7:0] id;
        begin
            @(negedge clk);
            voice_event  = 1'b1;
            voice_cmd_id = id;
            @(negedge clk);
            voice_event  = 1'b0;
            @(negedge clk);
            @(negedge clk);
        end
    endtask

    task pulse_unrecog;
        begin
            @(negedge clk);
            voice_unrecog_event = 1'b1;
            @(negedge clk);
            voice_unrecog_event = 1'b0;
            @(negedge clk);
            @(negedge clk);
        end
    endtask

    task pulse_abnormal;
        begin
            @(negedge clk);
            voice_abnormal = 1'b1;
            @(negedge clk);
            voice_abnormal = 1'b0;
            @(negedge clk);
            @(negedge clk);
        end
    endtask

    task do_reset;
        begin
            @(negedge clk);
            rst_n = 1'b0;
            key_event = 1'b0;
            key_id = 4'd0;
            voice_event = 1'b0;
            voice_cmd_id = 8'd0;
            voice_unrecog_event = 1'b0;
            voice_abnormal = 1'b0;
            rtc_scene_req = 1'b0;
            rtc_scene_id = 2'd0;
            rtc_prewarn = 1'b0;
            repeat (10) @(negedge clk);
            rst_n = 1'b1;
            wait_ms(2);
            // 后续 T15~T29 沿用历史提示语义，切到灵敏模式执行原回归；
            // 降噪指令模式的新门控由 T6b 单独覆盖。
            pulse_key(4'd9);
            beep_cnt = 0;
            beep1_cnt = 0;
            beep2_cnt = 0;
            reject_cnt = 0;
            ui_cnt = 0;
            act_cnt = 0;
            preempt_cnt = 0;
            scene_req_cnt = 0;
            rtc_accept_cnt = 0;
            last_beep_mode = 2'd0;
            last_reject = 4'd0;
            last_msg = 4'd0;
            last_scene_req_id = 2'd0;
            last_scene_force = 1'b0;
        end
    endtask

    task rtc_start;
        input [1:0] id;
        integer w;
        begin
            @(negedge clk);
            rtc_scene_id = id;
            rtc_scene_req = 1'b1;
            w = 0;
            while (!rtc_scene_accept && (w < 16)) begin
                @(negedge clk);
                w = w + 1;
            end
            rtc_wait_cycles = w;
            @(negedge clk);
            rtc_scene_req = 1'b0;
            @(negedge clk);
        end
    endtask

    task rtc_with_key;
        input [1:0] id;
        input [3:0] kid;
        integer w;
        begin
            @(negedge clk);
            rtc_scene_id = id;
            rtc_scene_req = 1'b1;
            key_event = 1'b1;
            key_id = kid;
            w = 0;
            while (!rtc_scene_accept && (w < 16)) begin
                @(negedge clk);
                w = w + 1;
            end
            rtc_wait_cycles = w;
            key_event = 1'b0;   // 立即撤销，避免下一拍被键盘分支执行
            @(negedge clk);
            rtc_scene_req = 1'b0;
            @(negedge clk);
        end
    endtask

    task rtc_with_voice;
        input [1:0] id;
        input [7:0] vid;
        integer w;
        begin
            @(negedge clk);
            rtc_scene_id = id;
            rtc_scene_req = 1'b1;
            voice_event = 1'b1;
            voice_cmd_id = vid;
            w = 0;
            while (!rtc_scene_accept && (w < 16)) begin
                @(negedge clk);
                w = w + 1;
            end
            rtc_wait_cycles = w;
            voice_event = 1'b0;   // 立即撤销，避免下一拍被语音分支执行
            @(negedge clk);
            rtc_scene_req = 1'b0;
            @(negedge clk);
        end
    endtask

    task pulse_prewarn;
        begin
            @(negedge clk);
            rtc_prewarn = 1'b1;
            @(negedge clk);
            rtc_prewarn = 1'b0;
            @(negedge clk);
        end
    endtask

    initial clk = 1'b0;
    always #5000 clk = ~clk;   // 100kHz

    initial begin
        rst_n = 1'b0;
        key_event = 1'b0;
        key_id = 4'd0;
        voice_event = 1'b0;
        voice_cmd_id = 8'd0;
        voice_unrecog_event = 1'b0;
        voice_abnormal = 1'b0;
        rtc_scene_req = 1'b0;
        rtc_scene_id  = 2'd0;
        rtc_prewarn   = 1'b0;

        repeat (10) @(negedge clk);
        rst_n = 1'b1;
        wait_ms(2);

        // ------------------------------------------------------------------
        // T1 复位默认态
        // ------------------------------------------------------------------
        check(light_set == 2'd0, 1);
        check(fan_set == 2'd0, 2);
        check(socket_set == 1'b0, 3);
        check(mute_set == 1'b0, 4);
        check(lock_status == 4'd0, 5);
        check(silent_active == 1'b0, 6);
        check(confirm_pending == 1'b0, 7);
        check(beep_cnt == 0, 8);

        // ------------------------------------------------------------------
        // T2 语音直接命令 + 幂等/边界
        // ------------------------------------------------------------------
        pulse_voice(8'h01);
        check(light_set == 2'd1, 9);
        check(beep_cnt == 1, 10);
        check(last_beep_mode == 2'd1, 11);
        check(last_voice_cmd == 8'h01, 12);
        check(last_msg == 4'd2, 13);          // 设备结果页
        check(manual_kind == 2'd0, 240);      // 灯
        check(act_cnt >= 1, 14);
        check(lock_status == 4'd0, 15);

        pulse_voice(8'h01);
        check(light_set == 2'd1, 16);
        check(beep_cnt == 2, 17);

        pulse_voice(8'h03);
        check(light_set == 2'd2, 18);
        pulse_voice(8'h03);
        check(light_set == 2'd2, 19);        // 已最亮边界
        pulse_voice(8'h04);
        check(light_set == 2'd1, 20);
        pulse_voice(8'h02);
        check(light_set == 2'd0, 21);

        // ------------------------------------------------------------------
        // T3 键盘手动锁 10s
        // ------------------------------------------------------------------
        pulse_key(4'd0);                     // 灯+
        check(light_set == 2'd1, 22);
        check(lock_status[0] == 1'b1, 23);
        wait_ms(9900);
        check(lock_status[0] == 1'b1, 24);
        begin : lock_reject_light
            integer b0;
            b0 = beep_cnt;
            last_msg = 4'd0;                 // 只观察撞锁产生的消息
            pulse_voice(8'h02);              // 语音关灯 -> 锁拒绝
            check(light_set == 2'd1, 25);
            check(reject_cnt >= 1 && last_reject == 4'h6, 26);
            check(beep_cnt == b0, 27);       // 撞锁不蜂鸣
        end
        check(last_msg == 4'd12, 241);       // 手动锁提示页
        check(last_msg != 4'd2, 242);        // 不得为设备结果页
        check(manual_kind == 2'd0, 243);
        wait_ms(200);
        check(lock_status[0] == 1'b0, 28);
        pulse_voice(8'h02);
        check(light_set == 2'd0, 29);
        check(last_msg == 4'd2, 244);        // 锁到期恢复设备结果页
        check(last_beep_mode == 2'd1, 245);

        // ------------------------------------------------------------------
        // T4 风扇/插座
        // ------------------------------------------------------------------
        pulse_voice(8'h05);
        check(fan_set == 2'd1, 30);
        check(last_msg == 4'd2, 246);
        check(manual_kind == 2'd1, 247);
        pulse_voice(8'h07);
        check(fan_set == 2'd2, 31);
        pulse_voice(8'h07);
        check(fan_set == 2'd2, 32);          // 已最高边界
        pulse_voice(8'h08);
        check(fan_set == 2'd1, 33);
        pulse_voice(8'h06);
        check(fan_set == 2'd0, 34);
        pulse_voice(8'h08);
        check(fan_set == 2'd0, 35);          // 已停边界
        pulse_voice(8'h09);
        check(socket_set == 1'b1, 36);
        check(last_msg == 4'd2, 248);
        check(manual_kind == 2'd2, 249);
        pulse_voice(8'h0A);
        check(socket_set == 1'b0, 37);

        // ------------------------------------------------------------------
        // T5 静音：先鸣后置位
        // ------------------------------------------------------------------
        pulse_voice(8'h0E);
        check(mute_set == 1'b0, 38);
        check(last_beep_mode == 2'd1, 39);
        wait_ms(50);
        check(mute_set == 1'b0, 40);
        wait_ms(60);
        check(mute_set == 1'b1, 41);
        check(last_msg == 4'd2, 250);
        check(manual_kind == 2'd3, 251);
        pulse_voice(8'h0F);
        check(mute_set == 1'b0, 42);
        check(last_beep_mode == 2'd1, 43);
        check(last_msg == 4'd2, 252);
        check(manual_kind == 2'd3, 253);

        // ------------------------------------------------------------------
        // T6 灵敏模式连续 3 次无法识别 -> 静默 5s（赛题要求）
        // ------------------------------------------------------------------
        pulse_key(4'd9);                     // 降噪 -> 灵敏
        check(voice_mode == 1'b0, 204);
        pulse_unrecog;
        check(unrecog_count == 3'd1, 44);
        check(silent_active == 1'b0, 45);
        // 2s 窗口内的第二条必须被丢弃：不计数、不双鸣、不进静默
        begin : unrec_gap_gate
            integer beep_before;
            beep_before = beep_cnt;
            pulse_unrecog;
            check(unrecog_count == 3'd1, 520);
            check(silent_active == 1'b0, 521);
            check(beep_cnt == beep_before, 522);
        end
        wait_ms(2000);
        pulse_unrecog;
        check(unrecog_count == 3'd2, 46);
        wait_ms(2000);
        begin : third_direct_silent
            integer ui_before;
            ui_before = ui_cnt;
            pulse_unrecog;
            check(silent_active == 1'b1, 47);
            check(ui_cnt == ui_before, 523);   // 第3次不再弹「无法识别」
        end
        check(silent_sec == 4'd5, 48);
        check(last_beep_mode == 2'd2, 49);
        begin : silent_voice
            integer beep_before;
            beep_before = beep_cnt;
            pulse_voice(8'h01);
            check(light_set == 2'd0, 50);          // 语音被忽略
            check(beep_cnt == beep_before, 51);    // 无蜂鸣
            check(reject_cnt >= 1 && last_reject == 4'h4, 52);
        end
        pulse_key(4'd0);                     // 键盘照常
        check(light_set == 2'd1, 53);
        check(lock_status[0] == 1'b1, 54);
        wait_ms(4900);
        check(silent_active == 1'b1, 55);
        wait_ms(200);
        check(silent_active == 1'b0, 56);
        check(silent_sec == 3'd0, 57);

        // 等灯锁过期，避免影响后续
        wait_ms(10100);
        check(lock_status[0] == 1'b0, 58);
        pulse_key(4'd9);                     // 灵敏 -> 降噪
        check(voice_mode == 1'b1, 205);

        // ------------------------------------------------------------------
        // T6b 降噪指令模式：本地无法识别/单独数字/空闲取消静默
        // ------------------------------------------------------------------
        begin : noise_gate
            integer beep_before;
            integer ui_before;
            integer light_before;
            reg [7:0] lv_before;
            beep_before = beep_cnt;
            ui_before   = ui_cnt;

            pulse_unrecog;
            check(unrecog_count == 3'd0, 400);
            check(silent_active == 1'b0, 401);
            check(beep_cnt == beep_before, 402);
            check(ui_cnt == ui_before, 403);

            pulse_voice(8'h21);              // 单独“一档”
            check(unrecog_count == 3'd0, 404);
            check(beep_cnt == beep_before, 405);
            check(ui_cnt == ui_before, 406);

            lv_before = last_voice_cmd;
            pulse_voice(8'h13);              // 空闲“取消”：完全静默且不更新回显
            check(beep_cnt == beep_before, 407);
            check(ui_cnt == ui_before, 408);
            check(last_voice_cmd == lv_before, 620);

            pulse_voice(8'h12);              // 空闲“确认”：无候选，完全静默
            check(confirm_pending == 1'b0, 621);
            check(beep_cnt == beep_before, 622);
            check(ui_cnt == ui_before, 623);
            check(last_voice_cmd == lv_before, 624);

            beep_before  = beep_cnt;
            ui_before    = ui_cnt;
            light_before = light_set;
            pulse_voice(8'h15);              // 进入复合等待：仅单鸣，不弹窗
            check(beep_cnt == beep_before + 1, 409);
            check(ui_cnt == ui_before, 417);

            beep_before  = beep_cnt;
            ui_before    = ui_cnt;
            light_before = light_set;
            pulse_voice(8'h01);              // 等待期插入其他语音：静默取消
            check(light_set == light_before, 411);
            check(beep_cnt == beep_before, 412);
            check(ui_cnt == ui_before, 413);

            pulse_voice(8'h15);              // 再次进入复合等待
            check(beep_cnt == beep_before + 1, 418);
            beep_before  = beep_cnt;
            ui_before    = ui_cnt;
            light_before = light_set;
            pulse_voice(8'h13);              // 等待期「取消操作」：完全静默，不退出等待
            check(beep_cnt == beep_before, 415);
            check(ui_cnt == ui_before, 416);
            pulse_voice(8'h21);              // 等待仍有效：一档应执行
            check(beep_cnt == beep_before + 1, 419);
            check(ui_cnt == ui_before + 1, 420);
            check(fan_set == 2'd1, 421);
        end

        // ------------------------------------------------------------------
        // T6c 降噪唤醒窗口内：无法识别/取消/确认/单独数字均静默
        // ------------------------------------------------------------------
        begin : wake_window_gate
            integer beep_before;
            integer ui_before;
            reg [7:0] lv_before;
            pulse_key(4'd10);                 // 唤醒增强 0->1
            check(wake_mode == 1'b1, 625);
            wait_ms(1300);                    // 等键盘唤醒键的语音屏蔽结束
            pulse_voice(8'h14);               // 唤醒词，打开 10s 窗口
            check(wake_mode == 1'b1, 626);

            beep_before = beep_cnt;
            ui_before   = ui_cnt;
            lv_before   = last_voice_cmd;

            pulse_unrecog;
            check(beep_cnt == beep_before, 627);
            check(ui_cnt == ui_before, 628);
            check(unrecog_count == 3'd0, 629);
            check(silent_active == 1'b0, 630);

            pulse_voice(8'h13);               // 空闲取消
            check(beep_cnt == beep_before, 631);
            check(ui_cnt == ui_before, 632);
            check(last_voice_cmd == lv_before, 633);

            pulse_voice(8'h12);               // 空闲确认
            check(beep_cnt == beep_before, 634);
            check(ui_cnt == ui_before, 635);
            check(last_voice_cmd == lv_before, 636);

            pulse_voice(8'h21);               // 单独数字
            check(beep_cnt == beep_before, 637);
            check(ui_cnt == ui_before, 638);
            check(unrecog_count == 3'd0, 639);

            // 唤醒待命页 # 退出：关窗 + 单鸣 + 「已取消」页
            pulse_voice(8'h14);               // 确保窗口打开
            check(window_open == 1'b1, 641);
            beep_before = beep_cnt;
            ui_before   = ui_cnt;
            pulse_key(4'd14);                 // #
            check(window_open == 1'b0, 642);
            check(beep_cnt == beep_before + 1, 643);
            check(last_beep_mode == 2'd1, 644);
            check(ui_cnt == ui_before + 1, 645);
            check(last_msg == 4'd9, 646);     // 已取消页

            pulse_key(4'd10);                 // 唤醒增强 1->0
            check(wake_mode == 1'b0, 640);
            wait_ms(1300);
        end

        // ------------------------------------------------------------------
        // T7 歧义确认：选择/确认/取消/超时
        // ------------------------------------------------------------------
        pulse_voice(8'h11);                  // 打开（未指明对象）
        check(confirm_pending == 1'b1, 59);
        check(confirm_kind == 1'b1, 60);
        check(last_beep_mode == 2'd1, 61);
        pulse_key(4'd0);                     // 物理 1 -> 候选 1
        check(confirm_sel == 3'd1, 200);
        pulse_key(4'd2);                     // 物理 3 -> 候选 3
        check(confirm_sel == 3'd3, 201);
        pulse_key(4'd4);                     // 物理 4 -> 候选 4
        check(confirm_sel == 3'd4, 202);
        pulse_key(4'd1);                     // 物理 2 -> 候选 2 风扇
        check(confirm_sel == 3'd2, 62);
        check(last_beep_mode == 2'd1, 63);
        pulse_key(4'd12);                    // * 确认
        check(confirm_pending == 1'b0, 64);
        check(fan_set == 2'd1, 65);
        check(last_beep_mode == 2'd1, 66);

        pulse_voice(8'h10);                  // 关闭（未指明对象）
        check(confirm_pending == 1'b1, 67);
        check(confirm_kind == 1'b0, 68);
        pulse_key(4'd1);
        pulse_key(4'd12);
        check(fan_set == 2'd0, 69);

        pulse_voice(8'h10);
        pulse_key(4'd14);                    // # 取消
        check(confirm_pending == 1'b0, 70);
        check(last_beep_mode == 2'd1, 71);
        check(last_msg == 4'd9, 72);         // CANCEL

        pulse_voice(8'h10);
        check(confirm_pending == 1'b1, 73);
        wait_ms(9900);
        check(confirm_pending == 1'b1, 74);
        wait_ms(200);
        check(confirm_pending == 1'b0, 75);
        check(last_beep_mode == 2'd1, 76);

        // ------------------------------------------------------------------
        // T7b r17.13 语音数字词：仅确认页内有效
        // ------------------------------------------------------------------
        pulse_voice(8'h01);                  // 灯亮，准备可观测的关闭对象
        check(light_set == 2'd1, 650);
        pulse_voice(8'h10);                  // 关闭 -> 确认页
        check(confirm_pending == 1'b1, 651);
        pulse_voice(8'h31);                  // 一号 -> 候选1 灯
        check(confirm_sel == 3'd1, 652);
        pulse_voice(8'h33);                  // 三号 -> 候选3 插座
        check(confirm_sel == 3'd3, 653);
        pulse_voice(8'h34);                  // 四号 -> 候选4 全部
        check(confirm_sel == 3'd4, 654);
        pulse_voice(8'h32);                  // 二号 -> 候选2 风扇
        check(confirm_sel == 3'd2, 655);
        check(last_beep_mode == 2'd1, 656);
        pulse_voice(8'h12);                  // 语音确认
        check(confirm_pending == 1'b0, 657);
        check(fan_set == 2'd0, 658);         // 关闭候选2：风扇关
        check(light_set == 2'd1, 659);       // 未选灯，保持亮

        // 非确认页数字词完全静默：不动作/不鸣叫/不提示/不累计无法识别
        begin : num_isolated
            integer b0;
            integer u0;
            b0 = beep_cnt;
            u0 = ui_cnt;
            pulse_voice(8'h31);
            check(beep_cnt == b0, 660);
            check(ui_cnt == u0, 661);
            check(unrecog_count == 3'd0, 662);
            check(light_set == 2'd1, 663);
        end

        // 两段式等待中数字词不得取消等待（0x31 与 0x21/0x22 语义隔离）
        pulse_voice(8'h15);                  // 风扇设为 -> 进入等待
        wait_ms(10);
        pulse_voice(8'h31);                  // 一号（非确认页）-> 静默，等待保持
        wait_ms(10);
        pulse_voice(8'h21);                  // 一档 -> 若等待被 0x31 错误取消则无动作
        check(fan_set == 2'd1, 664);
        pulse_voice(8'h06);                  // 关风扇，恢复后续基线
        check(fan_set == 2'd0, 665);
        pulse_voice(8'h02);                  // 恢复灯关，保持后续用例基线
        check(light_set == 2'd0, 666);

        // ------------------------------------------------------------------
        // T8 确认候选被手动锁拒绝
        // ------------------------------------------------------------------
        pulse_key(4'd2);                     // 3 = 风扇加速：0→1
        check(fan_set == 2'd1, 77);
        pulse_key(4'd2);                     // 3 = 风扇加速：1→2
        check(fan_set == 2'd2, 203);
        check(lock_status[1] == 1'b1, 78);
        pulse_voice(8'h10);
        pulse_key(4'd1);                     // 候选 2 = 风扇（选择单鸣）
        begin : confirm_lock_beep
            integer b0;
            b0 = beep_cnt;
            last_msg = 4'd0;
            pulse_key(4'd12);                // * 确认 -> 全撞锁
            check(fan_set == 2'd2, 79);      // 被锁 -> 不执行
            check(confirm_pending == 1'b0, 80);
            check(beep_cnt == b0, 81);       // 撞锁不蜂鸣
        end
        check(last_reject == 4'h6, 82);
        check(last_msg == 4'd12, 254);
        wait_ms(10100);
        check(lock_status[1] == 1'b0, 83);

        // ------------------------------------------------------------------
        // T9 场景：忙拒绝 / 直接命令抢占 / 完成后静音
        // ------------------------------------------------------------------
        pulse_voice(8'h0C);                  // 睡眠
        check(scene_req_cnt >= 1, 84);
        check(last_scene_req_id == 2'd1, 85);
        check(last_scene_force == 1'b0, 86);
        check(scene_busy == 1'b1, 87);
        pulse_voice(8'h0B);                  // 场景忙 -> 拒绝
        check(last_reject == 4'h7, 88);
        check(last_beep_mode == 2'd2, 89);
        begin : preempt_check
            integer p_before;
            p_before = preempt_cnt;
            pulse_voice(8'h01);              // 直接命令抢占
            check(preempt_cnt > p_before, 90);
            check(light_set == 2'd1, 91);
        end
        wait_ms(10);
        check(scene_busy == 1'b0, 92);

        // 重新启动睡眠场景，等待完成 + 静音延迟
        pulse_voice(8'h0C);
        check(scene_busy == 1'b1, 93);
        wait_ms(405);
        check(scene_busy == 1'b0, 94);
        check(last_beep_mode == 2'd1, 95);
        wait_ms(120);
        check(mute_set == 1'b1, 96);         // 场景静音生效

        // ------------------------------------------------------------------
        // T10 键盘场景：手动优先、刷新四锁
        // ------------------------------------------------------------------
        pulse_key(4'd6);                     // 睡眠场景
        check(scene_req_cnt >= 1, 97);
        check(last_scene_req_id == 2'd1, 98);
        check(last_scene_force == 1'b1, 99);
        check(lock_status == 4'b1111, 100);
        wait_ms(520);
        check(mute_set == 1'b1, 101);

        // 语音场景在三设备全锁时：手动锁提示页 + 不蜂鸣
        begin : scene_all_locked
            integer b0;
            b0 = beep_cnt;
            last_msg = 4'd0;
            pulse_voice(8'h0C);
            check(last_msg == 4'd12, 255);
            check(beep_cnt == b0, 256);
        end

        pulse_key(4'd5);                     // 普通场景
        check(last_scene_req_id == 2'd0, 102);
        check(last_scene_force == 1'b1, 103);
        wait_ms(520);
        check(mute_set == 1'b0, 104);        // 普通场景取消静音

        // ------------------------------------------------------------------
        // T11 键盘直接命令抢占场景
        // ------------------------------------------------------------------
        pulse_key(4'd6);                     // 再进睡眠
        begin : key_preempt
            integer p_before2;
            p_before2 = preempt_cnt;
            pulse_key(4'd0);                 // 灯+
            check(preempt_cnt > p_before2, 105);
            check(light_set == 2'd2, 106);   // 普通场景后灯=中，再 +1 -> 亮
            check(lock_status[0] == 1'b1, 107);
        end
        wait_ms(10);
        check(scene_busy == 1'b0, 108);

        // ------------------------------------------------------------------
        // T12 活动计数：无法识别不刷新、键盘/语音刷新
        // ------------------------------------------------------------------
        begin : activity_scope
            integer a0;
            a0 = act_cnt;
            pulse_unrecog;
            check(act_cnt == a0, 109);
            pulse_voice(8'h02);
            check(act_cnt > a0, 110);
        end

        // ------------------------------------------------------------------
        // T13 语音模态键位：上电默认降噪 / 8 切换 / 0 保存提示（r17.17）
        // ------------------------------------------------------------------
        check(voice_mode == 1'b1, 111);      // 上电默认降噪
        pulse_key(4'd9);                     // 物理 8 -> 灵敏
        check(voice_mode == 1'b0, 112);
        check(last_beep_mode == 2'd1, 113);
        pulse_key(4'd9);                     // 物理 8 -> 降噪
        check(voice_mode == 1'b1, 114);
        pulse_key(4'd13);                    // 物理 0 -> 保存提示（MSG_SNAP=13）
        check(last_msg == 4'd13, 115);

        // ------------------------------------------------------------------
        // T14 9 关唤醒单短鸣 -> 1.2s 语音屏蔽，窗口结束后恢复
        // ------------------------------------------------------------------
        pulse_key(4'd10);                    // 唤醒 0->1（单短鸣）
        check(wake_mode == 1'b1, 116);
        pulse_key(4'd10);                    // 唤醒 1->0（单短鸣，开屏蔽窗口）
        check(wake_mode == 1'b0, 117);
        pulse_voice(8'h10);                  // 窗口内：歧义命令应被丢弃，不进入确认态
        check(confirm_pending == 1'b0, 118);
        wait_ms(1300);
        pulse_voice(8'h10);                  // 窗口结束：正常进入确认态
        check(confirm_pending == 1'b1, 119);

        // ==================================================================
        // T15 RTC 基本到点：强制场景、一次接收、场景完成静音
        // ==================================================================
        do_reset;
        check((light_set == 2'd0) && (fan_set == 2'd0) &&
              (socket_set == 1'b0) && (mute_set == 1'b0), 300);
        check((rtc_accept_cnt == 0) && (scene_req_cnt == 0), 301);
        rtc_start(2'd1);
        check(rtc_wait_cycles <= 3, 302);
        check(rtc_accept_cnt == 1, 303);
        check(scene_req_cnt == 1, 304);
        check(last_scene_req_id == 2'd1, 305);
        check(last_scene_force == 1'b1, 306);
        check(current_scene == 2'd1, 307);
        check(lock_status == 4'd0, 308);
        check(last_voice_cmd == 8'd0, 309);
        check(act_cnt == 0, 310);
        check(scene_busy == 1'b1, 311);
        wait_ms(405);
        check(scene_busy == 1'b0, 312);
        check(last_beep_mode == 2'd1, 313);
        wait_ms(120);
        check(mute_set == 1'b1, 314);

        // ==================================================================
        // T16 旧场景忙：取消剩余步骤并重启 RTC 场景
        // ==================================================================
        do_reset;
        pulse_key(4'd6);
        check(scene_busy == 1'b1, 315);
        wait_ms(10);
        begin : rtc_preempt_scope
            integer p0;
            p0 = preempt_cnt;
            rtc_start(2'd2);
            check(preempt_cnt > p0, 316);
        end
        check(scene_req_cnt == 2, 317);
        check(last_scene_req_id == 2'd2, 318);
        check(last_scene_force == 1'b1, 319);
        check(current_scene == 2'd2, 320);
        wait_ms(405);
        check(scene_busy == 1'b0, 321);
        check(last_beep_mode == 2'd1, 322);
        wait_ms(120);
        check(mute_set == 1'b1, 323);

        // ==================================================================
        // T17 歧义确认待处理：退出确认、不执行候选、启动 RTC
        // ==================================================================
        do_reset;
        pulse_voice(8'h10);
        check(confirm_pending == 1'b1, 324);
        begin : rtc_confirm_scope
            reg [1:0] l0, f0;
            reg       s0;
            l0 = light_set;
            f0 = fan_set;
            s0 = socket_set;
            rtc_start(2'd1);
            check(confirm_pending == 1'b0, 325);
            check((light_set == l0) && (fan_set == f0) && (socket_set == s0), 326);
        end
        check(last_scene_req_id == 2'd1, 327);
        check(last_scene_force == 1'b1, 328);
        wait_ms(405);
        check(scene_busy == 1'b0, 329);

        // ==================================================================
        // T18 部分/全部手动锁：RTC 忽略并清除
        // ==================================================================
        do_reset;
        pulse_key(4'd0);
        check(lock_status[0] == 1'b1, 330);
        rtc_start(2'd1);
        check(lock_status == 4'd0, 331);
        wait_ms(405);

        do_reset;
        pulse_key(4'd0);
        pulse_key(4'd2);
        pulse_key(4'd4);
        pulse_key(4'd8);
        check(lock_status == 4'b1111, 332);
        rtc_start(2'd2);
        check(lock_status == 4'd0, 333);
        check(last_scene_force == 1'b1, 334);
        wait_ms(405);

        // ==================================================================
        // T19 语音静默期不阻止 RTC
        // ==================================================================
        do_reset;
        pulse_unrecog;
        wait_ms(2000);
        pulse_unrecog;
        wait_ms(2000);
        pulse_unrecog;
        check(silent_active == 1'b1, 335);
        rtc_start(2'd2);
        check(scene_req_cnt == 1, 336);
        check(last_scene_req_id == 2'd2, 337);
        check(silent_active == 1'b1, 338);
        wait_ms(405);
        check(scene_busy == 1'b0, 339);

        // ==================================================================
        // T20 RTC 与键盘同拍：RTC 优先，请求不丢
        // ==================================================================
        do_reset;
        begin : rtc_key_scope
            reg [1:0] l0;
            l0 = light_set;
            rtc_with_key(2'd1, 4'd0);
            check(rtc_accept_cnt == 1, 340);
            check(rtc_wait_cycles <= 3, 341);
            check(scene_req_cnt == 1, 342);
            check(last_scene_req_id == 2'd1, 343);
            check(light_set == l0, 344);
            check(lock_status[0] == 1'b0, 345);
        end
        wait_ms(405);

        // ==================================================================
        // T21 RTC 与语音同拍：RTC 优先，语音不覆盖
        // ==================================================================
        do_reset;
        begin : rtc_voice_scope
            reg [1:0] f0;
            f0 = fan_set;
            rtc_with_voice(2'd2, 8'h05);
            check(rtc_accept_cnt == 1, 346);
            check(rtc_wait_cycles <= 3, 347);
            check(scene_req_cnt == 1, 348);
            check(last_scene_req_id == 2'd2, 349);
            check(fan_set == f0, 350);
            check(last_voice_cmd == 8'd0, 351);
        end
        wait_ms(405);

        // ==================================================================
        // T22 保持型请求：长保持只接收一次
        // ==================================================================
        do_reset;
        begin : rtc_hold_scope
            integer w;
            @(negedge clk);
            rtc_scene_id = 2'd1;
            rtc_scene_req = 1'b1;
            w = 0;
            while (!rtc_scene_accept && (w < 16)) begin
                @(negedge clk);
                w = w + 1;
            end
            rtc_wait_cycles = w;
            repeat (9) @(negedge clk);
            check(rtc_accept_cnt == 1, 352);
            check(rtc_wait_cycles <= 3, 353);
            rtc_scene_req = 1'b0;
            @(negedge clk);
        end
        wait_ms(405);

        // ==================================================================
        // T23 RTC 场景启动后键盘直接命令抢占，语音恢复
        // ==================================================================
        do_reset;
        rtc_start(2'd1);
        wait_ms(10);
        check(scene_busy == 1'b1, 354);
        begin : rtc_kbd_preempt
            integer p0;
            p0 = preempt_cnt;
            pulse_key(4'd0);
            check(preempt_cnt > p0, 355);
            check(light_set == 2'd1, 356);
            check(lock_status[0] == 1'b1, 357);
        end
        wait_ms(10);
        check(scene_busy == 1'b0, 358);
        pulse_voice(8'h05);
        check(fan_set == 2'd1, 359);

        // ==================================================================
        // T24 RTC 场景启动后键盘场景命令抢占
        // ==================================================================
        do_reset;
        rtc_start(2'd1);
        wait_ms(10);
        pulse_key(4'd5);
        check(last_scene_req_id == 2'd0, 360);
        check(last_scene_force == 1'b1, 361);
        check(lock_status == 4'b1111, 362);
        check(current_scene == 2'd0, 363);
        wait_ms(405);
        check(mute_set == 1'b0, 364);

        // ==================================================================
        // T25 RTC 场景期间残留语音被忽略
        // ==================================================================
        do_reset;
        rtc_start(2'd2);
        wait_ms(10);
        begin : rtc_voice_block
            reg [1:0] l0, f0;
            reg       s0;
            integer   b0;
            reg [7:0] lv0;
            l0 = light_set;
            f0 = fan_set;
            s0 = socket_set;
            b0 = beep_cnt;
            lv0 = last_voice_cmd;
            pulse_voice(8'h01);
            check((light_set == l0) && (fan_set == f0) && (socket_set == s0), 365);
            check(beep_cnt == b0, 366);
            check(last_voice_cmd == lv0, 367);
            check(confirm_pending == 1'b0, 368);
        end
        wait_ms(405);

        // ==================================================================
        // T26 RTC 预告只退出旧确认态，不执行候选、不启动场景
        // ==================================================================
        do_reset;
        pulse_voice(8'h10);
        check(confirm_pending == 1'b1, 369);
        begin : rtc_prewarn_scope
            reg [1:0] l0, f0;
            reg       s0;
            integer   b0, u0;
            reg [3:0] m0;
            l0 = light_set;
            f0 = fan_set;
            s0 = socket_set;
            b0 = beep_cnt;
            u0 = ui_cnt;
            m0 = last_msg;
            pulse_prewarn;
            check(confirm_pending == 1'b0, 370);
            check(scene_req_cnt == 0, 371);
            check((light_set == l0) && (fan_set == f0) && (socket_set == s0), 372);
            check(beep_cnt == b0, 373);
            check((ui_cnt == u0) && (last_msg == m0), 374);
        end
        pulse_key(4'd0);
        check(light_set == 2'd1, 375);

        // ==================================================================
        // T27 预告与到点请求同拍：确认退出后下一拍接收，不丢请求
        // ==================================================================
        do_reset;
        pulse_voice(8'h10);
        check(confirm_pending == 1'b1, 376);
        begin : rtc_prewarn_req_scope
            integer w;
            @(negedge clk);
            rtc_prewarn = 1'b1;
            rtc_scene_req = 1'b1;
            rtc_scene_id = 2'd1;
            @(negedge clk);
            rtc_prewarn = 1'b0;
            w = 0;
            while (!rtc_scene_accept && (w < 16)) begin
                @(negedge clk);
                w = w + 1;
            end
            rtc_wait_cycles = w;
            check(rtc_accept_cnt == 1, 377);
            check(confirm_pending == 1'b0, 378);
            check(rtc_wait_cycles <= 3, 379);
            @(negedge clk);
            rtc_scene_req = 1'b0;
            @(negedge clk);
        end
        wait_ms(405);

        // ==================================================================
        // T28 两段式复合命令：前缀等待 / 数字执行 / 取消 / 超时 / 单独数字 / 锁拒绝 / RTC 清理
        // ==================================================================
        // 28.1 风扇设为一档：前缀不改设备、单鸣、不显示已执行；数字执行 fan=1
        do_reset;
        pulse_voice(8'h15);
        check(fan_set == 2'd0, 400);
        check(last_beep_mode == 2'd1, 401);
        check(last_voice_cmd == 8'h15, 402);
        check(ui_cnt == 0, 403);
        pulse_voice(8'h21);
        check(fan_set == 2'd1, 404);
        check(last_beep_mode == 2'd1, 405);
        check(last_msg == 4'd2, 406);        // 两段式成功 -> 设备页
        check(manual_kind == 2'd1, 257);
        check(last_voice_cmd == 8'h15, 407);

        // 28.2 风扇设为二档
        do_reset;
        pulse_voice(8'h15);
        pulse_voice(8'h22);
        check(fan_set == 2'd2, 408);
        check(last_msg == 4'd2, 258);
        check(manual_kind == 2'd1, 259);
        check(last_voice_cmd == 8'h15, 409);

        // 28.3 灯光设为一档 / 二档
        do_reset;
        pulse_voice(8'h16);
        check(light_set == 2'd0, 410);
        pulse_voice(8'h21);
        check(light_set == 2'd1, 411);
        check(last_msg == 4'd2, 260);
        check(manual_kind == 2'd0, 261);
        check(last_voice_cmd == 8'h16, 412);

        do_reset;
        pulse_voice(8'h16);
        pulse_voice(8'h22);
        check(light_set == 2'd2, 413);

        // 28.4 场景忙：前缀不得抢占，数字执行时才抢占
        do_reset;
        pulse_voice(8'h0C);
        check(scene_busy == 1'b1, 414);
        begin : comp_no_preempt
            integer p0;
            p0 = preempt_cnt;
            pulse_voice(8'h15);
            check(preempt_cnt == p0, 415);
            check(scene_busy == 1'b1, 416);
            pulse_voice(8'h21);
            check(preempt_cnt > p0, 417);
            check(fan_set == 2'd1, 418);
            check(last_msg == 4'd2, 262);
            check(manual_kind == 2'd1, 263);
        end
        wait_ms(10);

        // 28.5 5s 超时：退出等待，不动作，单鸣 + MSG_CANCEL
        do_reset;
        pulse_voice(8'h15);
        begin : comp_timeout
            reg [1:0] f0;
            integer b0;
            f0 = fan_set;
            b0 = beep_cnt;
            wait_ms(4900);
            check(fan_set == f0, 419);
            check(beep_cnt == b0, 420);
            wait_ms(200);
            check(last_msg == 4'd9, 421);
            check(last_beep_mode == 2'd1, 422);
            check(fan_set == f0, 423);
            pulse_voice(8'h21);
            check(fan_set == f0, 424);
        end

        // 28.6 等待期「取消操作」：完全静默，不退出等待、不提示、不鸣叫；随后数字仍执行
        do_reset;
        pulse_voice(8'h16);
        begin : comp_cancel_silent
            integer b0;
            integer u0;
            reg [1:0] l0;
            b0 = beep_cnt;
            u0 = ui_cnt;
            l0 = light_set;
            pulse_voice(8'h13);
            check(beep_cnt == b0, 425);      // 不鸣叫
            check(ui_cnt == u0, 426);        // 不弹窗、无「已取消」页
            check(light_set == l0, 427);     // 无动作
            pulse_voice(8'h21);              // 等待仍有效：一档执行
            check(light_set == 2'd1, 428);
        end

        // 28.7 键盘 # 取消
        do_reset;
        pulse_voice(8'h15);
        pulse_key(4'd14);
        check(last_msg == 4'd9, 429);
        check(fan_set == 2'd0, 430);
        pulse_voice(8'h22);
        check(fan_set == 2'd0, 431);

        // 28.8 其他语音插入：取消复合 + 无法识别，不执行该语音
        do_reset;
        pulse_voice(8'h15);
        pulse_voice(8'h05);
        check(fan_set == 2'd0, 432);
        check(last_msg == 4'd3, 433);
        check(last_beep_mode == 2'd2, 434);
        check(unrecog_count == 3'd1, 435);
        pulse_voice(8'h21);
        check(fan_set == 2'd0, 436);

        // 28.9 重复前缀：取消复合 + 无法识别
        do_reset;
        pulse_voice(8'h15);
        pulse_voice(8'h15);
        check(last_msg == 4'd3, 437);
        check(fan_set == 2'd0, 438);

        // 28.10 单独数字：不动作，双鸣 + MSG_UNRECOG + 原连续计数
        do_reset;
        pulse_voice(8'h21);
        check(fan_set == 2'd0, 439);
        check(light_set == 2'd0, 440);
        check(last_msg == 4'd3, 441);
        check(last_beep_mode == 2'd2, 442);
        check(unrecog_count == 3'd1, 443);
        pulse_voice(8'h22);                  // 2s 窗口内：丢弃，不计数
        check(unrecog_count == 3'd1, 526);
        wait_ms(2000);
        pulse_voice(8'h22);
        check(unrecog_count == 3'd2, 444);
        wait_ms(2000);
        pulse_voice(8'h21);
        check(silent_active == 1'b1, 445);

        // 28.11 手动锁拒绝：撞锁不进入等待，双鸣 + 手动模式
        do_reset;
        pulse_key(4'd2);
        check(lock_status[1] == 1'b1, 446);
        begin : prefix_lock_beep
            integer b0;
            b0 = beep_cnt;
            last_msg = 4'd0;
            pulse_voice(8'h15);
            check(last_msg == 4'd12, 447);
            check(beep_cnt == b0, 448);
        end
        check(last_reject == 4'h6, 449);
        pulse_voice(8'h21);
        check(fan_set == 2'd1, 450);

        do_reset;
        pulse_key(4'd0);
        check(lock_status[0] == 1'b1, 451);
        begin : prefix_lock_beep2
            integer b0;
            b0 = beep_cnt;
            last_msg = 4'd0;
            pulse_voice(8'h16);
            check(last_msg == 4'd12, 452);
            check(beep_cnt == b0, 453);
        end

        // 28.12 其他键盘操作：先取消等待，再执行原键盘功能
        do_reset;
        pulse_voice(8'h15);
        pulse_key(4'd0);
        check(light_set == 2'd1, 454);
        pulse_voice(8'h21);
        check(fan_set == 2'd0, 455);

        // 28.13 RTC 预告清理等待
        do_reset;
        pulse_voice(8'h15);
        pulse_prewarn;
        pulse_voice(8'h21);
        check(fan_set == 2'd0, 456);

        // 28.14 RTC 到点清理等待
        do_reset;
        pulse_voice(8'h16);
        rtc_start(2'd1);
        check(rtc_accept_cnt == 1, 457);
        pulse_voice(8'h21);
        check(light_set == 2'd0, 458);
        wait_ms(405);

        // 28.15 等待中无法识别事件：取消复合
        do_reset;
        pulse_voice(8'h15);
        pulse_unrecog;
        check(last_msg == 4'd3, 459);
        pulse_voice(8'h21);
        check(fan_set == 2'd0, 460);

        // ==================================================================
        // T29 键号 15：语音通道总开关（无蜂鸣、无消息页；屏蔽全部语音输入）
        // ==================================================================
        do_reset;
        check(voice_off == 1'b0, 500);
        begin : voice_off_scope
            reg [1:0] l0, f0;
            reg       s0;
            integer   b0, u0;
            reg [7:0] lv0;
            l0  = light_set;
            f0  = fan_set;
            s0  = socket_set;
            b0  = beep_cnt;
            u0  = ui_cnt;
            lv0 = last_voice_cmd;

            // 关闭：无蜂鸣、无消息页
            pulse_key(4'd15);
            check(voice_off == 1'b1, 501);
            check((beep_cnt == b0) && (ui_cnt == u0), 502);

            // 语音直接命令 / 场景 / 歧义 / 复合 / 无法识别 / 识别异常 全部失效
            pulse_voice(8'h01);
            pulse_voice(8'h0C);
            pulse_voice(8'h10);
            pulse_voice(8'h15);
            pulse_voice(8'h21);
            pulse_unrecog;
            pulse_abnormal;
            check((light_set == l0) && (fan_set == f0) && (socket_set == s0), 503);
            check(beep_cnt == b0, 504);
            check(ui_cnt == u0, 505);
            check(last_voice_cmd == lv0, 506);
            check(confirm_pending == 1'b0, 507);
            check(scene_req_cnt == 0, 508);
            check(unrecog_count == 3'd0, 509);
            check(silent_active == 1'b0, 510);

            // 键盘照常工作
            pulse_key(4'd0);
            check(light_set == 2'd1, 511);

            // 恢复：同样无蜂鸣；语音立即可用
            begin : voice_on_scope
                integer b1;
                b1 = beep_cnt;
                pulse_key(4'd15);
                check(voice_off == 1'b0, 512);
                check(beep_cnt == b1, 513);
            end
            pulse_voice(8'h05);
            check(fan_set == 2'd1, 514);
            check(last_voice_cmd == 8'h05, 515);
        end

        // 确认页存续期间按键 15：退出确认页，不执行候选
        do_reset;
        pulse_voice(8'h11);
        check(confirm_pending == 1'b1, 516);
        pulse_key(4'd15);
        check(confirm_pending == 1'b0, 517);
        check(light_set == 2'd0, 518);
        check(fan_set == 2'd0, 519);
        check(socket_set == 1'b0, 520);

        // 结果
        if (fails == 0) begin
            $display("SELFCHECK: PASS, checks=%0d, fails=0", checks);
        end else begin
            $display("SELFCHECK: FAIL, checks=%0d, fails=%0d", checks, fails);
        end
        $finish;
    end

    initial begin
        repeat (100000) #1_000_000;   // 100s 全局超时
        $display("SELFCHECK: FAIL, checks=%0d, fails=%0d, GLOBAL_TIMEOUT", checks, fails);
        $finish;
    end

endmodule
