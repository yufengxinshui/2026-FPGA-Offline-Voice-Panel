// ============================================================================
// 答辩导读：RTC 定时调度器，将三条定时记录转换为场景事件和提前提示音。
// 时间采样：每次接收完整 BCD 时间/日期快照，只有秒数连续且间隔不超过 MAX_STEP_SECONDS 才参与命中判决。
// 命中规则：跨分钟进入设定时刻时触发；同一时刻多条记录命中只执行编号最小的一条。
// 防重复：fired 与 last_date 共同抑制同日重复执行，日期变化后允许下一天再次触发。
// 跳变处理：校时、RTC 失效或时间大幅跳变会重新建立参考，不补执行断电期间的历史任务。
// 提前提示：目标前一分钟的最后 10 秒生成倒计时，可配置长提示和最后三秒短提示。
// 验证入口：tb_panel_schedule 覆盖跨分钟、跨日、同时命中、重复抑制和时间跳变。
// ============================================================================
`timescale 1ns/1ps

// 每次处理一份完整 RTC 时间快照；遇到时间不连续则重新建立参考，避免补执行历史任务。
// 每条记录按使能、两位场景编号、BCD 小时、BCD 分钟的顺序打包。
module panel_schedule #(
    parameter integer MAX_STEP_SECONDS = 3,
    parameter bit LONG_WARNING = 1,
    parameter bit FINAL_SHORT_WARNINGS = 1
) (
    input logic clk, rst, rtc_sample, rtc_ok, reseed,
    input logic [23:0] time_bcd,
    input logic [23:0] rtc_date,
    input logic [56:0] timer_table,
    output logic scheduled_valid,
    output logic [2:0] scheduled_scene,
    output logic [2:0] scheduled_devices,
    output logic [17:0] scheduled_device_cmds,
    output logic [4:0] scheduled_label_action,
    output logic [3:0] seconds_left,
    output logic [1:0] warning_beep
);
`include "home8_timer_actions.svh"
    logic have_previous;
    logic [23:0] previous_time, previous_date;
    logic [23:0] last_date [0:2];
    logic [15:0] fired_minute [0:2];
    logic [2:0] fired;
    logic [3:0] next_warning;
    logic [2:0] due;
    logic [4:0] due_action,next_warning_action,selected_action;
    logic [2:0] due_device;
    logic [17:0] due_device_cmds;
    logic [15:0] selected_hm;
    logic [15:0] this_minute, prev_minute, following_minute;
    logic [6:0] this_second, prev_second;
    logic [6:0] elapsed;
    logic continuous_sample;

    function automatic [6:0] decimal_second(input [7:0] bcd);
        decimal_second = 7'(bcd[7:4]) * 7'd10 + 7'(bcd[3:0]);
    endfunction

    function automatic [15:0] next_minute(input [15:0] hm);
        if (hm == 16'h2359) next_minute = 0;
        else if (hm[7:0] == 8'h59)
            next_minute = {hm[15:8] + (hm[11:8] == 9 ? 8'd7 : 8'd1), 8'd0};
        else next_minute = hm + (hm[3:0] == 9 ? 16'd7 : 16'd1);
    endfunction

    always_comb begin
        this_minute = time_bcd[23:8];
        prev_minute = previous_time[23:8];
        following_minute = next_minute(prev_minute);
        this_second = decimal_second(time_bcd[7:0]);
        prev_second = decimal_second(previous_time[7:0]);
        elapsed = 0;
        if (this_minute == prev_minute && rtc_date == previous_date && this_second > prev_second)
            elapsed = this_second - prev_second;
        else if (this_minute == following_minute &&
                 ((this_minute == 0) != (rtc_date == previous_date)))
            elapsed = 7'd60 - prev_second + this_second;
        // 只接受间隔在允许范围内的连续时间采样；校时和大幅跳变不补执行旧任务。
        continuous_sample = have_previous && elapsed != 0 && elapsed <= MAX_STEP_SECONDS;
        due = 0;
        due_action=0;due_device=0;due_device_cmds=0;next_warning_action=0;
        next_warning = 0;
        // Lowest slot chooses scene (exclusive) or multi-device batch.
        for(integer slot=2;slot>=0;slot--)begin
            selected_hm=home8_timer_hm(timer_table[19*slot +:19]);
            selected_action=home8_timer_action(timer_table[19*slot +:19]);
            if(timer_table[19*slot+18] && selected_action<=27)begin
                if(continuous_sample && this_minute!=prev_minute && this_minute==selected_hm &&
                   (!fired[slot] || last_date[slot]!=rtc_date || fired_minute[slot]!=selected_hm))begin
                    due[slot]=1;due_action=selected_action;
                    if(selected_action>=8)begin
                        due_device[slot]=1;
                        due_device_cmds[6*slot +:6]=home8_timer_device_cmd(selected_action);
                    end
                end
                if(next_minute(this_minute)==selected_hm && this_second>=50 &&
                   (this_minute==16'h2359 || !fired[slot] || last_date[slot]!=rtc_date || fired_minute[slot]!=selected_hm))begin
                    next_warning=4'(7'd60-this_second);
                    next_warning_action=selected_action;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            have_previous <= 0;
            previous_time <= 0;
            previous_date <= 0;
            fired <= 0;
            for (integer slot = 0; slot < 3; slot++)begin last_date[slot]<=0;fired_minute[slot]<=0;end
            scheduled_valid <= 0;
            scheduled_scene<=0;scheduled_devices<=0;scheduled_device_cmds<=0;scheduled_label_action<=0;
            seconds_left <= 0;
            warning_beep <= 0;
        end else begin
            scheduled_valid<=0;scheduled_devices<=0;
            warning_beep <= 0;
            // 校时重新建立参考或 RTC 数据无效时取消预告，等待下一份有效时间。
            if (reseed || (rtc_sample && !rtc_ok)) begin
                have_previous <= 0;
                seconds_left <= 0;
            end else if (rtc_sample) begin
                have_previous <= 1;
                previous_time <= time_bcd;
                previous_date <= rtc_date;
                seconds_left <= next_warning;
                if(next_warning!=0)scheduled_label_action<=next_warning_action;
                if (continuous_sample && next_warning != 0) begin
                    if (LONG_WARNING && next_warning >= 7 && (seconds_left == 0 || seconds_left > 10))
                        warning_beep <= 3;
                    else if (FINAL_SHORT_WARNINGS && next_warning <= 3 && next_warning != seconds_left)
                        warning_beep <= 1;
                end
                // 发布一个周期的场景请求；同次命中的记录同时标记，避免下一次轮询重复触发。
                if (due != 0) begin
                    scheduled_label_action<=due_action;
                    if(due_action<8)begin scheduled_valid<=1;scheduled_scene<=due_action[2:0];end
                    else begin scheduled_devices<=due_device;scheduled_device_cmds<=due_device_cmds;end
                    for (integer slot = 0; slot < 3; slot++) if (due[slot]) begin
                        fired[slot] <= 1;
                        last_date[slot] <= rtc_date;
                        fired_minute[slot]<=this_minute;
                    end
                end
            end
        end
    end
endmodule
