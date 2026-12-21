`timescale 1ns / 1ps
// RTC 定时配置控制（M9-RTC）：设置页按键捕获、影子值、保存/放弃、当前有效配置
// 依据：m9_rtc_work_book.md §5.1/§6；interface.md §13.3
// 说明：
//   1. 正常态按 C 进入设置页（定时子页）；设置页按键只编辑影子值，不产生设备命令
//   2. 设置页内按 0 切换到「时间」校时子页：编辑当前 RTC 时分秒，* 直接写 RTC
//   3. 定时子页：1/2 小时、3/A 分钟 ±1、6/B 分钟 ±10、4/5 秒、7 使能、8 场景、
//      * 保存、#/C 放弃
//   4. 校时子页：1/2 小时、3/A 分钟 ±1、6/B 分钟 ±10、4/5 秒、* 写入 RTC 并退出、
//      #/C 放弃
//   5. 设置页打开期间 schedule_inhibit=1，调度器取消预告/倒计时并重建基线
//   6. EEPROM 保存失败不伪报成功：有效配置保留供本次运行，save_error 由系统提示
module rtc_config_ctrl (
    input  wire        clk,
    input  wire        rst_n,

    // 键盘事件（key_id = row*4 + col）
    input  wire        key_event,
    input  wire [3:0]  key_id,

    // EEPROM v3 装载
    input  wire        load_valid,
    input  wire        load_enable,
    input  wire [7:0]  load_hour,
    input  wire [7:0]  load_min,
    input  wire [7:0]  load_sec,
    input  wire [1:0]  load_scene,

    // 当前 RTC 时间（校时子页初值）
    input  wire [7:0]  rtc_hour_bcd,
    input  wire [7:0]  rtc_min_bcd,
    input  wire [7:0]  rtc_sec_bcd,

    // EEPROM 保存结果
    input  wire        save_done,
    input  wire        save_error,

    // 设置页与调度禁止
    output reg         settings_active,
    output wire        cal_active,        // 校时子页显示/占优先级
    output wire        schedule_inhibit,

    // 当前有效配置
    output reg         cfg_enable,
    output reg  [7:0]  cfg_hour,
    output reg  [7:0]  cfg_min,
    output reg  [7:0]  cfg_sec,
    output reg  [1:0]  cfg_scene,

    // 影子值（供 UI 显示）
    output reg         edit_enable,
    output reg  [7:0]  edit_hour,
    output reg  [7:0]  edit_min,
    output reg  [7:0]  edit_sec,
    output reg  [1:0]  edit_scene,

    // 校时影子值（供 UI 显示）
    output reg  [7:0]  cal_hour,
    output reg  [7:0]  cal_min,
    output reg  [7:0]  cal_sec,

    // 配置更新事件（单周期）
    output reg         cfg_change,

    // RTC 校时写请求（单周期，快照）
    output reg         rtc_set_req,
    output reg  [7:0]  rtc_set_hour,
    output reg  [7:0]  rtc_set_min,
    output reg  [7:0]  rtc_set_sec,

    // EEPROM 保存请求与快照
    output reg         save_req,
    output reg         save_enable,
    output reg  [7:0]  save_hour,
    output reg  [7:0]  save_min,
    output reg  [7:0]  save_sec,
    output reg  [1:0]  save_scene
);

    // 物理键位：1 2 3 A / 4 5 6 B / 7 8 9 C / * 0 # D
    localparam [3:0] KEY_1    = 4'd0;
    localparam [3:0] KEY_2    = 4'd1;
    localparam [3:0] KEY_3    = 4'd2;
    localparam [3:0] KEY_A    = 4'd3;
    localparam [3:0] KEY_4    = 4'd4;
    localparam [3:0] KEY_5    = 4'd5;
    localparam [3:0] KEY_6    = 4'd6;    // 分钟 +10
    localparam [3:0] KEY_B    = 4'd7;    // 分钟 -10
    localparam [3:0] KEY_7    = 4'd8;
    localparam [3:0] KEY_8    = 4'd9;
    localparam [3:0] KEY_0    = 4'd13;
    localparam [3:0] KEY_C    = 4'd11;
    localparam [3:0] KEY_STAR = 4'd12;
    localparam [3:0] KEY_HASH = 4'd14;

    localparam [7:0] DEF_ENABLE = 8'd1;
    localparam [7:0] DEF_HOUR   = 8'd22;
    localparam [7:0] DEF_MIN    = 8'd0;
    localparam [7:0] DEF_SEC    = 8'd0;
    localparam [1:0] DEF_SCENE  = 2'd1;

    reg      saving;
    reg      cal_mode;
    reg      load_valid_d;
    reg      save_done_d;
    reg      save_error_d;
    wire     load_rise = load_valid && !load_valid_d;
    // eeprom_store 的 save_done/save_error 是保持电平，只有上升沿代表本次保存结束；
    // 用边沿清 saving，避免上一次结果电平把新一次保存锁提前清掉
    wire     save_result_rise = (save_done && !save_done_d) ||
                                (save_error && !save_error_d);

    assign schedule_inhibit = settings_active;
    assign cal_active       = settings_active && cal_mode;

    // BCD -> 二进制（<60）
    function [7:0] bcd2bin;
        input [7:0] b;
        begin
            bcd2bin = ({4'd0, b[7:4]} * 8'd10) + {4'd0, b[3:0]};
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            settings_active <= 1'b0;
            cal_mode        <= 1'b0;
            saving          <= 1'b0;
            load_valid_d    <= 1'b0;
            save_done_d     <= 1'b0;
            save_error_d    <= 1'b0;

            cfg_enable      <= DEF_ENABLE[0];
            cfg_hour        <= DEF_HOUR;
            cfg_min         <= DEF_MIN;
            cfg_sec         <= DEF_SEC;
            cfg_scene       <= DEF_SCENE;

            edit_enable     <= DEF_ENABLE[0];
            edit_hour       <= DEF_HOUR;
            edit_min        <= DEF_MIN;
            edit_sec        <= DEF_SEC;
            edit_scene      <= DEF_SCENE;

            cal_hour        <= DEF_HOUR;
            cal_min         <= DEF_MIN;
            cal_sec         <= DEF_SEC;

            cfg_change      <= 1'b0;
            rtc_set_req     <= 1'b0;
            rtc_set_hour    <= DEF_HOUR;
            rtc_set_min     <= DEF_MIN;
            rtc_set_sec     <= DEF_SEC;
            save_req        <= 1'b0;
            save_enable     <= DEF_ENABLE[0];
            save_hour       <= DEF_HOUR;
            save_min        <= DEF_MIN;
            save_sec        <= DEF_SEC;
            save_scene      <= DEF_SCENE;
        end else begin
            cfg_change  <= 1'b0;
            rtc_set_req <= 1'b0;
            save_req    <= 1'b0;
            load_valid_d <= load_valid;
            save_done_d  <= save_done;
            save_error_d <= save_error;

            // 保存结束（成功或失败）释放保存锁；失败时有效配置不回退
            if (save_result_rise)
                saving <= 1'b0;

            if (load_rise) begin
                // EEPROM 装载完成：覆盖上电默认值，建立本次运行配置
                cfg_enable      <= load_enable;
                cfg_hour        <= load_hour;
                cfg_min         <= load_min;
                cfg_sec         <= load_sec;
                cfg_scene       <= load_scene;
                edit_enable     <= load_enable;
                edit_hour       <= load_hour;
                edit_min        <= load_min;
                edit_sec        <= load_sec;
                edit_scene      <= load_scene;
                settings_active <= 1'b0;
                cal_mode        <= 1'b0;
                cfg_change      <= 1'b1;
            end else if (key_event) begin
                if (!settings_active) begin
                    if (key_id == KEY_C) begin
                        // 进入定时设置页：影子值从当前有效配置复制
                        settings_active <= 1'b1;
                        cal_mode        <= 1'b0;
                        edit_enable     <= cfg_enable;
                        edit_hour       <= cfg_hour;
                        edit_min        <= cfg_min;
                        edit_sec        <= cfg_sec;
                        edit_scene      <= cfg_scene;
                    end
                end else begin
                    case (key_id)
                        KEY_0: begin
                            // 定时页 <-> 校时页切换；进入校时时从当前 RTC 时间取样
                            if (!cal_mode) begin
                                cal_mode <= 1'b1;
                                cal_hour <= bcd2bin(rtc_hour_bcd);
                                cal_min  <= bcd2bin(rtc_min_bcd);
                                cal_sec  <= bcd2bin(rtc_sec_bcd);
                            end else begin
                                cal_mode <= 1'b0;
                            end
                        end
                        KEY_1: begin
                            if (cal_mode)
                                cal_hour <= (cal_hour >= 8'd23) ? 8'd0 : (cal_hour + 8'd1);
                            else
                                edit_hour <= (edit_hour >= 8'd23) ? 8'd0 : (edit_hour + 8'd1);
                        end
                        KEY_2: begin
                            if (cal_mode)
                                cal_hour <= (cal_hour == 8'd0) ? 8'd23 : (cal_hour - 8'd1);
                            else
                                edit_hour <= (edit_hour == 8'd0) ? 8'd23 : (edit_hour - 8'd1);
                        end
                        KEY_3: begin
                            if (cal_mode)
                                cal_min <= (cal_min >= 8'd59) ? 8'd0 : (cal_min + 8'd1);
                            else
                                edit_min <= (edit_min >= 8'd59) ? 8'd0 : (edit_min + 8'd1);
                        end
                        KEY_A: begin
                            if (cal_mode)
                                cal_min <= (cal_min == 8'd0) ? 8'd59 : (cal_min - 8'd1);
                            else
                                edit_min <= (edit_min == 8'd0) ? 8'd59 : (edit_min - 8'd1);
                        end
                        KEY_4: begin
                            if (cal_mode)
                                cal_sec <= (cal_sec >= 8'd59) ? 8'd0 : (cal_sec + 8'd1);
                            else
                                edit_sec <= (edit_sec >= 8'd59) ? 8'd0 : (edit_sec + 8'd1);
                        end
                        KEY_5: begin
                            if (cal_mode)
                                cal_sec <= (cal_sec == 8'd0) ? 8'd59 : (cal_sec - 8'd1);
                            else
                                edit_sec <= (edit_sec == 8'd0) ? 8'd59 : (edit_sec - 8'd1);
                        end
                        KEY_6: begin
                            // 分钟 +10，按 60 循环；用于快速接近目标时刻
                            if (cal_mode)
                                cal_min <= (cal_min >= 8'd50) ? (cal_min - 8'd50)
                                                              : (cal_min + 8'd10);
                            else
                                edit_min <= (edit_min >= 8'd50) ? (edit_min - 8'd50)
                                                                : (edit_min + 8'd10);
                        end
                        KEY_B: begin
                            // 分钟 -10，按 60 循环
                            if (cal_mode)
                                cal_min <= (cal_min < 8'd10) ? (cal_min + 8'd50)
                                                             : (cal_min - 8'd10);
                            else
                                edit_min <= (edit_min < 8'd10) ? (edit_min + 8'd50)
                                                               : (edit_min - 8'd10);
                        end
                        KEY_7: begin
                            if (!cal_mode) edit_enable <= ~edit_enable;
                        end
                        KEY_8: begin
                            if (!cal_mode)
                                edit_scene <= (edit_scene == 2'd2) ? 2'd0 : (edit_scene + 2'd1);
                        end
                        KEY_STAR: begin
                            if (cal_mode) begin
                                // 校时：把影子值写入 RTC，退出设置页
                                rtc_set_hour    <= cal_hour;
                                rtc_set_min     <= cal_min;
                                rtc_set_sec     <= cal_sec;
                                rtc_set_req     <= 1'b1;
                                settings_active <= 1'b0;
                                cal_mode        <= 1'b0;
                            end else if (!saving) begin
                                // 保存中忽略再次保存，避免覆盖已发出的 EEPROM 快照
                                cfg_enable      <= edit_enable;
                                cfg_hour        <= edit_hour;
                                cfg_min         <= edit_min;
                                cfg_sec         <= edit_sec;
                                cfg_scene       <= edit_scene;
                                save_enable     <= edit_enable;
                                save_hour       <= edit_hour;
                                save_min        <= edit_min;
                                save_sec        <= edit_sec;
                                save_scene      <= edit_scene;
                                save_req        <= 1'b1;
                                cfg_change      <= 1'b1;
                                settings_active <= 1'b0;
                                saving          <= 1'b1;
                            end
                        end
                        KEY_HASH, KEY_C: begin
                            // 放弃修改：不更新有效配置、不写 EEPROM / RTC
                            settings_active <= 1'b0;
                            cal_mode        <= 1'b0;
                        end
                        default: begin
                            // 设置页未定义按键：忽略，不产生设备命令
                        end
                    endcase
                end
            end
        end
    end

endmodule
