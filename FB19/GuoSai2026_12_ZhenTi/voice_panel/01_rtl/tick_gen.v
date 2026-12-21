`timescale 1ns / 1ps
// 统一节拍发生器：50MHz 单时钟域，产生 1ms / 1s 单周期使能
// 说明：全项目低速定时均以该使能为基准，不用分频时钟替代（interface.md §1）
module tick_gen #(
    parameter integer CLK_HZ = 50_000_000
)(
    input  wire clk,
    input  wire rst_n,
    output reg  tick_1ms,
    output reg  tick_1s
);

    localparam integer MS_DIV = CLK_HZ / 1000;

    reg [31:0] ms_cnt;
    reg [9:0]  ms_1000;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ms_cnt   <= 32'd0;
            ms_1000  <= 10'd0;
            tick_1ms <= 1'b0;
            tick_1s  <= 1'b0;
        end else begin
            tick_1ms <= 1'b0;
            tick_1s  <= 1'b0;

            if (ms_cnt >= (MS_DIV - 1)) begin
                ms_cnt   <= 32'd0;
                tick_1ms <= 1'b1;
                if (ms_1000 >= 10'd999) begin
                    ms_1000 <= 10'd0;
                    tick_1s <= 1'b1;
                end else begin
                    ms_1000 <= ms_1000 + 10'd1;
                end
            end else begin
                ms_cnt <= ms_cnt + 32'd1;
            end
        end
    end

endmodule
