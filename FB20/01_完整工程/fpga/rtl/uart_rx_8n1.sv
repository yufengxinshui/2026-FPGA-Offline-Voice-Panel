// ============================================================================
// 8N1 UART 接收器：用于 ASR-PRO 5.0 的 3.3V TTL 串口。
// 起始位在下降沿后半个位宽处复核，数据位在每位中心采样，停止位必须为高。
// 只产生单周期 data_valid；帧错误单独打一拍，便于适配器统计坏帧。
// ============================================================================
`timescale 1ns/1ps

module uart_rx_8n1 #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD = 115_200
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx,
    output reg        data_valid,
    output reg  [7:0] data,
    output reg        frame_error
);
    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;
    localparam integer HALF_BIT = CLKS_PER_BIT / 2;
    localparam integer COUNT_W = $clog2(CLKS_PER_BIT + 1);
    localparam [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

    (* ASYNC_REG = "TRUE" *) reg [1:0] rx_sync;
    reg [1:0] state;
    reg [COUNT_W-1:0] count;
    reg [2:0] bit_index;
    reg [7:0] shift;

    wire rx_level = rx_sync[1];

    always @(posedge clk) begin
        if (rst) begin
            rx_sync <= 2'b11;
            state <= IDLE;
            count <= 0;
            bit_index <= 0;
            shift <= 0;
            data <= 0;
            data_valid <= 0;
            frame_error <= 0;
        end else begin
            rx_sync <= {rx_sync[0], rx};
            data_valid <= 0;
            frame_error <= 0;
            case (state)
                IDLE: begin
                    count <= 0;
                    bit_index <= 0;
                    if (!rx_level) state <= START;
                end
                START: begin
                    // 半个位宽后仍为低，确认是起始位而不是毛刺。
                    if (count == HALF_BIT - 1) begin
                        count <= 0;
                        if (!rx_level) state <= DATA;
                        else state <= IDLE;
                    end else count <= count + 1'b1;
                end
                DATA: begin
                    // 每位中心采样，低位先收。
                    if (count == CLKS_PER_BIT - 1) begin
                        count <= 0;
                        shift <= {rx_level, shift[7:1]};
                        if (bit_index == 3'd7) state <= STOP;
                        else bit_index <= bit_index + 1'b1;
                    end else count <= count + 1'b1;
                end
                STOP: begin
                    if (count == CLKS_PER_BIT - 1) begin
                        count <= 0;
                        if (rx_level) begin
                            data <= shift;
                            data_valid <= 1'b1;
                        end else frame_error <= 1'b1;
                        state <= IDLE;
                    end else count <= count + 1'b1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
