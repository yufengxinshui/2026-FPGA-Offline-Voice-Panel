`timescale 1ns / 1ps
// M9-RTC 调度器独立验证（WP03）
// 覆盖工作书 RTC-S01～S12、S14；RTC-S13 的 sample_valid 由 tb_pcf8563_rtc 验证。
// 说明：
//   1. 只通过 rtc_scheduler 公开端口驱动/观测，不引用 DUT 内部信号
//   2. 每个用例前复位；事件用计数器与时间戳检查，不只靠看波形
//   3. 仿真中每次 send_bcd 代表一次 1s 轮询样本，时间被压缩
module tb_rtc_scheduler;

    reg clk = 1'b0;
    reg rst_n = 1'b0;

    reg        rtc_valid = 1'b0;
    reg        sample_valid = 1'b0;
    reg [7:0]  hour_bcd = 8'h00;
    reg [7:0]  min_bcd  = 8'h00;
    reg [7:0]  sec_bcd  = 8'h00;

    reg        cfg_enable = 1'b1;
    reg [7:0]  cfg_hour = 8'd22;
    reg [7:0]  cfg_min  = 8'd0;
    reg [7:0]  cfg_sec  = 8'd0;
    reg [1:0]  cfg_scene = 2'd1;
    reg        cfg_change = 1'b0;
    reg        time_set = 1'b0;
    reg        schedule_inhibit = 1'b0;

    reg        cancel_req = 1'b0;
    reg        scene_accept = 1'b0;

    wire       prewarn_req;
    wire       countdown_active;
    wire [3:0] countdown_sec;
    wire [1:0] countdown_scene;
    wire       scene_req;
    wire [1:0] scene_id;

    integer checks = 0;
    integer errors = 0;
    integer prewarn_count = 0;
    integer fire_count = 0;
    integer event_errors = 0;

    reg prewarn_d = 1'b0;
    reg scene_req_d = 1'b0;

    time last_sample_time = 0;
    time prewarn_time = 0;
    time fire_time = 0;

    always #10 clk = ~clk;

    rtc_scheduler dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .rtc_valid       (rtc_valid),
        .sample_valid    (sample_valid),
        .hour_bcd        (hour_bcd),
        .min_bcd         (min_bcd),
        .sec_bcd         (sec_bcd),
        .cfg_enable      (cfg_enable),
        .cfg_hour        (cfg_hour),
        .cfg_min         (cfg_min),
        .cfg_sec         (cfg_sec),
        .cfg_scene       (cfg_scene),
        .cfg_change      (cfg_change),
        .time_set        (time_set),
        .schedule_inhibit(schedule_inhibit),
        .cancel_req      (cancel_req),
        .scene_accept    (scene_accept),
        .prewarn_req     (prewarn_req),
        .countdown_active(countdown_active),
        .countdown_sec   (countdown_sec),
        .countdown_scene (countdown_scene),
        .scene_req       (scene_req),
        .scene_id        (scene_id)
    );

    // 事件计数与时间戳
    always @(posedge clk) begin
        if (prewarn_req && prewarn_d) begin
            event_errors = event_errors + 1;
            $display("ERROR [%0t] prewarn_req wider than 1 cycle", $time);
        end
        if (prewarn_req && !prewarn_d) begin
            prewarn_count = prewarn_count + 1;
            prewarn_time = $time;
        end
        prewarn_d <= prewarn_req;

        if (scene_req && !scene_req_d) begin
            fire_count = fire_count + 1;
            fire_time = $time;
        end
        scene_req_d <= scene_req;
    end

    task check;
        input cond;
        input [8*96-1:0] msg;
        begin
            checks = checks + 1;
            if (!cond) begin
                errors = errors + 1;
                $display("ERROR [%0t] %0s", $time, msg);
            end
        end
    endtask

    task check_delay;
        input time evt;
        input [8*64-1:0] msg;
        begin
            checks = checks + 1;
            if ((evt == 0) || (evt < last_sample_time) ||
                ((evt - last_sample_time) > 40)) begin
                errors = errors + 1;
                $display("ERROR [%0t] %0s event=%0t sample=%0t",
                         $time, msg, evt, last_sample_time);
            end
        end
    endtask

    task do_reset;
        begin
            @(negedge clk);
            rst_n            = 1'b0;
            rtc_valid        = 1'b0;
            sample_valid     = 1'b0;
            hour_bcd         = 8'h00;
            min_bcd          = 8'h00;
            sec_bcd          = 8'h00;
            cfg_enable       = 1'b1;
            cfg_hour         = 8'd22;
            cfg_min          = 8'd0;
            cfg_sec          = 8'd0;
            cfg_scene        = 2'd1;
            cfg_change       = 1'b0;
            time_set         = 1'b0;
            schedule_inhibit = 1'b0;
            cancel_req       = 1'b0;
            scene_accept     = 1'b0;
            repeat (3) @(negedge clk);
            rst_n = 1'b1;
            repeat (3) @(negedge clk);
            prewarn_count = 0;
            fire_count    = 0;
            prewarn_time  = 0;
            fire_time     = 0;
        end
    endtask

    task send_bcd;
        input [7:0] h;
        input [7:0] m;
        input [7:0] s;
        begin
            @(negedge clk);
            rtc_valid    = 1'b1;
            hour_bcd     = h;
            min_bcd      = m;
            sec_bcd      = s;
            sample_valid = 1'b1;
            last_sample_time = $time;
            @(negedge clk);
            sample_valid = 1'b0;
            // 再等一拍，让事件计数器在下一个 posedge 观察到已寄存的输出
            @(negedge clk);
        end
    endtask

    task pulse_cfg_change;
        begin
            @(negedge clk);
            cfg_change = 1'b1;
            @(negedge clk);
            cfg_change = 1'b0;
        end
    endtask

    task pulse_cancel;
        begin
            @(negedge clk);
            cancel_req = 1'b1;
            @(negedge clk);
            cancel_req = 1'b0;
        end
    endtask

    task pulse_accept;
        begin
            @(negedge clk);
            scene_accept = 1'b1;
            @(negedge clk);
            scene_accept = 1'b0;
        end
    endtask

    task pulse_time_set;
        begin
            @(negedge clk);
            time_set = 1'b1;
            @(negedge clk);
            time_set = 1'b0;
        end
    endtask

    initial begin
        // ------------------------------------------------------------
        // RTC-S01：首个有效样本只建基线
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h55);
        check(prewarn_count == 0, "S01 first sample in prewindow no prewarn");
        check(fire_count == 0 && !scene_req, "S01 first sample in prewindow no scene");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && scene_req && (scene_id == 2'd1),
              "S01 baseline may wait and fire at target");
        pulse_accept;

        do_reset;
        send_bcd(8'h22, 8'h00, 8'h01);
        check(prewarn_count == 0 && fire_count == 0 && !scene_req,
              "S01 first sample in late window no catch-up");
        send_bcd(8'h22, 8'h00, 8'h03);
        check(!scene_req, "S01 late window leaves without fire");

        // ------------------------------------------------------------
        // RTC-S02 / S11：21:59:50 预告一次，22:00:00 请求一次并保持
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        check(prewarn_count == 0 && !countdown_active, "S02 before prewindow no event");
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1, "S02 prewarn once");
        check(countdown_active && (countdown_sec == 4'd10) && (countdown_scene == 2'd1),
              "S02 countdown 10s scene 1");
        check_delay(prewarn_time, "S02 prewarn timing");
        send_bcd(8'h21, 8'h59, 8'h51);
        check(countdown_active && (countdown_sec == 4'd9) && (prewarn_count == 1),
              "S02 countdown 9s no duplicate prewarn");
        send_bcd(8'h21, 8'h59, 8'h52);
        check(countdown_active && (countdown_sec == 4'd8), "S02 countdown 8s");
        send_bcd(8'h21, 8'h59, 8'h55);
        check(countdown_active && (countdown_sec == 4'd5), "S02 countdown 5s");
        send_bcd(8'h21, 8'h59, 8'h58);
        check(countdown_active && (countdown_sec == 4'd2), "S02 countdown 2s");
        send_bcd(8'h21, 8'h59, 8'h59);
        check(countdown_active && (countdown_sec == 4'd1), "S02 countdown 1s");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && scene_req && (scene_id == 2'd1) && !countdown_active,
              "S02 fire once scene 1");
        check_delay(fire_time, "S02 fire timing");
        repeat (100) @(negedge clk);
        check(scene_req && (scene_id == 2'd1), "S11 scene_req holds before accept");
        pulse_accept;
        check(!scene_req && (scene_id == 2'd1), "S11 accept clears request, id stable");

        // ------------------------------------------------------------
        // RTC-S03：同一样本重复到达不重复触发
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1, "S03 duplicate sample prewarn once");
        send_bcd(8'h22, 8'h00, 8'h00);
        send_bcd(8'h22, 8'h00, 8'h00);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && scene_req, "S03 duplicate sample fire once");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S04：跳秒仍识别预告/到点窗口
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h51);
        check(prewarn_count == 1 && countdown_active && (countdown_sec == 4'd9),
              "S04 49->51 still prewarn");
        send_bcd(8'h21, 8'h59, 8'h59);
        check(countdown_active && (countdown_sec == 4'd1), "S04 59s countdown");
        send_bcd(8'h22, 8'h00, 8'h01);
        check(fire_count == 1 && scene_req, "S04 59->01 still fires in late window");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S05：00:00 任务在前一日 23:59:50 预告
        // ------------------------------------------------------------
        do_reset;
        cfg_hour  = 8'd0;
        cfg_min   = 8'd0;
        cfg_scene = 2'd2;
        send_bcd(8'h23, 8'h59, 8'h49);
        check(prewarn_count == 0, "S05 49s no prewarn");
        send_bcd(8'h23, 8'h59, 8'h50);
        check(prewarn_count == 1 && countdown_active &&
              (countdown_sec == 4'd10) && (countdown_scene == 2'd2),
              "S05 00:00 prewarn previous day");
        check_delay(prewarn_time, "S05 prewarn timing");
        send_bcd(8'h23, 8'h59, 8'h59);
        check(countdown_active && (countdown_sec == 4'd1), "S05 countdown 1s");
        send_bcd(8'h00, 8'h00, 8'h00);
        check(fire_count == 1 && scene_req && (scene_id == 2'd2),
              "S05 00:00 fires scene 2");
        check_delay(fire_time, "S05 fire timing");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S06：禁止任务时无预告、无场景
        // ------------------------------------------------------------
        do_reset;
        cfg_enable = 1'b0;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h21, 8'h59, 8'h59);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(prewarn_count == 0 && fire_count == 0 && !scene_req && !countdown_active,
              "S06 disabled no prewarn/scene");

        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1 && countdown_active, "S06 disable case prewarn");
        @(negedge clk);
        cfg_enable = 1'b0;
        repeat (2) @(negedge clk);
        check(!countdown_active && !scene_req, "S06 disable stops countdown");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 0, "S06 disable prevents fire");

        // ------------------------------------------------------------
        // RTC-S07：倒计时取消本次，下一周期重新武装
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1, "S07 prewarn before cancel");
        send_bcd(8'h21, 8'h59, 8'h55);
        pulse_cancel;
        check(!countdown_active, "S07 cancel stops countdown");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 0 && !scene_req, "S07 cancel suppresses fire");
        send_bcd(8'h22, 8'h00, 8'h03);
        check(!scene_req, "S07 leaves cancelled window");
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 2 && countdown_active, "S07 next day rearmed");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1, "S07 next day fires");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S08：配置变化取消旧窗口，不立即触发新配置
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1 && countdown_active, "S08 old window prewarn");
        cfg_hour  = 8'd22;
        cfg_min   = 8'd10;
        cfg_scene = 2'd2;
        pulse_cfg_change;
        check(!countdown_active, "S08 cfg change stops countdown");
        send_bcd(8'h21, 8'h59, 8'h51);
        check(prewarn_count == 1 && !countdown_active, "S08 old window not re-prewarned");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 0, "S08 old target not fired");
        send_bcd(8'h22, 8'h09, 8'h49);
        check(prewarn_count == 1 && !countdown_active, "S08 new prewindow not yet");
        send_bcd(8'h22, 8'h09, 8'h50);
        check(prewarn_count == 2 && countdown_active &&
              (countdown_sec == 4'd10) && (countdown_scene == 2'd2),
              "S08 new config prewarn");
        send_bcd(8'h22, 8'h10, 8'h00);
        check(fire_count == 1 && scene_req && (scene_id == 2'd2),
              "S08 new config fires scene 2");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S09：RTC 无效及恢复后不补跑
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1 && countdown_active, "S09 invalid case prewarn");
        @(negedge clk);
        rtc_valid = 1'b0;
        repeat (3) @(negedge clk);
        check(!countdown_active, "S09 rtc invalid clears countdown");
        send_bcd(8'h21, 8'h59, 8'h55);
        check(prewarn_count == 1 && !prewarn_req, "S09 recovery no missed prewarn");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1, "S09 recovery future target fires");
        pulse_accept;

        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 1 && countdown_active, "S09 late recovery case prewarn");
        @(negedge clk);
        rtc_valid = 1'b0;
        repeat (3) @(negedge clk);
        send_bcd(8'h22, 8'h00, 8'h01);
        check(fire_count == 0 && !scene_req, "S09 recovery in late window no catch-up");
        send_bcd(8'h22, 8'h00, 8'h03);
        check(!scene_req, "S09 late recovery leaves");

        // ------------------------------------------------------------
        // RTC-S10：普通/睡眠/离家三个目标场景编号正确
        // ------------------------------------------------------------
        do_reset;
        cfg_scene = 2'd0;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && (scene_id == 2'd0), "S10 scene 0 id");
        pulse_accept;

        do_reset;
        cfg_scene = 2'd1;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && (scene_id == 2'd1), "S10 scene 1 id");
        pulse_accept;

        do_reset;
        cfg_scene = 2'd2;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && (scene_id == 2'd2), "S10 scene 2 id");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S11：请求保持期间 RTC 失效不清除，设置禁止清除未接收请求
        // ------------------------------------------------------------
        do_reset;
        cfg_scene = 2'd2;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(scene_req && (scene_id == 2'd2), "S11 inhibit case request");
        @(negedge clk);
        rtc_valid = 1'b0;
        repeat (3) @(negedge clk);
        check(scene_req && (scene_id == 2'd2), "S11 rtc invalid holds request");
        @(negedge clk);
        rtc_valid = 1'b1;
        pulse_accept;
        check(!scene_req && (scene_id == 2'd2), "S11 accept after invalid clears");

        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(scene_req, "S11 inhibit clears request case");
        @(negedge clk);
        schedule_inhibit = 1'b1;
        repeat (2) @(negedge clk);
        check(!scene_req, "S11 schedule inhibit clears unreceived request");
        @(negedge clk);
        schedule_inhibit = 1'b0;

        // ------------------------------------------------------------
        // RTC-S12：完整离开窗口后，下一天可再次触发
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 1 && scene_req, "S12 day1 fire");
        pulse_accept;
        send_bcd(8'h22, 8'h00, 8'h03);
        check(!scene_req, "S12 day1 leaves window");
        send_bcd(8'h21, 8'h59, 8'h49);
        send_bcd(8'h21, 8'h59, 8'h50);
        check(prewarn_count == 2 && countdown_active, "S12 day2 rearmed");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 2 && scene_req, "S12 day2 fires again");
        pulse_accept;

        // ------------------------------------------------------------
        // RTC-S14：大幅时间跳变不补执行陈旧任务
        // ------------------------------------------------------------
        do_reset;
        send_bcd(8'h10, 8'h00, 8'h00);
        check(prewarn_count == 0 && fire_count == 0, "S14 morning baseline no event");
        send_bcd(8'h23, 8'h00, 8'h00);
        check(prewarn_count == 0 && fire_count == 0 && !scene_req &&
              !countdown_active, "S14 jump past target no stale fire");
        send_bcd(8'h21, 8'h00, 8'h00);
        check(!scene_req && !countdown_active, "S14 backward jump no stale fire");

        // ------------------------------------------------------------
        // RTC-S15：目标秒（22:00:05）按秒触发；校时 time_set 重建基线
        // ------------------------------------------------------------
        do_reset;
        cfg_sec = 8'd5;
        send_bcd(8'h21, 8'h59, 8'h58);       // 基线在预告窗口
        check(prewarn_count == 0 && countdown_active, "S15 seconds baseline in window");
        send_bcd(8'h22, 8'h00, 8'h00);       // 目标秒之前不得触发
        check(fire_count == 0 && !scene_req, "S15 no fire before target second");
        send_bcd(8'h22, 8'h00, 8'h05);
        check(fire_count == 1 && scene_req && (scene_id == 2'd1),
              "S15 fire at target second");
        pulse_accept;

        do_reset;
        send_bcd(8'h21, 8'h59, 8'h58);
        check(countdown_active, "S15 time_set case armed");
        pulse_time_set;
        check(!countdown_active, "S15 time_set cancels countdown");
        send_bcd(8'h22, 8'h00, 8'h00);
        check(fire_count == 0 && !scene_req, "S15 time_set re-baseline no immediate fire");

        // ------------------------------------------------------------
        // 汇总
        // ------------------------------------------------------------
        checks = checks + 1;
        if (event_errors != 0) begin
            errors = errors + 1;
            $display("ERROR event_errors=%0d", event_errors);
        end
        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #20_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
