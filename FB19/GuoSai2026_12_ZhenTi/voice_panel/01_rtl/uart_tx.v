`timescale 1ns / 1ps
// uart_tx：8N1 发送，参数化波特率（语音链路 115200）
module uart_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] tx_data,
    input  wire       tx_start,
    output wire       tx,
    output wire       tx_busy
);

    localparam integer BIT_CYC = CLK_HZ / BAUD;

    reg [9:0]  frame;
    reg [3:0]  bitpos;
    reg [15:0] cnt;
    reg        busy;

    assign tx      = busy ? frame[bitpos] : 1'b1;
    assign tx_busy = busy;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frame  <= 10'h3FF;
            bitpos <= 4'd0;
            cnt    <= 16'd0;
            busy   <= 1'b0;
        end else if (!busy) begin
            if (tx_start) begin
                frame  <= {1'b1, tx_data, 1'b0};
                bitpos <= 4'd0;
                cnt    <= 16'd0;
                busy   <= 1'b1;
            end
        end else begin
            if (cnt >= BIT_CYC - 1) begin
                cnt <= 16'd0;
                if (bitpos == 4'd9) begin
                    busy   <= 1'b0;
                    bitpos <= 4'd0;
                end else begin
                    bitpos <= bitpos + 4'd1;
                end
            end else begin
                cnt <= cnt + 16'd1;
            end
        end
    end
endmodule
