// ============================================================================
// 答辩导读：键盘设置交互状态机，用于编辑三条定时记录和 RTC 时间。
// 页面划分：INACTIVE 为普通控制，TIMER 编辑定时，CLOCK 编辑时间，CHECK 显示校时写回结果。
// 编辑模型：setup_slot 选择记录，setup_field 选择时/分/秒，edit_time 保存当前编辑副本而非直接改硬件。
// BCD 处理：change_bcd 在合法范围内循环加减，并处理 09->10、19->20 等压缩 BCD 进位。
// 保存机制：table_save/clock_save 为单周期请求；只有存储层完成写入和校验后才返回 clock_done/clock_ok。
// 交互安全：取消只退出页面，不发布保存；普通控制命令由上层在设置期间隔离，避免误动作。
// 验证入口：tb_panel_setup 覆盖字段切换、BCD 边界、保存、取消和校时结果。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"

module panel_setup #(parameter bit OLED_KEYPAD = 0, parameter integer FAN_LEVELS = 3) (
    input logic clk, rst, key_valid, key_long,
    input logic [5:0] key_cmd,
    input logic time_valid, clock_done, clock_ok,
    input logic [23:0] time_bcd,
    input logic [56:0] timer_table,
    output logic [1:0] setup_mode, setup_slot, setup_field,
    output logic [23:0] setup_time, clock_edit,
    output logic [1:0] setup_scene,
    output logic [4:0] setup_target,
    output logic setup_enabled, table_save, clock_save, review_enter,
    output logic [56:0] table_edit
);
`include "home8_timer_actions.svh"
    logic [2:0] confirm_clock_status;
    logic [23:0] edit_time;
    logic [1:0] limit_field;
    localparam [1:0] INACTIVE = 0, TIMER = 1, CLOCK = 2, CHECK = 3;

    function automatic [7:0] change_bcd(input [7:0] value, limit, input logic up);
        if (up) change_bcd = value == limit ? 0 : value + (value[3:0] == 9 ? 8'd7 : 8'd1);
        else change_bcd = value == 0 ? limit : value - (value[3:0] == 0 ? 8'd7 : 8'd1);
    endfunction

    // The five-bit decoded action is the only authoritative draft target.
    // Legacy setup_scene remains a compatibility view, never a writer.
    assign setup_scene = setup_target[1:0];
    function automatic [4:0] scene_next(input [4:0] a);
        scene_next = a >= (OLED_KEYPAD ? 5'd7 : 5'd2) ? 5'd0 : a + 5'd1;
    endfunction
    function automatic [4:0] action_step(input [4:0] a,input bit up);
        if (up) action_step = a>=27 ? 5'd0 :
                      (FAN_LEVELS==2 && a==18) ? 5'd20 : a+5'd1;
        else action_step = a==0 || a>27 ? 5'd27 :
                      (FAN_LEVELS==2 && a==20) ? 5'd18 : a-5'd1;
    endfunction
    assign limit_field = setup_mode == TIMER ? 1 : 2;
    assign setup_time = setup_mode == CHECK ? {21'd0, confirm_clock_status} : edit_time;

    task automatic load_slot(input logic [1:0] id);
        setup_slot <= id;
        setup_enabled<=timer_table[19*id+18];
        setup_target<=home8_timer_action(timer_table[19*id +:19]);
        edit_time[23:8]<=home8_timer_hm(timer_table[19*id +:19]);
        edit_time[7:0] <= 0;
    endtask

    always_ff @(posedge clk) begin
        if (rst) begin
            setup_mode <= INACTIVE;
            setup_slot <= 0;
            setup_field <= 0;
            edit_time <= 0;
            clock_edit <= 0;
            setup_target<=0;
            setup_enabled <= 0;
            table_edit <= 0;
            table_save <= 0;
            clock_save <= 0;
            review_enter <= 0;
            confirm_clock_status <= 0;
        end else begin
            table_save <= 0;
            clock_save <= 0;
            review_enter <= 0;
            // Three private FPGA routes from validated D5 voice editor frames.
            // Enter the timer editor directly and apply only the named draft edit.
            if (OLED_KEYPAD && key_valid && key_cmd>=6'd60 && key_cmd<=6'd62) begin
                if (setup_mode != TIMER) begin
                    setup_mode <= TIMER;
                    setup_field <= 0;
                    load_slot(setup_slot);
                    if(key_cmd==6'd60)setup_enabled<=!timer_table[19*setup_slot+18];
                    if(key_cmd==6'd61 && home8_timer_action(timer_table[19*setup_slot +:19])<8)
                        setup_target<=scene_next(home8_timer_action(timer_table[19*setup_slot +:19]));
                end else if(key_cmd==6'd60)setup_enabled<=!setup_enabled;
                else if(key_cmd==6'd61 && setup_target<8)setup_target<=scene_next(setup_target);
                else setup_field<=0;
            end else if (setup_mode == INACTIVE) begin
                if (OLED_KEYPAD && key_valid && key_cmd==`CMD_SLEEP) begin
                    setup_mode<=CLOCK;setup_field<=0;edit_time<=time_valid ? time_bcd : 0;
                end else if (key_long) begin
                    setup_mode <= TIMER;
                    setup_field <= 0;
                    load_slot(0);
                end
            end else if (setup_mode == CHECK) begin
                if (clock_done) confirm_clock_status <= clock_ok ? 3'd1 : 3'd2;
                if (key_valid && confirm_clock_status != 0) setup_mode <= INACTIVE;
            end else if (key_valid) begin
                case (key_cmd)
                    `CMD_LIGHT_UP: setup_field <= setup_field == 0 ? limit_field : setup_field - 1'b1;
                    `CMD_LIGHT_DOWN: setup_field <= setup_field == limit_field ? 0 : setup_field + 1'b1;
                    `CMD_FAN_UP, `CMD_FAN_DOWN: case (setup_field)
                        0: edit_time[23:16] <= change_bcd(edit_time[23:16], 8'h23, key_cmd == `CMD_FAN_UP);
                        1: edit_time[15:8] <= change_bcd(edit_time[15:8], 8'h59, key_cmd == `CMD_FAN_UP);
                        2: edit_time[7:0] <= change_bcd(edit_time[7:0], 8'h59, key_cmd == `CMD_FAN_UP);
                        default: ;
                    endcase
                    `CMD_SOCKET_TOGGLE: if (setup_mode == TIMER) load_slot(setup_slot == 0 ? 2 : setup_slot - 1'b1);
                    `CMD_LIGHT_OFF: if (setup_mode == TIMER) load_slot(setup_slot == 2 ? 0 : setup_slot + 1'b1);
                    `CMD_FAN_OFF: if (setup_mode == TIMER) setup_enabled <= !setup_enabled;
                    `CMD_SOCKET_OFF: if (setup_mode == TIMER && setup_target<8) setup_target <= scene_next(setup_target);
                    `CMD_OPEN: if (OLED_KEYPAD && setup_mode == TIMER && setup_target<8) setup_target <= setup_target==0 ? 5'd7 : setup_target-5'd1;
                    // Private OLED editor commands, not device-control or ASR opcodes.
                    6'd58: if (OLED_KEYPAD && setup_mode == TIMER) setup_target <= action_step(setup_target,1'b0);
                    6'd59: if (OLED_KEYPAD && setup_mode == TIMER) setup_target <= action_step(setup_target,1'b1);
                    `CMD_NORMAL: begin
                        setup_mode <= TIMER;
                        setup_field <= 0;
                        load_slot(setup_slot);
                    end
                    `CMD_SLEEP: begin
                        setup_mode <= CLOCK;
                        setup_field <= 0;
                        edit_time <= time_valid ? time_bcd : 0;
                    end
                    `CMD_AWAY: if (setup_mode == CLOCK) begin
                        clock_save <= 1;
                        clock_edit <= edit_time;
                        confirm_clock_status <= 0;
                        setup_mode <= CHECK;
                    end else if(setup_target<=27 && (FAN_LEVELS==3 || setup_target!=19))begin
                        case (setup_slot)
                            0: table_edit <= {timer_table[56:19], home8_timer_pack(setup_enabled,setup_target,edit_time[23:8])};
                            1: table_edit <= {timer_table[56:38], home8_timer_pack(setup_enabled,setup_target,edit_time[23:8]), timer_table[18:0]};
                            default: table_edit <= {home8_timer_pack(setup_enabled,setup_target,edit_time[23:8]), timer_table[37:0]};
                        endcase
                        table_save <= 1;
                        setup_mode <= INACTIVE;
                    end
                    `CMD_SOCKET_ON: begin
                        review_enter <= 1;
                        setup_mode <= INACTIVE;
                    end
                    `CMD_CANCEL: setup_mode <= INACTIVE;
                    default: ;
                endcase
            end
        end
    end
endmodule
