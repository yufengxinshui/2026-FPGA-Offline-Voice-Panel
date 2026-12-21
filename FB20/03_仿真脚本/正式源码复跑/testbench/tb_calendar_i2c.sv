// 自检测试台：tb_panel_storage，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps
`include "panel_defs.svh"
`include "panel_config.svh"

module calendar_wire_case #(parameter bit DS=0)(output reg completed=0);
`include "home8_timer_actions.svh"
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
    reg [7:0] rtc_day=8'h11,rtc_weekday=8'h05,rtc_month=8'h12,rtc_year=8'h26;
    reg calendar_write=0, ignore_date_write=0;
    reg [31:0] date_edit=0;
    reg [55:0] last_set_wire=0;
    integer rtc_writes=0, expected_write_bytes=3;
    integer actuation_count=0;
    wire scheduled_valid;
    wire [2:0] scheduled_scene,scheduled_devices;
    wire [17:0] scheduled_device_cmds;
    wire [4:0] scheduled_label_action;
    wire [3:0] seconds_left;
    wire [1:0] warning_beep;
    reg rtc_ignore_writes = 0, rtc_osf = 0;
    reg tune_write = 0;
    reg [71:0] tune_write_values = 0;
    wire tune_restore_valid, tune_write_done, tune_write_ok;
    wire [71:0] tune_restore_values;
    reg [95:0] tune_slot = '1;
    localparam [7:0] RTC_ADDRESS = DS ? 8'hD0 : 8'hA2;
    reg table_save = 0, clock_save = 0;
    reg [56:0] table_edit = 0;
    reg [23:0] clock_edit = 0;
    wire rtc_sample, calendar_valid, clock_done, clock_ok;
    wire [23:0] rtc_date;
    wire [56:0] timer_table;
    wire timer_done,timer_ok;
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

    panel_storage #(.CLK_HZ(1_000_000), .I2C_HZ(50_000), .RTC_REFRESH_MS(5), .RTC_TYPE(DS ? 1 : 0),
                    .ENABLE_SCHEDULE(1), .ENABLE_TUNING(0)) dut (.rtc_bus_select(),.storage_timer_busy(),.storage_timer_loaded(), .*);
    panel_schedule schedule(.clk(clk),.rst(rst),.rtc_sample(rtc_sample),.rtc_ok(calendar_valid),
         .reseed(clock_save || table_save),.time_bcd(time_bcd),.rtc_date(rtc_date),.timer_table(timer_table),
         .scheduled_valid(scheduled_valid),.scheduled_scene(scheduled_scene),.scheduled_devices(scheduled_devices),
         .scheduled_device_cmds(scheduled_device_cmds),.scheduled_label_action(scheduled_label_action),
         .seconds_left(seconds_left),.warning_beep(warning_beep));
    always @(posedge clk) if(!rst && scheduled_devices!=0)begin
        if(scheduled_devices!==3'b001 || scheduled_device_cmds[5:0]!==6'd33 || scheduled_valid)
            $fatal(1,"wrong scheduled FAN level transaction DS=%b cmd=%0d",DS,scheduled_device_cmds[5:0]);
        actuation_count<=actuation_count+1;
    end
    panel_core #(.CYCLES_PER_MS(1), .USE_EEPROM_PROFILES(1),.ENABLE_SCHEDULE(1),.FAN_LEVELS(3)) loads (.key_is_web(1'b0),.voice_wake_notice(1'b0),
        .clk(clk), .rst(rst), .tick_ms(1'b1),
        .key_valid(1'b0), .voice_valid(1'b0), .key_cmd(6'd0), .voice_cmd(7'd0),
        .scheduled_valid(scheduled_valid),.scheduled_scene(scheduled_scene),.scheduled_devices(scheduled_devices),.scheduled_device_cmds(scheduled_device_cmds),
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

    // After the last ACK, a physical STOP must occur before another byte's clocks.
    task automatic require_rtc_stop;
        @(posedge scl);
        fork : expect_stop_or_extra_byte
            begin @(posedge sda); if(scl!==1'b1) $fatal(1,"RTC stop requires high SCL"); end
            begin @(negedge scl); $fatal(1,"RTC sent excess date/time bytes DS=%b",DS); end
        join_any
        disable expect_stop_or_extra_byte;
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
        reg [55:0] rtc_update;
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
                            write_to_host(DS ? rtc_weekday+8'd1 : rtc_day, 0);
                            write_to_host(DS ? rtc_day : rtc_weekday, 0);
                            write_to_host(rtc_month, 0);
                            write_to_host(rtc_year, 1);
                        end
                    end else begin
                        first_write_byte(first_bit, data_byte);
                        if (status_register) begin
                            if (data_byte !== 8'h0B) $fatal(1, "OSF clear must preserve all other status bits");
                            rtc_osf = data_byte[7];
                        end else begin
                            rtc_update=0;
                            rtc_update[7:0] = data_byte;
                            for(int j=1;j<expected_write_bytes;j++)begin
                                read_from_host(data_byte);
                                rtc_update[8*j +:8]=data_byte;
                            end
                            require_rtc_stop();
                            last_set_wire=rtc_update;
                            rtc_writes++;
                            if (!rtc_ignore_writes){rtc_hours,rtc_minutes,rtc_seconds}=rtc_update[23:0];
                            if(expected_write_bytes==7 && !ignore_date_write)begin
                                rtc_day=DS ? rtc_update[39:32] : rtc_update[31:24];
                                rtc_weekday=DS ? rtc_update[31:24]-8'd1 : rtc_update[39:32];
                                rtc_month=rtc_update[47:40];
                                rtc_year=rtc_update[55:48];
                            end
                            return;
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


    task automatic clock_request(input [23:0] hms,input bit full_date,input [31:0] ymdw);
        @(negedge clk); expected_write_bytes=full_date ? 7 : 3;clock_edit=hms;
        date_edit=ymdw;calendar_write=full_date;clock_save=1;
        @(negedge clk);clock_save=0;calendar_write=0;
        do @(negedge clk); while(!clock_done);
    endtask
    task automatic rtc_step(input [23:0] hms);
        @(negedge clk);{rtc_hours,rtc_minutes,rtc_seconds}=hms;
        do @(negedge clk); while(!(rtc_sample && time_bcd==hms));
        repeat(3) @(negedge clk);
    endtask
    initial begin
       slot[0]='1;slot[1]='1;timer_slot[0]='1;timer_slot[1]='1;
       repeat(8) @(negedge clk);rst=0;
       wait(boot_done && calendar_valid);
       if(rtc_date!==24'h261211 || time_bcd!==24'h123456)
          $fatal(1,"boot RTC map invalid DS=%b RTC=%h %h",DS,rtc_date,time_bcd);
       @(negedge clk);table_edit={38'd0,home8_timer_pack(1'b1,5'd19,16'h1235)};
       table_save=1;busy_kind=2;
       @(negedge clk);table_save=0;
       do @(negedge clk); while(!timer_done);
       if(!timer_ok || timer_table!==table_edit || timer_writes!=1)
          $fatal(1,"scheduled FAN3 not journaled/verified");
       // Leap date, Tuesday February 29, 2028 (Sunday=0). Test VL/OSF recovery.
       @(negedge clk);if(DS)rtc_osf=1;else rtc_seconds[7]=1;
       clock_request(24'h123458,1,32'h28022902);
       if(rtc_writes!=1 || !clock_ok || !calendar_valid || rtc_date!==24'h280229 || time_bcd!==24'h123458 ||
          last_set_wire!==(DS ? 56'h28022903123458 : 56'h28020229123458) || (DS && rtc_osf))
          $fatal(1,"7-byte write/verified date/VL-OSF failed DS=%b wire=%h ok=%b cal=%b rtc=%h %h",DS,last_set_wire,clock_ok,calendar_valid,rtc_date,time_bcd);
       if(actuation_count!=0 || fan!=0)$fatal(1,"date calibration must not replay an action");
       rtc_step(24'h123459);
       rtc_step(24'h123500);
       if(actuation_count!=1 || fan!=3)$fatal(1,"calendar-driven timer failed count=%0d fan=%0d",actuation_count,fan);
       rtc_step(24'h123501);
       if(actuation_count!=1)$fatal(1,"same-day duplicate fire");
       // Time-only backward compatibility: exactly 3 bytes and date unchanged.
       clock_request(24'h101112,0,32'h0);
       if(rtc_writes!=2 || !clock_ok || rtc_date!==24'h280229 || last_set_wire!==56'h00000000101112)
          $fatal(1,"time-only compatibility failed DS=%b wire=%h",DS,last_set_wire);
       // A model retaining old calendar but taking new time must fail verification.
       ignore_date_write=1;clock_request(24'h100102,1,32'h28030103);
       if(rtc_writes!=3 || clock_ok || rtc_date!==24'h280229)
          $fatal(1,"date mismatch incorrectly acknowledged DS=%b rtc=%h",DS,rtc_date);
       // A calendar error with otherwise valid time blocks the scheduler.
       ignore_date_write=0;
       @(negedge clk);rtc_year=8'h27;rtc_month=8'h02;rtc_day=8'h29;rtc_weekday=8'h01;
       rtc_step(24'h123459);
       if(calendar_valid || !time_valid) $fatal(1,"non-leap February 29 accepted DS=%b",DS);
       rtc_step(24'h123500);
       if(actuation_count!=1)$fatal(1,"invalid date caused an actuator event");
       $display("PASS calendar model DS=%b: exact 7-byte leap sync, VL/OSF, D5 EEPROM readback + real FAN3, HHMMSS compatibility, rejected date mismatch, invalid calendar blocked",DS);
       completed=1;
    end
endmodule
module tb_calendar_i2c;
  wire pcf_done, ds_done;
  calendar_wire_case #(.DS(0)) pcf(pcf_done);
  calendar_wire_case #(.DS(1)) ds(ds_done);
  initial begin wait(pcf_done && ds_done);$display("PASS calendar I2C both chip layouts");$finish;end
  initial begin #140000000;$fatal(1,"calendar wire regression timed out PCF=%b DS=%b",pcf_done,ds_done);end
endmodule
