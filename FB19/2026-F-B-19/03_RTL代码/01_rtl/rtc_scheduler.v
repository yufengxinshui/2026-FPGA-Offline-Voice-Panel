`timescale 1ns / 1ps
// RTC 定时调度器（M9-RTC）：每日单任务、10s 预告、到点请求保持、取消与异常恢复
// 依据：m9_rtc_work_book.md §2~§4；interface.md §13.2
// 说明：
//   1. 仅由合法 RTC 样本 sample_valid 驱动，不另建自由运行秒计数器
//   2. 活动窗口 [F-PREWARN_SEC, F+FIRE_LATE_SEC] 模 86400，支持跨午夜
//   3. scene_req 保持到 scene_accept；scene_id 在请求期间稳定
//   4. 首个有效样本、配置变化、进入设置、RTC 失效恢复只建基线，不补发预告/场景
module rtc_scheduler #(
    parameter integer PREWARN_SEC   = 10,
    parameter integer FIRE_LATE_SEC = 5
)(
    input  wire        clk,
    input  wire        rst_n,

    // RTC 样本（来自 pcf8563_rtc）
    input  wire        rtc_valid,
    input  wire        sample_valid,
    input  wire [7:0]  hour_bcd,
    input  wire [7:0]  min_bcd,
    input  wire [7:0]  sec_bcd,

    // 当前有效配置（来自 rtc_config_ctrl / EEPROM）
    input  wire        cfg_enable,
    input  wire [7:0]  cfg_hour,
    input  wire [7:0]  cfg_min,
    input  wire [7:0]  cfg_sec,
    input  wire [1:0]  cfg_scene,
    input  wire        cfg_change,
    input  wire        time_set,       // RTC 校时完成：取消预告/倒计时并重建基线
    input  wire        schedule_inhibit,

    // 取消与场景接收握手
    input  wire        cancel_req,
    input  wire        scene_accept,

    // 输出
    output reg         prewarn_req,
    output reg         countdown_active,
    output reg  [3:0]  countdown_sec,
    output reg  [1:0]  countdown_scene,
    output reg         scene_req,
    output reg  [1:0]  scene_id
);

    // CANCELLED：用户取消，或首个有效样本已在迟到窗口而跳过本次
    localparam [1:0] ST_ARMED     = 2'd0;
    localparam [1:0] ST_WARNED    = 2'd1;
    localparam [1:0] ST_CANCELLED = 2'd2;
    localparam [1:0] ST_FIRED     = 2'd3;

    localparam [16:0] DAY_SEC    = 17'd86400;
    localparam [16:0] PREWARN_17 = PREWARN_SEC;
    localparam [16:0] LATE_17    = FIRE_LATE_SEC;

    // BCD 转二进制（10x = 8x + 2x，避免乘法器）
    function [7:0] bcd2bin;
        input [7:0] b;
        begin
            bcd2bin = ({4'd0, b[7:4]} << 3)
                    + ({4'd0, b[7:4]} << 1)
                    + {4'd0, b[3:0]};
        end
    endfunction

    // BCD 合法性：sample_valid 已由 pcf8563_rtc 保证，此处再做边界保护
    wire bcd_ok = (hour_bcd[7:4] <= 4'd9) && (hour_bcd[3:0] <= 4'd9) &&
                  (hour_bcd <= 8'h23) &&
                  (min_bcd[7:4] <= 4'd9) && (min_bcd[3:0] <= 4'd9) &&
                  (min_bcd <= 8'h59) &&
                  (sec_bcd[7:4] <= 4'd9) && (sec_bcd[3:0] <= 4'd9) &&
                  (sec_bcd <= 8'h59);

    wire [7:0] now_h = bcd2bin(hour_bcd);
    wire [7:0] now_m = bcd2bin(min_bcd);
    wire [7:0] now_s = bcd2bin(sec_bcd);

    // 当天秒数：h*3600 + m*60 + s，全部用移位/加法，避免乘法器
    wire [16:0] now_sec = ({9'd0, now_h} << 11)
                        + ({9'd0, now_h} << 10)
                        + ({9'd0, now_h} << 9)
                        + ({9'd0, now_h} << 4)
                        + ({9'd0, now_m} << 6)
                        - ({9'd0, now_m} << 2)
                        + {9'd0, now_s};

    // 配置合法性：非法配置不得进入调度
    wire cfg_range_ok = (cfg_hour <= 8'd23) && (cfg_min <= 8'd59) &&
                        (cfg_sec <= 8'd59) && (cfg_scene <= 2'd2);
    wire cfg_active   = cfg_enable && cfg_range_ok;

    wire [7:0] cfg_h = (cfg_hour <= 8'd23) ? cfg_hour : 8'd0;
    wire [7:0] cfg_m = (cfg_min  <= 8'd59) ? cfg_min  : 8'd0;
    wire [7:0] cfg_s = (cfg_sec  <= 8'd59) ? cfg_sec  : 8'd0;

    wire [16:0] target_sec = ({9'd0, cfg_h} << 11)
                           + ({9'd0, cfg_h} << 10)
                           + ({9'd0, cfg_h} << 9)
                           + ({9'd0, cfg_h} << 4)
                           + ({9'd0, cfg_m} << 6)
                           - ({9'd0, cfg_m} << 2)
                           + {9'd0, cfg_s};

    // 预告窗口 [F-10, F-1]，到点窗口 [F, F+2]；目标 00:00 的预告窗口在前一日
    wire [16:0] pre_sec  = (target_sec >= PREWARN_17) ? (target_sec - PREWARN_17)
                                                      : (target_sec + (DAY_SEC - PREWARN_17));
    wire [16:0] pre_end  = (target_sec == 17'd0) ? (DAY_SEC - 17'd1)
                                                 : (target_sec - 17'd1);
    wire [16:0] fire_end = target_sec + LATE_17;

    wire in_pre  = (now_sec >= pre_sec)  && (now_sec <= pre_end);
    wire in_fire = (now_sec >= target_sec) && (now_sec <= fire_end);

    // 倒计时用 18bit 中间量，避免跨午夜时 17bit 相加溢出
    wire [17:0] delta18 = (target_sec >= now_sec) ? (target_sec - now_sec)
                                                  : (target_sec + 18'd86400 - now_sec);

    reg [1:0] state;
    reg       baseline_pending;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state            <= ST_ARMED;
            baseline_pending <= 1'b1;
            prewarn_req      <= 1'b0;
            countdown_active <= 1'b0;
            countdown_sec    <= 4'd0;
            countdown_scene  <= 2'd0;
            scene_req        <= 1'b0;
            scene_id         <= 2'd0;
        end else begin
            prewarn_req <= 1'b0;

            // 接收确认优先：只有真正启动 RTC 场景时仲裁器才发 scene_accept
            if (scene_accept)
                scene_req <= 1'b0;

            if (!cfg_active) begin
                state            <= ST_ARMED;
                baseline_pending <= 1'b1;
                countdown_active <= 1'b0;
                countdown_sec    <= 4'd0;
                scene_req        <= 1'b0;
            end else if (schedule_inhibit) begin
                // 设置页打开：取消预告/倒计时与未接收请求
                state            <= ST_ARMED;
                baseline_pending <= 1'b1;
                countdown_active <= 1'b0;
                countdown_sec    <= 4'd0;
                scene_req        <= 1'b0;
            end else if (!rtc_valid) begin
                // 时间无效：清除预告/倒计时并重建基线；已锁存的到点请求保持
                state            <= ST_ARMED;
                baseline_pending <= 1'b1;
                countdown_active <= 1'b0;
                countdown_sec    <= 4'd0;
            end else if (cfg_change || time_set) begin
                // 配置变化或 RTC 校时：取消旧预告/倒计时并重建基线，不立即触发；
                // 已锁存的到点 scene_req 仍保持到 scene_accept（工作书 §4.3.5）
                state            <= ST_ARMED;
                baseline_pending <= 1'b1;
                countdown_active <= 1'b0;
                countdown_sec    <= 4'd0;
            end else begin
                if (cancel_req && state == ST_WARNED) begin
                    state            <= ST_CANCELLED;
                    countdown_active <= 1'b0;
                    countdown_sec    <= 4'd0;
                end else if (sample_valid && bcd_ok) begin
                    if (baseline_pending) begin
                        baseline_pending <= 1'b0;
                        if (in_pre && !scene_req) begin
                            // 首个有效样本已在预告窗口：等待到点，不补发预告
                            state            <= ST_WARNED;
                            countdown_active <= 1'b1;
                            countdown_sec    <= delta18[3:0];
                            countdown_scene  <= cfg_scene;
                        end else if (in_fire || scene_req) begin
                            // 已在到点迟到窗口或旧请求未接收：本次不补跑
                            state            <= ST_CANCELLED;
                            countdown_active <= 1'b0;
                            countdown_sec    <= 4'd0;
                        end else begin
                            state            <= ST_ARMED;
                            countdown_active <= 1'b0;
                            countdown_sec    <= 4'd0;
                        end
                    end else if (in_pre) begin
                        if (state == ST_ARMED && !scene_req) begin
                            prewarn_req      <= 1'b1;
                            state            <= ST_WARNED;
                            countdown_active <= 1'b1;
                            countdown_sec    <= delta18[3:0];
                            countdown_scene  <= cfg_scene;
                        end else if (state == ST_WARNED && !scene_req) begin
                            countdown_active <= 1'b1;
                            countdown_sec    <= delta18[3:0];
                            countdown_scene  <= cfg_scene;
                        end else begin
                            countdown_active <= 1'b0;
                        end
                    end else if (in_fire) begin
                        if (!scene_req && !scene_accept &&
                            (state == ST_WARNED || state == ST_ARMED)) begin
                            scene_req        <= 1'b1;
                            scene_id         <= cfg_scene;
                            state            <= ST_FIRED;
                            countdown_active <= 1'b0;
                            countdown_sec    <= 4'd0;
                        end else begin
                            countdown_active <= 1'b0;
                        end
                    end else begin
                        // 离开完整活动窗口：自动回 ARMED，为下一天重新武装
                        state            <= ST_ARMED;
                        countdown_active <= 1'b0;
                        countdown_sec    <= 4'd0;
                    end
                end
            end
        end
    end

endmodule
