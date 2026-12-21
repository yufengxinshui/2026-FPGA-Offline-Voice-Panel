// ============================================================================
// 答辩导读：持久化与实时时钟管理器，统一协调 EEPROM、RTC 和一条共享 I2C 总线。
// 数据对象：八组场景参数、三条定时记录、九项运行参数以及 RTC 日期时间分别采用固定格式打包。
// 容错结构：场景和定时记录使用 A/B 双页、序号、魔数、范围检查及 CRC-16，启动时选择最新有效副本。
// 写入闭环：写另一页 -> EEPROM 应答轮询 -> 读回逐位校验 -> 更新当前页；失败保留旧页并退避重试。
// 总线调度：场景、定时、调参和校时共享 i2c_register_master，状态机保证任意时刻只有一个事务占用总线。
// 时间有效性：RTC 数据先做 BCD 和范围检查，DS3231 还核对 OSF 状态；无效时间不会驱动定时场景。
// 答辩重点：双页不是简单备份，而是解决掉电中断、写入失败和记录损坏后的可恢复性问题。
// 验证入口：tb_panel_storage 覆盖双页选择、CRC、独立 NACK、轮询超时、写后校验和 RTC 边界。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

// 每页 EEPROM 保存一条记录，包含标记、序号、当前场景、八组场景参数，
// 末尾为 CRC-16/CCITT-FALSE，小端存放；交替使用两页保留上一份有效记录。
module panel_storage #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer I2C_HZ = `PANEL_I2C_HZ,
    parameter integer RTC_REFRESH_MS = `PANEL_RTC_REFRESH_MS,
    parameter integer RTC_TYPE = `PANEL_RTC_TYPE,
    parameter bit ENABLE_SCHEDULE = 0,
    parameter bit ENABLE_TUNING = 0,
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS,
    parameter logic [87:0] FACTORY_PROFILES = `PANEL_FACTORY_PROFILES
) (
    input  wire clk, rst,
    input  wire scl, sda,
    output wire scl_low, sda_low,
    input  wire save_valid,
    input  wire [2:0] save_scene,
    output reg boot_done, restore_valid,
    output reg [2:0] restore_scene,
    output reg [87:0] scene_profiles,
    output reg store_error,
    output reg [2:0] store_reason,
    output reg time_valid,
    output reg [23:0] time_bcd, // 时、分、秒按压缩 BCD 格式打包。
    output reg rtc_sample, calendar_valid,
    output reg [23:0] rtc_date,
    input wire table_save, clock_save,
    input wire [56:0] table_edit,
    input wire [23:0] clock_edit,
    input wire calendar_write,
    input wire [31:0] date_edit,
    output reg [56:0] timer_table,
    output reg clock_done, clock_ok,
    output reg timer_done,timer_ok,
    output wire storage_timer_busy, storage_timer_loaded,
    output wire rtc_bus_select,
    input wire tune_write,
    input wire [71:0] tune_write_values,
    output reg tune_restore_valid, tune_write_done, tune_write_ok,
    output reg [71:0] tune_restore_values
);
    localparam [15:0] PAGE_A = `PANEL_SCENE_PAGE_A, PAGE_B = `PANEL_SCENE_PAGE_B;
    localparam [7:0] MAGIC = 8'hE1, TIMER_MAGIC = 8'hD2, TIMER_EXT_MAGIC = 8'hD5;
    localparam [15:0] TIMER_A = `PANEL_TIMER_PAGE_A, TIMER_B = `PANEL_TIMER_PAGE_B;
    localparam integer BYTES = 16;
    localparam integer MS_CYCLES = CLK_HZ / 1000;
    localparam integer MS_W = MS_CYCLES > 1 ? $clog2(MS_CYCLES) : 1;
    localparam integer RTC_W = $clog2(RTC_REFRESH_MS + 2);
    typedef enum logic [4:0] {
        LOAD_A, LOAD_B, SELECT_RECORD, IDLE, READ_RTC, WRITE_PAGE, WRITE_WAIT, VERIFY,
        TIMER_LOAD_A, TIMER_LOAD_B, TIMER_SELECT, TIMER_WRITE, TIMER_WAIT, TIMER_VERIFY,
        SET_CLOCK, CHECK_CLOCK, READ_RTC_STATUS, CLEAR_RTC_OSF, VERIFY_RTC_OSF,
        TUNE_LOAD, TUNE_WRITE, TUNE_WAIT, TUNE_VERIFY
    } state_t;
    state_t state;
    reg [MS_W-1:0] ms_count;
    reg [RTC_W-1:0] rtc_wait;
    reg [7:0] save_wait;
    reg waiting, pending, journal_accessible;
    reg [2:0] desired_scene;
    reg [127:0] a, b, new_record;
    reg read_a_ok, read_b_ok;
    reg current_page, write_page;
    reg [7:0] sequence_id;
    localparam integer POLL_CYCLES = (CLK_HZ / 1000) * `PANEL_EEPROM_POLL_TIMEOUT_MS;
    reg [$clog2(POLL_CYCLES+1)-1:0] poll_elapsed;
    wire polling = state == WRITE_WAIT || state == TIMER_WAIT || state == TUNE_WAIT;
    wire poll_timeout = polling && poll_elapsed == POLL_CYCLES-1;
    reg [95:0] timer_a, timer_b, timer_record;
    reg timer_page, timer_dirty, timer_accessible, timer_read_a_ok, timer_read_b_ok;
    reg [7:0] timer_sequence;
    reg clock_pending,requested_calendar;
    reg [31:0] requested_date;
