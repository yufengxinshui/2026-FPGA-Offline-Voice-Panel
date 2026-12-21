`timescale 1ns / 1ps
// M9-RTC 配置控制自检（WP04）：设置页按键、影子值、保存/放弃、调度禁止
// 说明：只通过 rtc_config_ctrl 公开端口驱动/观测，不引用 DUT 内部信号
module tb_rtc_config_ctrl;

    reg clk = 1'b0;
    reg rst_n = 1'b0;

    reg        key_event = 1'b0;
    reg [3:0]  key_id = 4'd0;

    reg        load_valid = 1'b0;
    reg        load_enable = 1'b1;
    reg [7:0]  load_hour = 8'd22;
    reg [7:0]  load_min = 8'd0;
    reg [7:0]  load_sec = 8'd0;
    reg [1:0]  load_scene = 2'd1;
    reg [7:0]  rtc_hour_bcd = 8'h09;
    reg [7:0]  rtc_min_bcd  = 8'h08;
    reg [7:0]  rtc_sec_bcd  = 8'h07;

    reg        save_done = 1'b0;
    reg        save_error = 1'b0;

    wire       settings_active;
    wire       schedule_inhibit;
    wire       cfg_enable;
    wire [7:0] cfg_hour, cfg_min, cfg_sec;
    wire [1:0] cfg_scene;
    wire       edit_enable;
    wire [7:0] edit_hour, edit_min, edit_sec;
    wire [1:0] edit_scene;
    wire       cal_active;
    wire [7:0] cal_hour, cal_min, cal_sec;
    wire       cfg_change;
    wire       rtc_set_req;
    wire [7:0] rtc_set_hour, rtc_set_min, rtc_set_sec;
    wire       save_req;
    wire       save_enable;
    wire [7:0] save_hour, save_min, save_sec;
    wire [1:0] save_scene;

    integer checks = 0;
    integer errors = 0;
    integer cfg_change_cnt = 0;
    integer save_req_cnt = 0;
    integer rtc_set_req_cnt = 0;
    integer width_err = 0;
    reg     cfg_change_d = 1'b0;
    reg     save_req_d = 1'b0;
    reg     rtc_set_req_d = 1'b0;

    always #10 clk = ~clk;

    rtc_config_ctrl dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .key_event       (key_event),
        .key_id          (key_id),
        .load_valid      (load_valid),
        .load_enable     (load_enable),
        .load_hour       (load_hour),
        .load_min        (load_min),
        .load_sec        (load_sec),
        .load_scene      (load_scene),
        .rtc_hour_bcd    (rtc_hour_bcd),
        .rtc_min_bcd     (rtc_min_bcd),
        .rtc_sec_bcd     (rtc_sec_bcd),
        .save_done       (save_done),
        .save_error      (save_error),
        .settings_active (settings_active),
        .cal_active      (cal_active),
        .schedule_inhibit(schedule_inhibit),
        .cfg_enable      (cfg_enable),
        .cfg_hour        (cfg_hour),
        .cfg_min         (cfg_min),
        .cfg_sec         (cfg_sec),
        .cfg_scene       (cfg_scene),
        .edit_enable     (edit_enable),
        .edit_hour       (edit_hour),
        .edit_min        (edit_min),
        .edit_sec        (edit_sec),
        .edit_scene      (edit_scene),
        .cal_hour        (cal_hour),
        .cal_min         (cal_min),
        .cal_sec         (cal_sec),
        .cfg_change      (cfg_change),
        .rtc_set_req     (rtc_set_req),
        .rtc_set_hour    (rtc_set_hour),
        .rtc_set_min     (rtc_set_min),
        .rtc_set_sec     (rtc_set_sec),
        .save_req        (save_req),
        .save_enable     (save_enable),
        .save_hour       (save_hour),
        .save_min        (save_min),
        .save_sec        (save_sec),
        .save_scene      (save_scene)
    );

    always @(posedge clk) begin
        if (cfg_change && cfg_change_d) width_err = width_err + 1;
        if (cfg_change && !cfg_change_d) cfg_change_cnt = cfg_change_cnt + 1;
        cfg_change_d <= cfg_change;

        if (save_req && save_req_d) width_err = width_err + 1;
        if (save_req && !save_req_d) save_req_cnt = save_req_cnt + 1;
        save_req_d <= save_req;

        if (rtc_set_req && rtc_set_req_d) width_err = width_err + 1;
        if (rtc_set_req && !rtc_set_req_d) rtc_set_req_cnt = rtc_set_req_cnt + 1;
        rtc_set_req_d <= rtc_set_req;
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

    task do_reset;
        begin
            @(negedge clk);
            rst_n = 1'b0;
            key_event = 1'b0;
            key_id = 4'd0;
            load_valid = 1'b0;
            load_enable = 1'b1;
            load_hour = 8'd22;
            load_min = 8'd0;
            load_sec = 8'd0;
            load_scene = 2'd1;
            save_done = 1'b0;
            save_error = 1'b0;
            repeat (3) @(negedge clk);
            rst_n = 1'b1;
            repeat (3) @(negedge clk);
            cfg_change_cnt = 0;
            save_req_cnt = 0;
            rtc_set_req_cnt = 0;
        end
    endtask

    task press_key;
        input [3:0] id;
        begin
            @(negedge clk);
            key_event = 1'b1;
            key_id = id;
            @(negedge clk);
            key_event = 1'b0;
            @(negedge clk);
        end
    endtask

    task load_cfg;
        input       en;
        input [7:0] hr;
        input [7:0] mi;
        input [1:0] sc;
        begin
            @(negedge clk);
            load_enable = en;
            load_hour = hr;
            load_min = mi;
            load_sec = 8'd0;
            load_scene = sc;
            load_valid = 1'b1;
            @(negedge clk);
            load_valid = 1'b0;
            @(negedge clk);
        end
    endtask

    task pulse_save_done;
        begin
            @(negedge clk);
            save_done = 1'b1;
            @(negedge clk);
            save_done = 1'b0;
            @(negedge clk);
        end
    endtask

    task pulse_save_error;
        begin
            @(negedge clk);
            save_error = 1'b1;
            @(negedge clk);
            save_error = 1'b0;
            @(negedge clk);
        end
    endtask

    task expect_cfg;
        input       en;
        input [7:0] hr;
        input [7:0] mi;
        input [1:0] sc;
        begin
            check((cfg_enable === en) && (cfg_hour === hr) &&
                  (cfg_min === mi) && (cfg_scene === sc),
                  "cfg mismatch");
        end
    endtask

    initial begin
        // 1) 复位默认值
        do_reset;
        expect_cfg(1'b1, 8'd22, 8'd0, 2'd1);
        check(!settings_active && !schedule_inhibit, "reset settings inactive");
        check((edit_enable === 1'b1) && (edit_hour === 8'd22) &&
              (edit_min === 8'd0) && (edit_scene === 2'd1), "reset edit defaults");

        // 2) EEPROM 装载覆盖默认值，且不被后续默认值覆盖
        load_cfg(1'b0, 8'd6, 8'd30, 2'd2);
        expect_cfg(1'b0, 8'd6, 8'd30, 2'd2);
        check((edit_enable === 1'b0) && (edit_hour === 8'd6) &&
              (edit_min === 8'd30) && (edit_scene === 2'd2), "load edit shadows");
        check(cfg_change_cnt == 1, "load pulses cfg_change");
        repeat (10) @(negedge clk);
        expect_cfg(1'b0, 8'd6, 8'd30, 2'd2);

        // 3) 进入设置页与基础编辑
        press_key(4'd11);   // C
        check(settings_active && schedule_inhibit, "key C enters settings");
        check((edit_enable === 1'b0) && (edit_hour === 8'd6) &&
              (edit_min === 8'd30) && (edit_scene === 2'd2), "enter copies cfg");
        press_key(4'd0);    // 1
        check(edit_hour === 8'd7, "hour +");
        press_key(4'd1);    // 2
        check(edit_hour === 8'd6, "hour -");
        press_key(4'd2);    // 3
        check(edit_min === 8'd31, "minute +");
        press_key(4'd3);    // A
        check(edit_min === 8'd30, "minute -");
        press_key(4'd8);    // 7
        check(edit_enable === 1'b1, "enable toggle");
        press_key(4'd8);    // 7
        check(edit_enable === 1'b0, "enable toggle back");
        press_key(4'd9);    // 8
        check(edit_scene === 2'd0, "scene 2->0");
        press_key(4'd9);
        check(edit_scene === 2'd1, "scene 0->1");
        press_key(4'd9);
        check(edit_scene === 2'd2, "scene 1->2");

        // 4) 分钟 ±10 步进；未定义键被忽略，不产生设备命令
        check(cfg_change_cnt == 1 && save_req_cnt == 0, "editing no save/cfg_change");
        press_key(4'd6);    // 6：分钟 +10
        check(edit_min === 8'd40, "minute +10");
        press_key(4'd7);    // B：分钟 -10
        check(edit_min === 8'd30, "minute -10");
        press_key(4'd15);   // D：未定义键
        check(settings_active, "non-setting keys keep settings open");
        check((edit_enable === 1'b0) && (edit_hour === 8'd6) &&
              (edit_min === 8'd30) && (edit_sec === 8'd0) && (edit_scene === 2'd2),
              "non-setting keys do not edit");
        check(cfg_change_cnt == 1 && save_req_cnt == 0, "non-setting keys no command");

        // 5) # 放弃修改：有效配置不变，不写 EEPROM
        press_key(4'd14);   // #
        check(!settings_active && !schedule_inhibit, "hash exits settings");
        expect_cfg(1'b0, 8'd6, 8'd30, 2'd2);
        check(cfg_change_cnt == 1 && save_req_cnt == 0, "discard no save/cfg_change");

        // 6) C 放弃修改
        press_key(4'd11);
        check(settings_active, "re-enter for C");
        press_key(4'd11);   // C
        check(!settings_active, "C exits settings");
        expect_cfg(1'b0, 8'd6, 8'd30, 2'd2);

        // 7) 保存：* 更新有效配置、发出 save_req/cfg_change、快照正确
        press_key(4'd11);
        press_key(4'd0);    // hour 6->7
        press_key(4'd2);    // min 30->31
        press_key(4'd8);    // enable 0->1
        press_key(4'd9);    // scene 2->0
        press_key(4'd12);   // *
        check(!settings_active, "star exits settings");
        expect_cfg(1'b1, 8'd7, 8'd31, 2'd0);
        check(cfg_change_cnt == 2, "save pulses cfg_change");
        check(save_req_cnt == 1, "save pulses save_req");
        check((save_enable === 1'b1) && (save_hour === 8'd7) &&
              (save_min === 8'd31) && (save_sec === 8'd0) &&
              (save_scene === 2'd0), "save snapshot");
        pulse_save_done;
        check(save_req_cnt == 1 && cfg_change_cnt == 2, "save_done no extra pulse");

        // 8) 保存失败：有效配置保留，不回退、不伪造成功
        press_key(4'd11);
        press_key(4'd1);    // hour 7->6
        press_key(4'd12);   // *
        expect_cfg(1'b1, 8'd6, 8'd31, 2'd0);
        check(cfg_change_cnt == 3 && save_req_cnt == 2, "error-case save pulses");
        pulse_save_error;
        expect_cfg(1'b1, 8'd6, 8'd31, 2'd0);
        check(!settings_active, "error-case stays exited");
        check(cfg_change_cnt == 3 && save_req_cnt == 2, "save_error no extra pulse");

        // 9) 边界循环：23->0、0->23、59->0、0->59
        do_reset;
        load_cfg(1'b1, 8'd23, 8'd59, 2'd2);
        expect_cfg(1'b1, 8'd23, 8'd59, 2'd2);
        press_key(4'd11);
        press_key(4'd0);    // hour 23->0
        check(edit_hour === 8'd0, "hour wrap 23->0");
        press_key(4'd1);    // hour 0->23
        check(edit_hour === 8'd23, "hour wrap 0->23");
        press_key(4'd2);    // min 59->0
        check(edit_min === 8'd0, "minute wrap 59->0");
        press_key(4'd3);    // min 0->59
        check(edit_min === 8'd59, "minute wrap 0->59");
        press_key(4'd6);    // 6：59 +10 -> 9
        check(edit_min === 8'd9, "minute +10 wrap 59->9");
        press_key(4'd7);    // B：9 -10 -> 59
        check(edit_min === 8'd59, "minute -10 wrap 9->59");
        press_key(4'd9);    // scene 2->0
        check(edit_scene === 2'd0, "scene wrap 2->0");
        press_key(4'd14);   // discard
        check(!settings_active, "wrap case discard");

        // 10) 正常态非 C 键不进入设置；9 键不再进入
        do_reset;
        press_key(4'd4);    // 4
        check(!settings_active && !schedule_inhibit, "normal key 4 no settings");
        check(cfg_change_cnt == 0 && save_req_cnt == 0, "normal key 4 no save");
        press_key(4'd10);   // 9
        check(!settings_active && !schedule_inhibit, "normal key 9 no settings");

        // 11) 保存锁：上一次 save_done 的保持电平不得提前释放新保存锁
        do_reset;
        load_cfg(1'b1, 8'd22, 8'd0, 2'd1);
        @(negedge clk);
        save_done = 1'b1;
        repeat (2) @(negedge clk);
        press_key(4'd11);
        press_key(4'd12);   // * -> save_req
        check(save_req_cnt == 1 && !settings_active, "lock case first save");
        press_key(4'd11);   // 保存中重新进入设置
        check(settings_active, "lock case re-enter");
        press_key(4'd12);   // * 应被保存锁忽略
        check(settings_active && (save_req_cnt == 1), "save lock ignores second star");
        @(negedge clk);
        save_done = 1'b0;
        repeat (2) @(negedge clk);
        @(negedge clk);
        save_done = 1'b1;   // 新保存完成上升沿
        repeat (2) @(negedge clk);
        @(negedge clk);
        save_done = 1'b0;
        repeat (2) @(negedge clk);
        press_key(4'd14);   // # 退出
        check(!settings_active, "lock case exit");

        // 12) 秒编辑、校时子页与 RTC 写请求
        do_reset;
        load_cfg(1'b1, 8'd22, 8'd0, 2'd1);
        press_key(4'd11);
        press_key(4'd4);    // 秒 0->1
        check(edit_sec === 8'd1, "second +");
        press_key(4'd5);    // 秒 1->0
        check(edit_sec === 8'd0, "second -");
        press_key(4'd4);
        press_key(4'd12);   // *
        check((cfg_sec === 8'd1) && (save_sec === 8'd1), "save second snapshot");
        pulse_save_done;

        // 校时子页：0 进入，初值取当前 RTC 09:08:07
        press_key(4'd11);
        press_key(4'd13);   // 0 -> 校时
        check(cal_active && settings_active, "key 0 enters cal page");
        check((cal_hour === 8'd9) && (cal_min === 8'd8) && (cal_sec === 8'd7),
              "cal init from RTC");
        press_key(4'd0);    // 时 9->10
        press_key(4'd2);    // 分 8->9
        press_key(4'd6);    // 分 9->19
        check(cal_min === 8'd19, "cal minute +10");
        press_key(4'd7);    // 分 19->9
        check(cal_min === 8'd9, "cal minute -10");
        press_key(4'd4);    // 秒 7->8
        check((cal_hour === 8'd10) && (cal_min === 8'd9) && (cal_sec === 8'd8),
              "cal edit");
        press_key(4'd13);   // 0 -> 回定时页
        check(!cal_active && settings_active, "key 0 returns timer page");
        press_key(4'd13);   // 回校时页，重新取样
        check((cal_hour === 8'd9) && (cal_min === 8'd8) && (cal_sec === 8'd7),
              "cal reload from RTC");
        press_key(4'd0);
        press_key(4'd2);
        press_key(4'd4);
        press_key(4'd12);   // * -> 写 RTC
        check(!settings_active && !cal_active, "cal star exits settings");
        check(rtc_set_req_cnt == 1, "cal star pulses rtc_set_req");
        check((rtc_set_hour === 8'd10) && (rtc_set_min === 8'd9) &&
              (rtc_set_sec === 8'd8), "rtc set snapshot");

        // 校时放弃：不写 RTC
        press_key(4'd11);
        press_key(4'd13);
        press_key(4'd0);
        press_key(4'd14);   // #
        check(!settings_active && !cal_active, "cal hash exits");
        check(rtc_set_req_cnt == 1, "cal hash no rtc write");

        // 汇总
        checks = checks + 1;
        if (width_err != 0) begin
            errors = errors + 1;
            $display("ERROR pulse width violations=%0d", width_err);
        end
        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #10_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
