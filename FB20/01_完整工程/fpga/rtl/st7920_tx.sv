// ============================================================================
// 答辩导读：ST7920 串行传输后端，把上层一个字节封装成芯片要求的 24 位串行帧。
// 帧结构：命令使用 F8 同步头，数据使用 FA 同步头，随后发送高半字节+四个零、低半字节+四个零。
// 位级时序：CS 高有效，最高位先发；HALF_CYCLES 控制 SCK 半周期，lcd_sid 在上升沿前保持稳定。
// 忙闲握手：valid 只在 ready 时受理，24 位发送完成后拉低 CS，ready 在指令等待结束后恢复。
// 指令等待：普通命令预留 100 us，清屏和归位预留 2.5 ms，防止下一条命令覆盖尚未执行完的操作。
// 验证入口：tb_panel_lcd 检查串行帧、忙闲握手和完整刷屏流程。
// ============================================================================
`timescale 1ns/1ps

// 只写 ST7920 串行接口；CS 高有效，最高位先发，SCK 上升沿采样。
module st7920_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer LCD_SCK_HZ = 500_000
) (
    input  wire clk, rst,
    input  wire valid, is_data,
    input  wire [7:0] value,
    output wire ready,
    output reg lcd_cs, lcd_sck,
    output wire lcd_sid
);
    localparam integer HALF_CYCLES = (CLK_HZ + 2*LCD_SCK_HZ - 1) / (2*LCD_SCK_HZ);
    localparam integer CMD_CYCLES = (CLK_HZ + 9_999) / 10_000; // 等待 100 微秒。
    localparam integer CLEAR_CYCLES = (CLK_HZ + 399) / 400; // 清屏等待 2.5 毫秒。
    localparam integer MAX_CYCLES = CLEAR_CYCLES > HALF_CYCLES ? CLEAR_CYCLES : HALF_CYCLES;
    localparam integer TIMER_W = $clog2(MAX_CYCLES + 1);
    typedef enum logic [2:0] {IDLE, RISE, FALL, HOLD, EXECUTE} state_t;
    state_t state;
    reg [TIMER_W-1:0] remaining;
    reg [23:0] shifter;
    reg [4:0] bits_left;
    reg slow_command;
    assign ready = state == IDLE && !rst;
    assign lcd_sid = shifter[23];

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            lcd_cs <= 0;
            lcd_sck <= 0;
            remaining <= 0;
            shifter <= 0;
            bits_left <= 0;
            slow_command <= 0;
        end else if (remaining != 0) begin
            remaining <= remaining - 1'b1;
        end else case (state)
            IDLE: if (valid) begin
                shifter <= {is_data ? 8'hFA : 8'hF8, value[7:4], 4'd0, value[3:0], 4'd0};
                slow_command <= !is_data && (value == 8'h01 || value == 8'h02);
                bits_left <= 5'd24;
                lcd_cs <= 1;
                remaining <= TIMER_W'(HALF_CYCLES - 1);
                state <= RISE;
            end
            RISE: begin
                lcd_sck <= 1;
                remaining <= TIMER_W'(HALF_CYCLES - 1);
                state <= FALL;
            end
            FALL: begin
                lcd_sck <= 0;
                remaining <= TIMER_W'(HALF_CYCLES - 1);
                bits_left <= bits_left - 1'b1;
                if (bits_left == 1) state <= HOLD;
                else begin
                    shifter <= {shifter[22:0], 1'b0};
                    state <= RISE;
                end
            end
            HOLD: begin
                lcd_cs <= 0;
                remaining <= slow_command ? TIMER_W'(CLEAR_CYCLES - 1) : TIMER_W'(CMD_CYCLES - 1);
                state <= EXECUTE;
            end
            EXECUTE: state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule
