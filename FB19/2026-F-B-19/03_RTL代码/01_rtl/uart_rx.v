`timescale 1ns / 1ps
// UART 接收（8N1，低位先发），用于 PC 授时（M9 扩展）
// 说明：
//   1. 输入两级同步，检测起始位下降沿
//   2. 起始位中心对齐后，每 BIT_CYC 个时钟采样一次，共 8 位数据 + 1 位停止
//   3. 停止位为 1 时输出 1 拍 rx_valid；否则丢弃本字节
//   4. 仅用于 9600 等低速授时，不追求高波特率
module uart_rx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 9600
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,
    output reg        rx_valid,
    output reg  [7:0] rx_data
);

    localparam integer BIT_CYC = CLK_HZ / BAUD;
    localparam integer HALF_CYC = BIT_CYC / 2;

    reg [1:0]  rx_sync;
    reg [2:0]  state;
    reg [15:0] cnt;
    reg [2:0]  bit_idx;
    reg [7:0]  shift;

    localparam [2:0] S_IDLE  = 3'd0;
    localparam [2:0] S_START = 3'd1;
    localparam [2:0] S_DATA  = 3'd2;
    localparam [2:0] S_STOP  = 3'd3;

    wire rx_bit = rx_sync[1];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_sync  <= 2'b11;
            rx_valid <= 1'b0;
            rx_data  <= 8'd0;
            state    <= S_IDLE;
            cnt      <= 16'd0;
            bit_idx  <= 3'd0;
            shift    <= 8'd0;
        end else begin
            rx_sync  <= {rx_sync[0], rx};
            rx_valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (!rx_bit) begin
                        cnt   <= 16'd0;
                        state <= S_START;
                    end
                end

                S_START: begin
                    if (cnt >= HALF_CYC - 1) begin
                        cnt <= 16'd0;
                        if (!rx_bit) begin
                            bit_idx <= 3'd0;
                            state   <= S_DATA;
                        end else begin
                            state <= S_IDLE;      // 毛刺
                        end
                    end else begin
                        cnt <= cnt + 16'd1;
                    end
                end

                S_DATA: begin
                    if (cnt >= BIT_CYC - 1) begin
                        cnt      <= 16'd0;
                        shift    <= {rx_bit, shift[7:1]};
                        bit_idx  <= bit_idx + 3'd1;
                        if (bit_idx >= 3'd7)
                            state <= S_STOP;
                    end else begin
                        cnt <= cnt + 16'd1;
                    end
                end

                S_STOP: begin
                    if (cnt >= BIT_CYC - 1) begin
                        cnt <= 16'd0;
                        if (rx_bit) begin
                            rx_valid <= 1'b1;
                            rx_data  <= shift;
                        end
                        state <= S_IDLE;
                    end else begin
                        cnt <= cnt + 16'd1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
