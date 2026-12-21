// ============================================================================
// 答辩导读：SSD1309 四线 SPI 后端，完成 OLED 命令或数据字节的串行发送。
// 信号分工：CS_N 低有效，DC=0 表示命令、DC=1 表示显存数据，MOSI 最高位先发。
// 位级时序：采用模式 0，SCK 空闲为低；RISE 前数据已稳定，FALL 后移位并准备下一位。
// 忙闲握手：ready && valid 时锁存 value/is_data，8 位发送完成后拉高 CS_N 并返回 IDLE。
// 设计价值：与 ST7920 后端保持一致的 valid/ready/is_data 接口，使 panel_lcd 无需改变画面生成算法。
// 验证入口：tb_panel_oled 检查命令/数据选择、字节顺序和 OLED 首帧。
// ============================================================================
`timescale 1ns/1ps

// 四线 SPI 模式 0；每次时钟上升沿前后，DC 与数据都保持稳定。
module ssd1309_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer LCD_SCK_HZ = 500_000
) (
    input wire clk, rst, valid, is_data,
    input wire [7:0] value,
    output wire ready,
    output reg cs_n, sck, dc,
    output wire mosi
);
    localparam integer HALF = (CLK_HZ + 2*LCD_SCK_HZ-1)/(2*LCD_SCK_HZ);
    localparam integer W = $clog2(HALF+1);
    typedef enum logic [1:0] {IDLE, RISE, FALL, HOLD} state_t;
    state_t state;
    reg [W-1:0] remaining;
    reg [7:0] shifter;
    reg [2:0] bit_index;
    assign ready = state == IDLE && !rst;
    assign mosi = shifter[7];
    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            cs_n <= 1;
            sck <= 0;
            dc <= 0;
            remaining <= 0;
            shifter <= 0;
            bit_index <= 0;
        end else if (remaining != 0) remaining <= remaining - 1'b1;
        else case (state)
            IDLE: if (valid) begin
                shifter <= value;
                dc <= is_data;
                cs_n <= 0;
                bit_index <= 7;
                remaining <= W'(HALF-1);
                state <= RISE;
            end
            RISE: begin
                sck <= 1;
                remaining <= W'(HALF-1);
                state <= FALL;
            end
            FALL: begin
                sck <= 0;
                remaining <= W'(HALF-1);
                if (bit_index == 0) state <= HOLD;
                else begin
                    shifter <= {shifter[6:0], 1'b0};
                    bit_index <= bit_index - 1'b1;
                    state <= RISE;
                end
            end
            HOLD: begin cs_n <= 1; state <= IDLE; end
            default: state <= IDLE;
        endcase
    end
endmodule
