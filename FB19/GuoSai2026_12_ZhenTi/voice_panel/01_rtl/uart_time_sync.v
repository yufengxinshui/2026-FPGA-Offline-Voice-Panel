`timescale 1ns / 1ps
// UART 授时帧解析（M9 扩展）：ASCII "T" + HHMMSS + "\n"（或 "\r"）
// 说明：
//   1. 仅接受 6 位十进制数字，收到回车/换行后输出 1 拍 set_req
//   2. 时 0~23、分/秒 0~59；非法帧静默丢弃
//   3. 1s 内无新字节自动复位帧解析，避免半帧卡死
module uart_time_sync #(
    parameter integer CLK_HZ = 50_000_000
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx_valid,
    input  wire [7:0] rx_data,
    output reg        set_req,
    output reg  [7:0] set_hour,
    output reg  [7:0] set_min,
    output reg  [7:0] set_sec
);

    localparam [2:0] S_WAIT = 3'd0;
    localparam [2:0] S_DATA = 3'd1;
    localparam [2:0] S_END  = 3'd2;

    reg [2:0]  state;
    reg [2:0]  idx;
    reg [7:0]  d0, d1, d2, d3, d4, d5;
    reg [31:0] idle_cnt;

    wire is_digit = (rx_data >= 8'h30) && (rx_data <= 8'h39);
    wire is_end   = (rx_data == 8'h0A) || (rx_data == 8'h0D);

    wire [7:0] hh = {4'd0, d0[3:0]} * 8'd10 + {4'd0, d1[3:0]};
    wire [7:0] mm = {4'd0, d2[3:0]} * 8'd10 + {4'd0, d3[3:0]};
    wire [7:0] ss = {4'd0, d4[3:0]} * 8'd10 + {4'd0, d5[3:0]};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_WAIT;
            idx      <= 3'd0;
            d0 <= 8'd0; d1 <= 8'd0; d2 <= 8'd0;
            d3 <= 8'd0; d4 <= 8'd0; d5 <= 8'd0;
            idle_cnt <= 32'd0;
            set_req  <= 1'b0;
            set_hour <= 8'd0;
            set_min  <= 8'd0;
            set_sec  <= 8'd0;
        end else begin
            set_req <= 1'b0;

            // 帧内超时复位
            if (rx_valid)
                idle_cnt <= 32'd0;
            else if (idle_cnt < CLK_HZ)
                idle_cnt <= idle_cnt + 32'd1;
            if (!rx_valid && (idle_cnt >= CLK_HZ) && (state != S_WAIT)) begin
                state <= S_WAIT;
                idx   <= 3'd0;
            end

            if (rx_valid) begin
                case (state)
                    S_WAIT: begin
                        if (rx_data == 8'h54) begin   // 'T'
                            state <= S_DATA;
                            idx   <= 3'd0;
                        end
                    end

                    S_DATA: begin
                        if (is_digit) begin
                            case (idx)
                                3'd0: d0 <= rx_data;
                                3'd1: d1 <= rx_data;
                                3'd2: d2 <= rx_data;
                                3'd3: d3 <= rx_data;
                                3'd4: d4 <= rx_data;
                                default: d5 <= rx_data;
                            endcase
                            if (idx >= 3'd5) begin
                                state <= S_END;
                            end else begin
                                idx <= idx + 3'd1;
                            end
                        end else begin
                            state <= S_WAIT;          // 非法字符，重新找帧头
                            idx   <= 3'd0;
                        end
                    end

                    S_END: begin
                        if (is_end) begin
                            // HH MM SS -> 二进制并校验
                            if ((hh <= 8'd23) && (mm <= 8'd59) && (ss <= 8'd59)) begin
                                set_hour <= hh;
                                set_min  <= mm;
                                set_sec  <= ss;
                                set_req  <= 1'b1;
                            end
                            state <= S_WAIT;
                            idx   <= 3'd0;
                        end else begin
                            state <= S_WAIT;
                            idx   <= 3'd0;
                        end
                    end

                    default: state <= S_WAIT;
                endcase
            end
        end
    end

endmodule
