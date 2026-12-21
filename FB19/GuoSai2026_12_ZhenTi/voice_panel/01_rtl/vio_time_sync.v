`timescale 1ns / 1ps
// JTAG/VIO 授时接口（M9 扩展）
// 说明：
//   1. VIO 输出为 BSCAN 时钟域，进入系统时钟前做两级同步
//   2. commit 上升沿产生 1 拍 set_req，时分秒取同步后的稳定值
//   3. 范围校验由 system_core 完成；本模块只做跨时钟域与边沿检测
module vio_time_sync (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  vio_hour,
    input  wire [7:0]  vio_min,
    input  wire [7:0]  vio_sec,
    input  wire        vio_commit,
    output reg         set_req,
    output reg  [7:0]  set_hour,
    output reg  [7:0]  set_min,
    output reg  [7:0]  set_sec
);

    (* ASYNC_REG = "TRUE" *) reg [7:0] h_s0, h_s1;
    (* ASYNC_REG = "TRUE" *) reg [7:0] m_s0, m_s1;
    (* ASYNC_REG = "TRUE" *) reg [7:0] s_s0, s_s1;
    (* ASYNC_REG = "TRUE" *) reg       c_s0, c_s1, c_s2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            h_s0 <= 8'd0; h_s1 <= 8'd0;
            m_s0 <= 8'd0; m_s1 <= 8'd0;
            s_s0 <= 8'd0; s_s1 <= 8'd0;
            c_s0 <= 1'b0; c_s1 <= 1'b0; c_s2 <= 1'b0;
            set_req  <= 1'b0;
            set_hour <= 8'd0;
            set_min  <= 8'd0;
            set_sec  <= 8'd0;
        end else begin
            h_s0 <= vio_hour; h_s1 <= h_s0;
            m_s0 <= vio_min;  m_s1 <= m_s0;
            s_s0 <= vio_sec;  s_s1 <= s_s0;
            c_s0 <= vio_commit; c_s1 <= c_s0; c_s2 <= c_s1;

            set_req <= c_s1 && !c_s2;   // 上升沿单周期
            if (c_s1 && !c_s2) begin
                set_hour <= h_s1;
                set_min  <= m_s1;
                set_sec  <= s_s1;
            end
        end
    end

endmodule