`include "home8_calendar.svh"
    reg [23:0] requested_time;
    reg [7:0] table_backoff;
    reg [56:0] desired_table;
    reg [95:0] tune_frame;
    reg tune_pending;
    wire tune_io = ENABLE_TUNING && (state == TUNE_LOAD || state == TUNE_WRITE || state == TUNE_VERIFY);
    wire tick_ms = ms_count == MS_W'(MS_CYCLES - 1);
    wire timer_io = ENABLE_SCHEDULE && (state == TIMER_LOAD_A || state == TIMER_LOAD_B ||
                                         state == TIMER_WRITE || state == TIMER_VERIFY);
    assign storage_timer_busy=timer_dirty || timer_io || state==TIMER_WAIT;
    reg [55:0] rtc_snapshot;
    reg [7:0] rtc_status;
    reg read_clock_ok, check_time_write;
    wire ds3231 = RTC_TYPE == 1;
    wire rtc_status_io = state == READ_RTC_STATUS || state == CLEAR_RTC_OSF || state == VERIFY_RTC_OSF;
    wire rtc = state == READ_RTC || state == SET_CLOCK || state == CHECK_CLOCK || rtc_status_io;
    assign rtc_bus_select = rtc;
    wire write = state == WRITE_PAGE || state == TIMER_WRITE || state == TUNE_WRITE || state == SET_CLOCK || state == CLEAR_RTC_OSF;
    wire request = !waiting && !poll_timeout && (polling || state == LOAD_A || state == LOAD_B || rtc ||
                                write || state == VERIFY || timer_io || tune_io);
    wire [15:0] pointer = rtc ? (rtc_status_io ? 16'(`PANEL_DS3231_STATUS_REG) :
                                    ds3231 ? 16'(`PANEL_DS3231_TIME_REG) : 16'(`PANEL_PCF8563_TIME_REG)) :
                         tune_io ? `PANEL_TUNE_PAGE :
                         timer_io ? ((state == TIMER_LOAD_A ||
                                     (state != TIMER_LOAD_B && timer_page)) ? TIMER_A : TIMER_B) :
                         (state == LOAD_A || ((write || state == VERIFY) && !write_page)) ?
                         PAGE_A : PAGE_B;
    wire ready, done, ok;
    wire [8*BYTES-1:0] bus_data;
    wire [127:0] data = bus_data;
    wire [23:0] clock_bytes = {requested_time[23:16], requested_time[15:8], requested_time[7:0]};
    wire [7:0] weekday_written=ds3231 ? requested_date[7:0]+8'd1 : requested_date[7:0];
    wire [55:0] full_clock_bytes={requested_date[31:24],requested_date[23:16],
                (ds3231 ? requested_date[15:8] : weekday_written),
                (ds3231 ? weekday_written : requested_date[15:8]),clock_bytes};
    wire [127:0] write_data = state == SET_CLOCK ? {72'd0,full_clock_bytes} :
                              state == CLEAR_RTC_OSF ? {89'd0, rtc_status[6:0] | 7'h03} :
                              tune_io ? tune_frame : timer_io ? timer_record : new_record;
    wire [4:0] count = polling ? 4'd0 : rtc ? (rtc_status_io ? 4'd1 :
                              ((state == SET_CLOCK && !requested_calendar) || (!ENABLE_SCHEDULE && !ds3231) ? 4'd3 : 4'd7)) :
                       timer_io || tune_io ? 5'd12 : 5'd16;

    i2c_register_master #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .MAX_BYTES(BYTES)) bus (
        .clk(clk), .rst(rst || poll_timeout), .scl(scl), .sda(sda), .scl_low(scl_low), .sda_low(sda_low),
        .req_valid(request), .req_ready(ready), .req_device(rtc ? (ds3231 ? `PANEL_DS3231_ADDR : `PANEL_PCF8563_ADDR) : `PANEL_EEPROM_ADDR),
        .req_pointer(pointer), .req_pointer_16(!rtc), .req_read(!write && !polling),
        .req_count(count), .req_data(write_data[8*BYTES-1:0]), .done(done), .ok(ok),
        .read_data(bus_data)
    );

    function automatic [15:0] crc16(input [111:0] payload);
        reg [15:0] crc;
        crc = 16'hFFFF;
        for (integer i = 0; i < 14; i = i + 1)
            for (integer j = 7; j >= 0; j = j - 1)
                crc = {crc[14:0], 1'b0} ^ ((crc[15] ^ payload[8*i+j]) ? 16'h1021 : 16'h0);
        crc16 = crc;
    endfunction

    function automatic valid_profile(input [7:0] profile);
        valid_profile = profile[7:6] == 0 && profile[3:2] <= FAN_LEVELS;
    endfunction

    function automatic good_record(input [127:0] record_data);
        reg valid;
        valid = record_data[7:0] == MAGIC && record_data[23:16] <= 7 &&
                record_data[127:112] == crc16(record_data[111:0]);
        for (integer n=0; n<8; n=n+1)
            valid = valid && record_data[24+11*n+4 +: 2] <= FAN_LEVELS;
        good_record = valid;
    endfunction

    function automatic [15:0] timer_crc(input [79:0] payload);
        reg [15:0] crc;
        crc = 16'hFFFF;
        for (integer i = 0; i < 10; i++)
            for (integer j = 7; j >= 0; j--)
                crc = {crc[14:0], 1'b0} ^ ((crc[15] ^ payload[8*i+j]) ? 16'h1021 : 16'h0);
        timer_crc = crc;
    endfunction

    function automatic valid_time(input [23:0] hms);
        valid_time = hms[23:16] <= 8'h23 && hms[15:8] <= 8'h59 && hms[7:0] <= 8'h59 &&
                     hms[19:16] <= 9 && hms[11:8] <= 9 && hms[3:0] <= 9;
    endfunction

    assign storage_timer_loaded=ENABLE_SCHEDULE && timer_accessible;
`include "home8_timer_actions.svh"
    function automatic valid_timer_record(input [95:0] record_data);
        reg valid;
        valid = (record_data[7:0] == TIMER_MAGIC || record_data[7:0] == TIMER_EXT_MAGIC) && record_data[79:73] == 0 &&
                record_data[95:80] == timer_crc(record_data[79:0]);
        for (integer i = 0; i < 3; i++)
            valid = valid && home8_timer_action(record_data[16+19*i +: 19])<=
                    (record_data[7:0]==TIMER_MAGIC ? 5'd2 : 5'd27) &&
                    (FAN_LEVELS==3 || home8_timer_action(record_data[16+19*i +:19])!=5'd19) &&
                    valid_time({home8_timer_hm(record_data[16+19*i +: 19]),8'd0});
        valid_timer_record = valid;
    endfunction

    localparam integer TUNE_DEBOUNCE_MAX = `PANEL_KEY_ROW_HZ / 800 - 1 < 8 ?
                                           `PANEL_KEY_ROW_HZ / 800 - 1 : 8;
    function automatic good_tune_record(input [95:0] record_data);
        reg [71:0] values;
        values = record_data[79:8];
        good_tune_record = record_data[7:0] == 8'hD3 &&
                           record_data[95:80] == timer_crc(record_data[79:0]) &&
                           values[71:64] >= 2 && values[71:64] <= TUNE_DEBOUNCE_MAX &&
                           values[63:56] >= 16 && values[63:56] <= 85 &&
                           values[55:48] >= 10 && values[55:48] <= 40;
        for (integer level = 0; level < 3; level++)
            good_tune_record = good_tune_record && values[8*level +: 8] <= 100;
    endfunction

    localparam [31:0] FAN3_DUTY = `PANEL_FAN3_DUTY;
    localparam [31:0] FAN2_DUTY = `PANEL_FAN2_DUTY;
    function automatic valid_fan_tune(input [23:0] fan);
        valid_fan_tune = fan[7:0] != 0 && fan[7:0] < fan[15:8] &&
            (FAN_LEVELS == 3 ? (fan[15:8] < fan[23:16] && fan[23:16] <= 100)
                             : (fan[15:8] <= 100 && fan[23:16] == 0));
    endfunction

    // D3 has no fan-mode tag. A zero third byte belonged to the two-speed build.
    // Repair only the fan bytes of a CRC-valid record; leave the user's lamp,
    // microphone and debounce settings alone. Make no autonomous EEPROM writes.
    function automatic [23:0] restore_fan_tune(input [23:0] fan);
        reg [7:0] first, second, third;
        {third,second,first}=fan;
        restore_fan_tune=FAN_LEVELS==3 ? FAN3_DUTY[31:8]:FAN2_DUTY[31:8];
        if (valid_fan_tune(fan)) restore_fan_tune=fan;
        else if (first!=0 && first<second && second<=100) begin
            if (FAN_LEVELS==2) restore_fan_tune={8'd0,second,first};
            else if (third==0) begin
                if (second==100) begin
                    // Reserve 1% for the new highest gear; preserve the first
                    // two values wherever they can fit without equal settings.
                    restore_fan_tune={8'd100,8'd99,first>=99 ? 8'd98:first};
                end else begin
                    restore_fan_tune={second<FAN3_DUTY[31:24] ? FAN3_DUTY[31:24] : second+8'd1,second,first};
                end
            end
        end
    endfunction

    function automatic [7:0] increment_bcd(input [7:0] value, limit);
        increment_bcd = value == limit ? 0 : value + (value[3:0] == 9 ? 8'd7 : 8'd1);
    endfunction

    wire [7:0] timer_distance = timer_b[15:8] - timer_a[15:8];
    wire timer_a_valid = timer_read_a_ok && valid_timer_record(timer_a);
    wire timer_b_valid = timer_read_b_ok && valid_timer_record(timer_b);
    wire choose_timer_b = timer_b_valid && (!timer_a_valid || (timer_distance != 0 && !timer_distance[7]));
    wire [95:0] selected_timer = choose_timer_b ? timer_b : timer_a;
    wire timer_extended=home8_timer_action(desired_table[18:0])>2 ||
                        home8_timer_action(desired_table[37:19])>2 || home8_timer_action(desired_table[56:38])>2;
    wire [79:0] timer_payload={7'd0,desired_table,(timer_sequence+8'd1),timer_extended ? TIMER_EXT_MAGIC : TIMER_MAGIC};

    // A/B 页选择同时考虑“是否有效”和“序号新旧”。8 位减法距离支持序号回绕，
    // 距离最高位为零表示 B 比 A 新；两页都无效时不会把随机内容发布给业务层。
    wire [7:0] distance = b[15:8] - a[15:8];
    wire a_valid = read_a_ok && good_record(a);
    wire b_valid = read_b_ok && good_record(b);
    wire choose_b = b_valid && (!a_valid || (distance != 0 && !distance[7]));
    wire [127:0] selected = choose_b ? b : a;
    wire [111:0] payload = {scene_profiles, 5'b0, desired_scene, (sequence_id + 8'd1), MAGIC};
    function automatic [7:0] ds_hour(input [7:0] raw);
        reg [7:0] hour_12, hour_24;
        hour_12 = {3'd0, raw[4:0]};
        if (!raw[6]) ds_hour = {2'd0, raw[5:0]};
        else if (hour_12 == 0 || hour_12 > 8'h12 || hour_12[3:0] > 9) ds_hour = 8'hFF;
        else begin
            hour_24 = hour_12 == 8'h12 ? 0 : hour_12;
            if (raw[5]) hour_24 = hour_24 + (hour_24[3:0] >= 8 ? 8'h18 : 8'h12);
            ds_hour = hour_24;
        end
    endfunction
    wire [55:0] rtc_bytes = ds3231 ? rtc_snapshot : data[55:0];
    wire [7:0] hours = ds3231 ? ds_hour(rtc_bytes[23:16]) : {2'b0, rtc_bytes[21:16]};
    wire [7:0] minutes = {1'b0, rtc_bytes[14:8]};
    wire [7:0] seconds = {1'b0, rtc_bytes[6:0]};
    wire [23:0] read_time = {hours, minutes, seconds};
    wire time_ok = valid_time(read_time) && (ds3231 ? read_clock_ok : ok && !data[7]);
    wire [7:0] day = {2'd0, (ds3231 ? rtc_bytes[37:32] : rtc_bytes[29:24])};
    wire [7:0] month = {3'd0, rtc_bytes[44:40]}, year = rtc_bytes[55:48];
    wire [7:0] chip_weekday=(ds3231 ? rtc_bytes[31:24] : rtc_bytes[39:32]) & 8'h07;
    wire week_ok=ds3231 ? (chip_weekday>=1 && chip_weekday<=7) : chip_weekday<=6;
    wire date_ok=calendar_valid_ymd(year,month,day) && week_ok;
    wire [31:0] read_date_with_week={year,month,day,(ds3231 ? chip_weekday-8'd1 : chip_weekday)};
    wire [23:0] clock_plus_one = {
        requested_time[15:0] == 16'h5959 ? increment_bcd(requested_time[23:16], 8'h23) :
                                          requested_time[23:16],
        requested_time[7:0] == 8'h59 ? increment_bcd(requested_time[15:8], 8'h59) :
                                      requested_time[15:8],
        increment_bcd(requested_time[7:0], 8'h59)};

    task automatic publish_rtc(input logic valid);
        rtc_sample <= 1;
        time_valid <= valid;
        calendar_valid <= valid && date_ok;
        if (valid) time_bcd <= read_time;
        if (date_ok) rtc_date <= {year, {rtc_bytes[47], month[6:0]}, day};
        rtc_wait <= RTC_W'(RTC_REFRESH_MS);
        state <= IDLE;
    endtask

    wire verified_time = time_ok && (read_time == requested_time || read_time == clock_plus_one);
    wire cross_midnight=requested_time==24'h235959 && read_time==24'h000000;
    wire [31:0] date_expected=cross_midnight ? calendar_next(requested_date) : requested_date;
    wire verified_clock=verified_time && (!requested_calendar ||
                        (date_ok && !rtc_bytes[47] && !(cross_midnight && requested_date[31:8]==24'h991231) &&
                         read_date_with_week==date_expected));

    // 单一主状态机显式列出每个 I2C 事务的等待和下一步，避免多个记录同时访问总线。
    // waiting 表示请求已受理但尚未完成；poll_timeout 会复位底层事务并回到可重试状态。
    always @(posedge clk) begin
        if (rst) begin
            state <= LOAD_A;
            ms_count <= 0;
            rtc_wait <= 0;
            save_wait <= 0;
            poll_elapsed <= 0;
            waiting <= 0;
            pending <= 0;
            journal_accessible <= 0;
            desired_scene <= `SCENE_NORMAL;
            a <= 0;
            b <= 0;
            new_record <= 0;
            current_page <= 1;
            write_page <= 0;
            sequence_id <= 8'hFF;
            read_a_ok <= 0;
            read_b_ok <= 0;
            boot_done <= 0;
            restore_valid <= 0;
            restore_scene <= `SCENE_NORMAL;
            scene_profiles <= FACTORY_PROFILES;
            store_error <= 0; store_reason <= 0;
            time_valid <= 0;
            time_bcd <= 0;
            rtc_sample <= 0;
            calendar_valid <= 0;
            rtc_date <= 0;
            timer_table <= 0;
            desired_table <= 0;
            timer_a <= 0;
            timer_b <= 0;
            timer_record <= 0;
            timer_page <= 1;
            timer_accessible <= 0;
            timer_read_a_ok <= 0;
            timer_read_b_ok <= 0;
            timer_dirty <= 0;
            timer_sequence <= 8'hFF;
            clock_pending <= 0;
            requested_calendar<=0;requested_date<=0;
            clock_done <= 0;
            clock_ok <= 0;
            timer_done<=0;timer_ok<=0;
            requested_time <= 0;
            rtc_snapshot <= 0;
            rtc_status <= 0;
            read_clock_ok <= 0;
            check_time_write <= 0;
            table_backoff <= 0;
            tune_pending <= 0;
            tune_frame <= 0;
            tune_restore_valid <= 0;
            tune_restore_values <= 0;
            tune_write_done <= 0;
            tune_write_ok <= 0;
        end else begin
            timer_done<=0;
            restore_valid <= 0;
            rtc_sample <= 0;
            clock_done <= 0;
            tune_restore_valid <= 0;
            tune_write_done <= 0;
            ms_count <= tick_ms ? '0 : ms_count + 1'b1;
            if (tick_ms) begin
                if (rtc_wait != 0) rtc_wait <= rtc_wait - 1'b1;
                if (save_wait != 0) save_wait <= save_wait - 1'b1;
                if (table_backoff != 0) table_backoff <= table_backoff - 1'b1;
            end
            if (!polling) poll_elapsed <= 0;
            else if (!poll_timeout) poll_elapsed <= poll_elapsed + 1'b1;
            if (poll_timeout) waiting <= 0;
            if (request && ready) waiting <= 1;
            if (done) waiting <= 0;

            case (state)
                LOAD_A: if (done) begin
                    read_a_ok <= ok;
                    a <= data;
                    state <= LOAD_B;
                end
                LOAD_B: if (done) begin
                    read_b_ok <= ok;
                    b <= data;
                    state <= SELECT_RECORD;
                end
                SELECT_RECORD: begin
                    boot_done <= 1;
                    store_error <= !(read_a_ok && read_b_ok);
                    store_reason <= (read_a_ok && read_b_ok) ? 0 : 1;
                    journal_accessible <= read_a_ok && read_b_ok;
                    if (a_valid || b_valid) begin
                        current_page <= choose_b;
                        sequence_id <= selected[15:8];
                        scene_profiles <= selected[111:24];
                        restore_scene <= selected[18:16];
                        restore_valid <= !boot_done;
                    end else if (read_a_ok && read_b_ok) begin
                        // 只有 I²C 读取成功后，才应用并写入默认工作场景，避免通信失败误覆盖记录。
                        restore_valid <= !boot_done;
                        restore_scene <= `SCENE_NORMAL;
                        pending <= 1;
                    end
                    state <= !boot_done && ENABLE_TUNING ? TUNE_LOAD :
                             !boot_done && ENABLE_SCHEDULE ? TIMER_LOAD_A : IDLE;
                end
                IDLE: begin
                    if (ENABLE_SCHEDULE && clock_pending) begin
                        clock_pending <= 0;
                        calendar_valid <= 0;
                        time_valid <= 0;
                        rtc_sample <= 1;
                        state <= SET_CLOCK;
                    end else if (ENABLE_TUNING && tune_pending) begin
                        tune_pending <= 0;
                        state <= TUNE_WRITE;
                    end else if (journal_accessible && pending && save_wait == 0) begin
                        new_record <= {crc16(payload), payload};
                        write_page <= !current_page;
                        pending <= 0;
                        state <= WRITE_PAGE;
                    end else if (boot_done && !journal_accessible && save_wait == 0) begin
                        // 两页读取都有响应前，保持上一份有效页内容不变。
                        save_wait <= 8'd200;
                        state <= LOAD_A;
                    end else if (rtc_wait == 0) state <= READ_RTC;
                    else if (ENABLE_SCHEDULE && !timer_accessible && table_backoff == 0) begin
                        table_backoff <= 8'd200;
                        state <= TIMER_LOAD_A;
                    end else if (ENABLE_SCHEDULE && timer_accessible && timer_dirty && table_backoff == 0) begin
                        timer_record <= {timer_crc(timer_payload), timer_payload};
                        timer_dirty <= 0;
                        state <= TIMER_WRITE;
                    end
                end
                READ_RTC, CHECK_CLOCK: if (done) begin
                    if (ds3231) begin
                        rtc_snapshot <= data[55:0];
                        read_clock_ok <= ok;
                        check_time_write <= state == CHECK_CLOCK;
                        state <= READ_RTC_STATUS;
                    end else begin
                        publish_rtc(time_ok);
                        if (state == CHECK_CLOCK) begin
                            clock_done <= 1;
                            clock_ok <= verified_clock;
                        end
                    end
                end
                READ_RTC_STATUS, VERIFY_RTC_OSF: if (done) begin
                    if (state == READ_RTC_STATUS && check_time_write && verified_clock && ok && data[7]) begin
                        rtc_status <= data[7:0];
                        state <= CLEAR_RTC_OSF;
                    end else begin
                        publish_rtc(time_ok && ok && !data[7]);
                        if (check_time_write) begin
                            clock_done <= 1;
                            clock_ok <= verified_clock && ok && !data[7];
                        end
                    end
                end
                CLEAR_RTC_OSF: if (done) begin
                    if (ok) state <= VERIFY_RTC_OSF;
                    else begin
                        publish_rtc(1'b0);
                        clock_done <= 1;
                        clock_ok <= 0;
                    end
                end
                SET_CLOCK: if (done) begin
                    if (ok) state <= CHECK_CLOCK;
                    else begin
                        clock_done <= 1;
                        clock_ok <= 0;
                        state <= IDLE;
                    end
                end
                TIMER_LOAD_A: if (done) begin
                    timer_a <= data;
                    timer_read_a_ok <= ok;
                    state <= TIMER_LOAD_B;
                end
                TIMER_LOAD_B: if (done) begin
                    timer_b <= data;
                    timer_read_b_ok <= ok;
                    state <= TIMER_SELECT;
                end
                TIMER_SELECT: begin
                    timer_accessible <= timer_read_a_ok && timer_read_b_ok;
                    if (timer_a_valid || timer_b_valid) begin
                        timer_page <= choose_timer_b;
                        timer_sequence <= selected_timer[15:8];
                        timer_table <= selected_timer[72:16];
                    end
                    if (!(timer_read_a_ok && timer_read_b_ok)) begin store_error <= 1; store_reason <= 1; end
                    state <= IDLE;
                end
                TIMER_WRITE: if (done) begin
                    if (ok) begin
                        state <= TIMER_WAIT;
                    end else begin
                        timer_done<=1;timer_ok<=0;
                        store_error<=1; store_reason <= 2;
                        timer_dirty <= 1;
                        table_backoff <= 8'd200;
                        state <= IDLE;
                    end
                end
                TIMER_WAIT: begin
                    if (poll_timeout) begin
                        timer_done<=1;timer_ok<=0;
                        store_error<=1; store_reason <= 3; timer_dirty <= 1; table_backoff <= 200;
                        state <= IDLE;
                    end else if (done && ok) state <= TIMER_VERIFY;
                end
                TIMER_VERIFY: if (done) begin
                    timer_done<=1;timer_ok<=ok && data==timer_record;
                    if (ok && data == timer_record) begin
                        timer_page <= !timer_page;
                        timer_sequence <= timer_record[15:8];
                        timer_table <= timer_record[72:16];
                        store_error <= 0; store_reason <= 0;
                    end else begin
                        store_error<=1; store_reason <= (ok ? 5 : 4);
                        timer_dirty <= 1;
                        table_backoff <= 8'd200;
                    end
                    state <= IDLE;
                end
                TUNE_LOAD: if (done) begin
                    if (ok && good_tune_record(data)) begin
                        tune_restore_values <= {data[79:56],restore_fan_tune(data[55:32]),data[31:8]};
                        tune_restore_valid <= 1;
                    end
                    state <= ENABLE_SCHEDULE ? TIMER_LOAD_A : IDLE;
                end
                TUNE_WRITE: if (done) begin
                    if (ok) begin
                        state <= TUNE_WAIT;
                    end else begin
                        tune_write_done <= 1;
                        tune_write_ok <= 0;
                        state <= IDLE;
                    end
                end
                TUNE_WAIT: begin
                    if (poll_timeout) begin
                        tune_write_done <= 1; tune_write_ok <= 0;
                        state <= IDLE;
                    end else if (done && ok) state <= TUNE_VERIFY;
                end
                TUNE_VERIFY: if (done) begin
                    tune_write_done <= 1;
                    tune_write_ok <= ok && data == tune_frame && good_tune_record(data) && valid_fan_tune(data[55:32]);
                    state <= IDLE;
                end
                WRITE_PAGE: if (done) begin
                    if (ok) begin
                        state <= WRITE_WAIT;
                    end else begin
                        store_error<=1; store_reason <= 2;
                        pending <= 1;
                        save_wait <= 8'd200;
                        state <= IDLE;
                    end
                end
                WRITE_WAIT: begin
                    if (poll_timeout) begin
                        store_error<=1; store_reason <= 3; pending <= 1; save_wait <= 200;
                        state <= IDLE;
                    end else if (done && ok) state <= VERIFY;
                end
                VERIFY: if (done) begin
                    if (ok && data == new_record) begin
                        current_page <= write_page;
                        sequence_id <= new_record[15:8];
                        store_error <= 0; store_reason <= 0;
                    end else begin
                        store_error<=1; store_reason <= (ok ? 5 : 4);
                        pending <= 1;
                        save_wait <= 8'd200;
                    end
                    state <= IDLE;
                end
                default: state <= LOAD_A;
            endcase

            if (ENABLE_TUNING && tune_write && !tune_pending && !tune_io && state != TUNE_WAIT) begin
                if (valid_fan_tune(tune_write_values[47:24])) begin
                    tune_frame <= {timer_crc({tune_write_values, 8'hD3}), tune_write_values, 8'hD3};
                    tune_pending <= 1;
                end else begin
                    // Never overwrite a valid record with equal/zero/inverted fan gears.
                    tune_write_done <= 1;
                    tune_write_ok <= 0;
                end
            end
            if (ENABLE_SCHEDULE && table_save) begin
                desired_table <= table_edit;
                timer_dirty <= 1;
            end
            if (ENABLE_SCHEDULE && clock_save && !clock_pending &&
                state != SET_CLOCK && state != CHECK_CLOCK && valid_time(clock_edit) &&
                (calendar_write!==1'b1 || date_weekday_valid(date_edit))) begin
                requested_time <= clock_edit;
                requested_calendar <= calendar_write===1'b1;
                requested_date <= date_edit;
                clock_pending <= 1;
            end

            // 前一次写入忙时，暂存最新已完成场景，待存储空闲后继续处理。
            if (save_valid && save_scene <= 7) begin
                pending <= 1;
                desired_scene <= save_scene;
            end
        end
    end
endmodule
