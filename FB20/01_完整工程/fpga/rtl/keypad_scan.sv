// ============================================================================
// 答辩导读：4x4 矩阵键盘扫描器，把行列触点转换成与语音共用的一组六位命令码。
// 扫描过程：逐行输出有效电平并采样四列，拼成 16 位按键帧；未选行在板级顶层保持高阻。
// 跨域与去抖：列输入先双触发同步，再要求完整按键帧连续稳定多个扫描周期，滤除触点抖动。
// 单键原则：只有 one-hot 按键帧才映射命令，多键同时按下不触发，避免行列鬼键造成误控制。
// 事件规则：一次稳定按下只发一个 key_valid，释放后解除 held；指定按键持续保持才发 key_long。
// 参数化：扫描率、去抖帧数、长按时间和键值表均可配置，运行时调参只改变去抖门限。
// 验证入口：tb_keypad_scan 覆盖抖动、释放、非法多键、短按和长按。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

module keypad_scan #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer ROW_HZ = `PANEL_KEY_ROW_HZ,
    parameter integer HOLD_FRAMES = (ROW_HZ * `PANEL_KEY_HOLD_MS + 3999) / 4000,
    parameter bit USE_RUNTIME_TUNING = 0,
    parameter bit REPEAT_NAV = 0,
    parameter integer DEBOUNCE_FRAMES = `PANEL_KEY_DEBOUNCE_FRAMES,
    parameter logic [95:0] COMMANDS = `PANEL_KEY_COMMANDS,
    parameter logic [3:0] HOLD_INDEX = `PANEL_KEY_HOLD_INDEX
) (
    input logic clk, rst,
    input logic [3:0] col_n,
    input logic [7:0] tune_debounce,
    output logic [3:0] row_drive_low,
    output logic key_valid, key_long,
    output logic [5:0] key_cmd
);
    // 板级顶层将被选中的行拉低，其余行保持高阻，避免行间短接。
    localparam integer ROW_CYCLES = CLK_HZ < ROW_HZ ? 1 : CLK_HZ / ROW_HZ;
    localparam integer WIDTH = ROW_CYCLES <= 1 ? 1 : $clog2(ROW_CYCLES);
    (* ASYNC_REG = "TRUE" *) logic [3:0] cols_meta, cols_sync;
    logic [WIDTH-1:0] cycle;
    logic [1:0] row;
    logic [11:0] first_rows;
    logic [15:0] candidate;
    logic [2:0] stable_frames;
    wire [2:0] stable_limit = USE_RUNTIME_TUNING ? 3'(tune_debounce - 1'b1) : 3'(DEBOUNCE_FRAMES - 1);
    logic held;
    localparam integer HOLD_W = $clog2(HOLD_FRAMES + 1);
    logic [HOLD_W-1:0] hold_count;
    wire [15:0] frame = {~cols_sync, first_rows};
    localparam integer FIRST_REPEAT=(ROW_HZ*350+3999)/4000;
    localparam integer NEXT_REPEAT=(ROW_HZ*90+3999)/4000;
    reg [$clog2(FIRST_REPEAT+2)-1:0] repeat_frames;
    wire repeated_direction = (frame==16'h0002 || frame==16'h0010 || frame==16'h0040 || frame==16'h0200);

    function automatic logic [5:0] command(input logic [15:0] keys);
        command = 0;
        if (keys != 0 && (keys & (keys - 1'b1)) == 0)
            for (integer i = 0; i < 16; i++)
                if (keys[i]) command = COMMANDS[6*i +: 6];
    endfunction
    assign row_drive_low = rst ? 4'd0 : (4'b0001 << row);

    always_ff @(posedge clk) begin
        cols_meta <= col_n;
        cols_sync <= cols_meta;
        if (rst) begin
            cycle <= 0;
            row <= 0;
            first_rows <= 0;
            candidate <= 0;
            stable_frames <= 0;
            held <= 0;
            key_cmd <= 0;
            key_valid <= 0;
            key_long <= 0;
            hold_count <= 0;
            repeat_frames <= 0;
        end else begin
            key_valid <= 0;
            key_long <= 0;
            if (cycle == ROW_CYCLES - 1) begin
                cycle <= 0;
                row <= row + 1'b1;
                case (row)
                    0: first_rows[3:0] <= ~cols_sync;
                    1: first_rows[7:4] <= ~cols_sync;
                    2: first_rows[11:8] <= ~cols_sync;
                    default: begin
                        if (REPEAT_NAV && held && frame==candidate && repeated_direction) begin
                            if (repeat_frames>1) repeat_frames<=repeat_frames-1'b1;
                            else begin key_long<=1;repeat_frames<=NEXT_REPEAT;end
                        end else repeat_frames<=FIRST_REPEAT;
                        if (!REPEAT_NAV && held && frame == (16'h0001 << HOLD_INDEX) && frame == candidate) begin
                            if (hold_count < HOLD_FRAMES) hold_count <= hold_count + 1'b1;
                            if (hold_count == HOLD_FRAMES - 1) key_long <= 1;
                        end else hold_count <= 0;
                        if (frame != candidate) begin
                            candidate <= frame;
                            stable_frames <= 1;
                        end else if (stable_frames < stable_limit) begin
                            stable_frames <= stable_frames + 1'b1;
                        end else if (frame == 0) begin
                            held <= 0;
                        end else if (!held && command(frame) != 0) begin
                            held <= 1;
                            key_cmd <= command(frame);
                            key_valid <= 1;
                        end
                    end
                endcase
            end else cycle <= cycle + 1'b1;
        end
    end
endmodule
