// ============================================================================
// 答辩导读：ST7920 八位并行写后端，适用于 PSB 接高电平的 LCD12864 接线方式。
// 信号约定：RS 区分命令/数据，RW 固定为零表示只写，DB[7:0] 在一个字节传输期间保持有效。
// 写入时序：SETUP 先稳定 RS/DB -> ENABLE 拉高 E -> 拉低 E 完成锁存 -> EXECUTE 等待指令执行。
// 忙闲握手：ready 仅在 IDLE 且非复位时有效，valid 受理后整个写周期内不再接收新字节。
// 指令等待：普通命令与清屏/归位使用不同等待时间，兼顾刷新速度与控制器执行要求。
// 验证入口：由 panel_lcd 并行模式配置及显示测试覆盖。
// ============================================================================
`timescale 1ns/1ps

// PSB 拉高，使用八位并行写，RW 固定为零；按固定等待时间保证指令完成。
module st7920_parallel_tx #(
    parameter integer CLK_HZ = 50_000_000
) (
    input logic clk, rst, valid, is_data,
    input logic [7:0] value,
    output wire ready, lcd_rw,
    output logic lcd_rs, lcd_e,
    output logic [7:0] lcd_db
);
    localparam integer PULSE = (CLK_HZ + 999999) / 1000000;
    localparam integer NORMAL = (CLK_HZ + 9999) / 10000;
    localparam integer CLEAR = (CLK_HZ + 399) / 400;
    typedef enum logic [1:0] {IDLE, SETUP, ENABLE, EXECUTE} state_t;
    state_t state;
    logic [$clog2(CLEAR+1)-1:0] timer;
    logic slow_command;
    assign ready = state == IDLE && !rst;
    assign lcd_rw = 1'b0;
    always_ff @(posedge clk) begin
        if (rst) begin
            lcd_rs <= 0;
            lcd_e <= 0;
            lcd_db <= 0;
            slow_command <= 0;
            timer <= 0;
            state <= IDLE;
        end else if (timer != 0) timer <= timer - 1'b1;
        else case (state)
            IDLE: if (valid) begin
                lcd_rs <= is_data;
                lcd_db <= value;
                slow_command <= !is_data && (value == 8'h01 || value == 8'h02);
                timer <= PULSE - 1;
                state <= SETUP;
            end
            SETUP: begin
                lcd_e <= 1;
                timer <= PULSE - 1;
                state <= ENABLE;
            end
            ENABLE: begin
                lcd_e <= 0;
                timer <= (slow_command ? CLEAR : NORMAL) - 1;
                state <= EXECUTE;
            end
            EXECUTE: state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule

