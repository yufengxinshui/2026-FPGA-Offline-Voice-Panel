// ============================================================================
// 答辩导读：KEY0 运行时调参页，管理 PWM 档位、语音增益/灵敏度及键盘去抖九项参数。
// 数据格式：九个字段各 8 位打包进 72 位总线，tune_field 作为索引，tune_value 取出当前字段。
// 编辑约束：两档构建跳过第三档；风扇相邻占空比必须严格递增，合法修改才预览。
// 双份状态：tune_values 是当前预览值，saved_values 是最后有效值；退出未保存编辑时恢复 saved_values。
// 保存握手：tune_write 只表示提交请求，必须等待存储层写回校验后的 tune_write_done/tune_write_ok。
// 语音联动：增益或灵敏度变化时发出 voice_reconfigure，使语音链路按新参数重新初始化。
// 答辩重点：区分“立即预览”和“持久保存”，保存期间锁存数据并禁止继续编辑，避免界面与写入内容不一致。
// 验证入口：tb_panel_tuning 覆盖上下限、退出回退、恢复出厂和保存成功/失败。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module panel_tuning #(
    parameter integer FAN_LEVELS = `PANEL_FAN_LEVELS,
    parameter logic [71:0] FACTORY = `PANEL_TUNE_DEFAULT(FAN_LEVELS)
) (
    input logic clk, rst, key0_event, key_valid,
    input logic [5:0] key_cmd,
    input logic tune_restore_valid, tune_write_done, tune_write_ok,
    input logic [71:0] tune_restore_values,
    output logic [71:0] tune_values, tune_write_values,
    output logic tune_active, tune_write, voice_reconfigure,
    output logic [3:0] tune_field,
    output logic [1:0] tune_status,
    output wire [7:0] tune_value
);
    logic [71:0] saved_values;
    wire save_pending = tune_status == 1;
    // 九个字段按每字段八位打包；当前字段值通过索引直接切片。
    assign tune_value = tune_values[8*tune_field +: 8];

    function automatic [3:0] next_field(input [3:0] current, input bit ascending);
        if (ascending) begin
            if (current == 8) next_field = 0;
            else if (FAN_LEVELS == 2 && current == 4) next_field = 6;
            else next_field = current + 1'b1;
        end else begin
            if (current == 0) next_field = 8;
            else if (FAN_LEVELS == 2 && current == 6) next_field = 4;
            else next_field = current - 1'b1;
        end
    endfunction

    wire [7:0] lower = tune_field == 8 ? 8'd2 : tune_field == 6 ? 8'd10 :
                       tune_field == 7 ? 8'd16 : 8'd1;
    localparam integer DEBOUNCE_MAX = `PANEL_KEY_ROW_HZ / 800 - 1 < 8 ?
                                      `PANEL_KEY_ROW_HZ / 800 - 1 : 8;
    wire [7:0] upper = tune_field == 8 ? 8'(DEBOUNCE_MAX) : tune_field == 6 ? 8'd40 :
                       tune_field == 7 ? 8'd85 : 8'd100;

    // The neighboring gear is an exclusive limit. Keep one percentage point
    // between gears so both live preview and newly saved D3 tables stay valid.
    wire [7:0] fan_below = tune_field == 4 ? tune_values[31:24] : tune_values[39:32];
    wire [7:0] fan_above = tune_field == 3 ? tune_values[39:32] : tune_values[47:40];
    wire dec_order_ok = !(tune_field==4 || (FAN_LEVELS==3 && tune_field==5)) ||
                        tune_value > fan_below + 8'd1;
    wire inc_order_ok = !(tune_field==3 || (FAN_LEVELS==3 && tune_field==4)) ||
                        tune_value + 8'd1 < fan_above;

    always_ff @(posedge clk) begin
        if (rst) begin
            tune_values <= FACTORY;
            saved_values <= FACTORY;
            tune_write_values <= FACTORY;
            tune_active <= 0;
            tune_write <= 0;
            voice_reconfigure <= 0;
            tune_field <= 0;
            tune_status <= 0;
        end else begin
            tune_write <= 0;
            voice_reconfigure <= 0;
            // 启动恢复优先于编辑；存储层已校验记录，当前值和已保存值一起更新。
            if (tune_restore_valid) begin
                tune_values <= tune_restore_values;
                saved_values <= tune_restore_values;
                voice_reconfigure <= tune_values[63:48] != tune_restore_values[63:48];
            // 提交写请求不等于保存成功，必须等待存储层写入并读回校验的完成通知。
            end else if (tune_write_done && save_pending) begin
                tune_status <= tune_write_ok ? 2'd2 : 2'd3;
                if (tune_write_ok) saved_values <= tune_write_values;
            end else if (!save_pending) begin
                // KEY0 或取消键退出时丢弃未保存改动；进入时从第一个字段开始。
                if (key0_event || (tune_active && key_valid && key_cmd == `CMD_CANCEL)) begin
                    tune_active <= !tune_active;
                    tune_status <= 0;
                    if (tune_active) begin
                        tune_values <= saved_values;
                        voice_reconfigure <= tune_values[63:48] != saved_values[63:48];
                    end else tune_field <= 0;
                end else if (tune_active && key_valid) begin
                    case (key_cmd)
                        `CMD_LIGHT_UP, `CMD_LIGHT_DOWN:
                            tune_field <= next_field(tune_field, key_cmd == `CMD_LIGHT_DOWN);
                        `CMD_FAN_UP, `CMD_FAN_DOWN: begin
                            if ((key_cmd == `CMD_FAN_UP && tune_value < upper && inc_order_ok) ||
                                (key_cmd == `CMD_FAN_DOWN && tune_value > lower && dec_order_ok)) begin
                                tune_values[8*tune_field +: 8] <= key_cmd == `CMD_FAN_UP ?
                                                                   tune_value + 1'b1 : tune_value - 1'b1;
                                voice_reconfigure <= tune_field == 6 || tune_field == 7;
                                tune_status <= 0;
                            end
                        end
                        `CMD_SLEEP: begin
                            tune_values <= FACTORY;
                            voice_reconfigure <= tune_values[63:48] != FACTORY[63:48];
                            tune_status <= 0;
                        end
                        `CMD_AWAY: begin
                            // 锁存本次提交内容，等待期间禁止编辑，避免写入数据与界面显示混杂。
                            tune_write_values <= tune_values;
                            tune_write <= 1;
                            tune_status <= 1;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule

