`timescale 1ns / 1ps
// 4x4 矩阵键盘模型：行输出被扫描拉低时，按下的键把对应列拉低
// pressed[15:0] 位序：bit[r*4+c] = 第 r 行第 c 列按下
// 不包含抖动；抖动/长按由 testbench 驱动 pressed 实现
module model_keypad_4x4 (
    input  wire [3:0]  row,
    input  wire [15:0] pressed,
    output reg  [3:0]  col
);

    integer r;
    integer c;

    always @(*) begin
        col = 4'b1111;
        for (r = 0; r < 4; r = r + 1) begin
            if (!row[r]) begin
                for (c = 0; c < 4; c = c + 1) begin
                    if (pressed[r * 4 + c]) begin
                        col[c] = 1'b0;
                    end
                end
            end
        end
    end

endmodule
