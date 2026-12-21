`timescale 1ns / 1ps
// 灯光档位控制器：0~2 档（关/中/亮），边界饱和（DEV-01）
// 同时到达加/减脉冲时不改变档位（避免竞态歧义）
module light_level_ctrl (
    input  wire       sys_clk,
    input  wire       sys_rst_n,
    input  wire       inc_pulse,
    input  wire       dec_pulse,
    output reg  [1:0] level
);

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            level <= 2'd0;
        end else if (inc_pulse && !dec_pulse) begin
            if (level < 2'd2) begin
                level <= level + 2'd1;
            end
        end else if (dec_pulse && !inc_pulse) begin
            if (level > 2'd0) begin
                level <= level - 2'd1;
            end
        end
    end

endmodule
