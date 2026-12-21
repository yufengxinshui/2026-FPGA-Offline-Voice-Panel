// 自检测试台：tb_panel_storage，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"
`include "panel_config.svh"

module tb_panel_storage;
    wire speech_enabled;
    wire asr_config_synced;
    wire [1:0] oled_brightness;

    wire [3:0] room_relays;
    wire [1:0] living_level;
    wire web_valid = 1'b0;
    wire [5:0] web_cmd = 0;
    wire web_tx;

    wire confirm_open;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1, save_valid = 0;
    reg [2:0] save_scene = 0;
    tri1 scl, sda;
    wire scl_low, sda_low;
    reg target_low = 0, rtc_offline = 0;
    reg [7:0] rtc_seconds = 8'h56, rtc_minutes = 8'h34, rtc_hours = 8'h12;
    reg [7:0] rtc_day = 8'h15;
    reg rtc_ignore_writes = 0, rtc_osf = 0;
    reg tune_write = 0;
    reg [71:0] tune_write_values = 0;
    wire tune_restore_valid, tune_write_done, tune_write_ok;
    wire [71:0] tune_restore_values;
    reg [95:0] tune_slot = '1;
    localparam bit DS = `PANEL_RTC_TYPE == 1;
    localparam [7:0] RTC_ADDRESS = DS ? 8'hD0 : 8'hA2;
    reg table_save = 0, clock_save = 0;
    reg [56:0] table_edit = 0;
    reg [23:0] clock_edit = 0;
    wire rtc_sample, calendar_valid, clock_done, clock_ok;
    wire [23:0] rtc_date;
    wire [56:0] timer_table;
    reg [95:0] timer_slot [0:1];
    int timer_writes = 0, timer_reads = 0;
    wire [2:0] store_reason;
    wire boot_done, restore_valid, time_valid, store_error;
    wire [2:0] restore_scene;
    wire [87:0] scene_profiles;
    wire [23:0] time_bcd;
    reg [127:0] slot [0:1];
    integer writes = 0, checks = 0;
    integer busy_probes = 0, observed_nacks = 0;
    integer scene_nacks = 0, timer_nacks = 0, tune_nacks = 0;
    integer busy_kind = 0;
    bit stuck_after_write = 0;
    time last_write_stop;
    wire [1:0] light, fan;
    wire relay_on, scene_busy, save_after_restore;

    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = sda_low || target_low ? 1'b0 : 1'bz;

    panel_storage #(.CLK_HZ(1_000_000), .I2C_HZ(50_000), .RTC_REFRESH_MS(20),
                    .ENABLE_SCHEDULE(1), .ENABLE_TUNING(1)) dut (.rtc_bus_select(), .timer_done(),.timer_ok(),.storage_timer_busy(), .*);
    panel_core #(.CYCLES_PER_MS(1), .USE_EEPROM_PROFILES(1)) loads (.key_is_web(1'b0),.voice_wake_notice(1'b0),
        .clk(clk), .rst(rst), .tick_ms(1'b1),
        .key_valid(1'b0), .voice_valid(1'b0), .key_cmd(6'd0), .voice_cmd(6'd0),
        .restore_valid(restore_valid), .restore_scene(restore_scene), .scene_profiles(scene_profiles),
        .light_level(light), .fan_level(fan), .socket_on(relay_on), .scene_busy(scene_busy),
        .save_valid(save_after_restore)
    );

    task automatic start_condition;
        @(negedge sda);
        while (scl !== 1'b1) @(negedge sda);
    endtask

    task automatic stop_condition;
        @(posedge sda);
        while (scl !== 1'b1) @(posedge sda);
    endtask

    task automatic read_from_host(output [7:0] data, input bit ack = 1);
        for (integer i = 7; i >= 0; i--) begin
            @(posedge scl);
            data[i] = sda;
        end
        @(negedge scl);
        #2 target_low = ack;
        @(posedge scl);
        @(negedge scl);
        #2 target_low = 0;
    endtask

    task automatic write_to_host(input [7:0] data, input bit last);
        for (integer i = 7; i >= 0; i--) begin
            target_low = !data[i];
            @(posedge scl);
            @(negedge scl);
            #2;
        end
        target_low = 0;
        @(posedge scl);
        if (sda !== last) $fatal(1, "Incorrect ACK from the FPGA on a read");
        @(negedge scl);
        #2;
    endtask

    task automatic decode_after_pointer(output bit repeated_start, first_bit);
        @(posedge scl);
        first_bit = sda;
        repeated_start = 0;
        fork : next_operation
            begin
                @(negedge sda);
                repeated_start = scl;
            end
            @(negedge scl);
        join_any
        disable next_operation;
    endtask

    task automatic first_write_byte(input bit first_bit, output reg [7:0] data_byte);
        data_byte[7] = first_bit;
        for (integer i = 6; i >= 0; i--) begin
            @(posedge scl);
            data_byte[i] = sda;
        end
        @(negedge scl);
        #2 target_low = 1;
        @(posedge scl);
        @(negedge scl);
        #2 target_low = 0;
    endtask

    task automatic serve_bus;
        reg [7:0] address, high_byte, low_byte, data_byte;
        reg page_id, repeated_start, first_bit;
        reg [127:0] payload;
        reg [23:0] rtc_update;
        bit timer_page, tuning_page, status_register;
        int length;
        bit probe_stop;
        start_condition();
        // 先解码设备地址，再决定是否产生 ACK 应答。
        for (integer i = 7; i >= 0; i--) begin
            @(posedge scl);
            address[i] = sda;
        end
        @(negedge scl);
        #2 target_low = (address != RTC_ADDRESS || !rtc_offline) &&
                       !(address == 8'hA0 && busy_probes != 0);
        @(posedge scl);
        @(negedge scl);
        #2 target_low = 0;
        if (address == 8'hA0 && busy_probes != 0) begin
            observed_nacks++;
            case (busy_kind)
                1: scene_nacks++;
                2: timer_nacks++;
                3: tune_nacks++;
            endcase
            if (!stuck_after_write) busy_probes--;
            stop_condition();
            return;
        end
        case (address)
            8'hA0: begin
                probe_stop = 0;
                fork : address_only_probe
                    read_from_host(high_byte);
                    begin stop_condition(); probe_stop = 1; end
                join_any
                disable address_only_probe;
                if (probe_stop) return;
                read_from_host(low_byte);
                if (high_byte != 8'h1F || !(low_byte inside {8'h60, 8'h80, 8'hA0, 8'hC0, 8'hE0}))
                    $fatal(1, "Unexpected EEPROM word address %h%h", high_byte, low_byte);
                page_id = low_byte[5];
                timer_page = !low_byte[6];
                tuning_page = low_byte == 8'h60;
                length = timer_page || tuning_page ? 12 : 16;
                decode_after_pointer(repeated_start, first_bit);
                if (repeated_start) begin
                    read_from_host(data_byte);
                    if (data_byte != 8'hA1) $fatal(1, "Wrong repeated START EEPROM address");
                    payload = tuning_page ? tune_slot : timer_page ? timer_slot[page_id] : slot[page_id];
                    for (integer i = 0; i < length; i++)
                        write_to_host(payload[8*i +: 8], i == length - 1);
                    stop_condition();
                    if (tuning_page) ;
                    else if (timer_page) timer_reads++;
                    else checks++;
                end else begin
                    first_write_byte(first_bit, data_byte);
                    payload[7:0] = data_byte;
                    for (integer i = 1; i < length; i++) begin
                        read_from_host(data_byte);
                        payload[8*i +: 8] = data_byte;
                    end
                    stop_condition();
                    last_write_stop = $time;
                    busy_probes = 3;
                    if (tuning_page) tune_slot = payload;
                    else if (timer_page) begin
                        timer_slot[page_id] = payload;
                        timer_writes++;
                    end else begin
                        slot[page_id] = payload;
                        writes++;
                    end
                end
            end
            RTC_ADDRESS: begin
                if (rtc_offline) stop_condition();
                else begin
                    read_from_host(data_byte);
                    status_register = DS && data_byte == 8'h0F;
                    if (!status_register && data_byte != (DS ? 8'h00 : 8'h02))
                        $fatal(1, "Wrong RTC register");
                    decode_after_pointer(repeated_start, first_bit);
                    if (repeated_start) begin
                        read_from_host(data_byte);
                        if (data_byte != (RTC_ADDRESS | 1)) $fatal(1, "Wrong repeated START RTC address");
                        if (status_register) write_to_host({rtc_osf, 7'h0B}, 1);
                        else begin
                            write_to_host(rtc_seconds, 0);
                            write_to_host(rtc_minutes, 0);
                            write_to_host(rtc_hours, 0);
                            write_to_host(DS ? 8'h01 : rtc_day, 0);
                            write_to_host(DS ? rtc_day : 8'h00, 0);
                            write_to_host(8'h11, 0);
                            write_to_host(8'h26, 1);
                        end
                    end else begin
                        first_write_byte(first_bit, data_byte);
                        if (status_register) begin
                            if (data_byte !== 8'h0B) $fatal(1, "OSF clear must preserve all other status bits");
                            rtc_osf = data_byte[7];
                        end else begin
                            rtc_update[7:0] = data_byte;
                            read_from_host(data_byte);
                            rtc_update[15:8] = data_byte;
                            read_from_host(data_byte);
                            rtc_update[23:16] = data_byte;
                            if (!rtc_ignore_writes) {rtc_hours, rtc_minutes, rtc_seconds} = rtc_update;
                        end
                    end
                    stop_condition();
                end
            end
            default: $fatal(1, "Unexpected device address %h state %0d checks %0d writes %0d", address,dut.state,checks,writes);
        endcase
    endtask

    initial forever begin
        wait (!rst);
        fork : bus_or_reset
            serve_bus();
            begin @(posedge rst); end
        join_any
        disable bus_or_reset;
        if (rst) target_low = 0;
    end

    task automatic save(input [2:0] scene_id);
        $display("SAVE %0d at %0t", scene_id, $time);
        busy_kind = 1;
        @(negedge clk);
        save_scene = scene_id;
        save_valid = 1;
        @(negedge clk);
        save_valid = 0;
    endtask

    task automatic restart;
        $display("RESTART at %0t", $time);
        @(negedge clk);
        rst = 1;
        repeat (5) @(negedge clk);
        rst = 0;
    endtask

    task automatic save_timer(input [56:0] table_value);
        busy_kind = 2;
        @(negedge clk);
        table_edit = table_value;
        table_save = 1;
        @(negedge clk);
        table_save = 0;
        wait(timer_table == table_value);
    endtask

    task automatic set_clock(input [23:0] t, input bit should_pass);
        @(negedge clk);
        clock_edit = t;
        clock_save = 1;
        @(negedge clk);
        clock_save = 0;
        wait(clock_done);
        if (clock_ok !== should_pass || (should_pass && time_bcd !== t))
            $fatal(1, "RTC writeback verification failed");
        @(negedge clk);
    endtask

    localparam [56:0] FIRST_TABLE = {3'b110, 16'h0900, 3'b100, 16'h0630, 3'b101, 16'h2200};
    localparam [56:0] SECOND_TABLE = {3'b010, 16'h1100, 3'b100, 16'h0700, 3'b101, 16'h2230};
    time first_action;
    initial begin
        slot[0] = '1;
        slot[1] = '1;
        timer_slot[0] = '1;
        timer_slot[1] = '1;
        restart();
        wait (boot_done);
        if (!restore_valid || restore_scene != `SCENE_NORMAL || store_error)
            $fatal(1, "Blank journal must restore the factory work scene");
        wait (checks == 3);
        if (writes != 1 || slot[0] != 128'hf3ce5115044a19c192002080c50000e1)
            $fatal(1, "Factory profiles or CRC differed from the independent reference");

        wait (time_valid);
        if (time_bcd !== 24'h12_34_56) $fatal(1, "Incorrect HH:MM:SS");
        if (DS) rtc_osf = 1;
        else rtc_seconds = 8'hD6;
        wait (!time_valid);
        rtc_osf = 0;
        rtc_seconds = 8'h57;
        wait (time_valid);
        rtc_offline = 1;
        wait (!time_valid);
        rtc_offline = 0;
        wait (time_valid);
        if (time_bcd !== 24'h12_34_57) $fatal(1, "RTC did not recover from NACK");

        save(`SCENE_SLEEP);
        wait (checks == 4);
        if (writes != 2 || slot[1][23:16] != 8'd1 || slot[1][15:8] != 8'd1)
            $fatal(1, "Sleep scene did not rotate to the second page");
        restart();
        wait (boot_done);
        if (!restore_valid || restore_scene != `SCENE_SLEEP ||
            scene_profiles != `PANEL_FACTORY_PROFILES)
            $fatal(1, "Sleep scene and profiles did not restore");

        save(`SCENE_AWAY);
        wait (checks == 7);
        if (writes != 3 || slot[0][23:16] != 8'd2 || slot[0][15:8] != 8'd2)
            $fatal(1, "Away scene did not rotate back to the first page");
        slot[0][40] = !slot[0][40];
        restart();
        wait (boot_done);
        if (!restore_valid || restore_scene != `SCENE_SLEEP || store_error)
            $fatal(1, "Corrupt newest record should fall back to the previous page");

        // 独立编码一组场景参数，用于验证灯中档、风扇高档、继电器开启。
        slot[0] = 128'h36065115044a19c192002080620003e1;
        restart();
        wait (scene_busy);
        first_action = $time;
        if ({light, fan, relay_on} !== 5'b10_00_0)
            $fatal(1, "First restored action must use the EEPROM lamp profile");
        wait (fan == 2);
        if (relay_on || $time - first_action != 4_000)
            $fatal(1, "Restored fan must follow the lamp after 200 cycles");
        wait (relay_on);
        if ($time - first_action != 8_000 || save_after_restore)
            $fatal(1, "Restored relay must follow the fan without rewriting the journal");
        wait (calendar_valid);
        if (rtc_date !== 24'h26_11_15) $fatal(1, "Incorrect RTC date register order");
        rtc_day = 8'h2A;
        wait (!calendar_valid);
        if (!time_valid) $fatal(1, "Bad date must disable schedule only");
        rtc_day = 8'h15;
        wait (calendar_valid);

        save_timer(FIRST_TABLE);
        save_timer(SECOND_TABLE);
        if (timer_writes != 2 || timer_slot[0][72:16] != FIRST_TABLE ||
            timer_slot[1][72:16] != SECOND_TABLE)
            $fatal(1, "Timer table did not rotate to alternate physical pages");
        restart();
        wait (timer_table == SECOND_TABLE);
        timer_slot[1][85] = !timer_slot[1][85];
        restart();
        wait (timer_table == FIRST_TABLE);
        if (DS) begin
            rtc_hours = 8'h70; // 十二小时制的晚上十点。
            wait (time_valid && time_bcd[23:16] == 8'h22);
            rtc_osf = 1;
            wait (!time_valid);
        end
        set_clock(24'h23_59_58, 1);
        if (rtc_osf) $fatal(1, "Verified calibration must clear DS3231 OSF");
        rtc_ignore_writes = 1;
        set_clock(24'h10_20_30, 0);
        @(negedge clk);
        busy_kind = 3;
        tune_write_values = {8'd4, 8'd65, 8'd17, 8'd0, 8'd80, 8'd45, 8'd100, 8'd60, 8'd31};
        tune_write = 1;
        @(negedge clk);
        tune_write = 0;
        wait (tune_write_done);
        if (!tune_write_ok || tune_slot[79:8] !== tune_write_values) $fatal(1, "Tuning record writeback");
        restart();
        wait (tune_restore_valid);
        if (tune_restore_values !== tune_write_values) $fatal(1, "Tuning record restoration");
        tune_slot[95] = !tune_slot[95];
        restart();
        wait (boot_done);
        repeat (12000) begin
            @(negedge clk);
            if (tune_restore_valid) $fatal(1, "Bad tuning CRC must leave factory settings");
        end
        if (observed_nacks == 0) $fatal(1, "Busy NACK recovery not exercised");
        if (scene_nacks == 0 || timer_nacks == 0 || tune_nacks == 0)
            $fatal(1, "NACK coverage missing: scene=%0d timer=%0d tune=%0d",
                   scene_nacks, timer_nacks, tune_nacks);
        stuck_after_write = 1;
        @(negedge clk); tune_write = 1;
        @(negedge clk); tune_write = 0;
        wait (tune_write_done);
        if (tune_write_ok) $fatal(1, "Permanent busy incorrectly succeeded");
        // 1 MHz DUT timebase simulated with a 20 ns clock: 25 ms = 500 us here.
        if ($time-last_write_stop < 500000 || $time-last_write_stop > 500100)
            $fatal(1, "ACK timeout not 25 ms: %0t", $time-last_write_stop);
        stuck_after_write = 0; busy_probes = 0;
        restart(); wait(boot_done);
        // All 8 IDs round-trip through actual I2C write/read verification.
        for (integer id=0; id<8; id++) begin
            save(3'(id));
            wait (!dut.pending && dut.state == dut.IDLE);
            @(negedge clk);
            restart(); wait(boot_done);
            if (!restore_valid || restore_scene !== 3'(id)) $fatal(1,"Scene round trip %0d",id);
        end
        // Emulate power loss leaving only the first half of the next page written.
        slot[!dut.current_page] = '1;
        slot[!dut.current_page][63:0] = slot[dut.current_page][63:0];
        slot[!dut.current_page][15:8] = slot[dut.current_page][15:8] + 1'b1;
        restart(); wait(boot_done);
        if (restore_scene !== 7) $fatal(1, "Partial next-page write must restore previous committed scene" );
        // Legacy D1 records must not be interpreted as E1 room profiles.
        slot[0] = 128'h51750024110000D1; slot[1] = '1;
        restart(); wait(boot_done);
        if (restore_scene !== 0 || scene_profiles !== `PANEL_FACTORY_PROFILES)
            $fatal(1,"Legacy journal must fall back safely");
        $display("PASS: tb_panel_storage (RTC_TYPE=%0d, scene/timer/tuning records, NACK/CRC and clock readback)",
                 `PANEL_RTC_TYPE);
        $finish;
    end

    initial begin
        #45_000_000;
        $fatal(1, "I2C test timed out with %0d EEPROM writes and %0d completed reads", writes, checks);
    end
endmodule




