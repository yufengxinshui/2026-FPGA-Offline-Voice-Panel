`timescale 1ns / 1ps
// 插座/继电器输出（M5 逻辑占位）
// 说明：relay_out 寄存输出，上电默认 0（断）；实物继电器 3.3V 触发与默认态 M7 实测
module socket_ctrl (
    input  wire clk,
    input  wire rst_n,
    input  wire socket_on,
    output reg  relay_out
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            relay_out <= 1'b0;
        end else begin
            relay_out <= socket_on;
        end
    end

endmodule
