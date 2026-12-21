`timescale 1ns / 1ps
// I2C 总线仲裁：EEPROM（A）优先于 RTC（B），一次只授权一个客户端
// 客户端各自实例化 i2c_master，将其 req 与 grant 相与；两个主机均为开漏，未授权的保持释放
// M5 增补：GAP_CYCLES > 0 时，两次事务之间插入总线空闲间隔，避免 1MHz 仿真下
//           从机模型来不及识别 STOP->START（默认 0，保持 M3 行为不变）
module bus_arbiter #(
    parameter integer GAP_CYCLES = 0
)(
    input  wire clk,
    input  wire rst_n,

    input  wire req_a,
    input  wire done_a,
    input  wire req_b,
    input  wire done_b,

    output reg  grant_a,
    output reg  grant_b
);

    reg [7:0] gap_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            grant_a <= 1'b0;
            grant_b <= 1'b0;
            gap_cnt <= 8'd0;
        end else begin
            if (grant_a && done_a) begin
                grant_a <= 1'b0;
                gap_cnt <= 8'd0;
            end
            if (grant_b && done_b) begin
                grant_b <= 1'b0;
                gap_cnt <= 8'd0;
            end

            if (!grant_a && !grant_b) begin
                if (req_a || req_b) begin
                    if (gap_cnt >= GAP_CYCLES[7:0]) begin
                        if (req_a) begin
                            grant_a <= 1'b1;
                        end else begin
                            grant_b <= 1'b1;
                        end
                        gap_cnt <= 8'd0;
                    end else begin
                        gap_cnt <= gap_cnt + 8'd1;
                    end
                end else begin
                    gap_cnt <= 8'd0;
                end
            end else begin
                gap_cnt <= 8'd0;
            end
        end
    end

endmodule
