// ============================================================================
// LD3320 SPI 帧引擎：普通事务为 24 位，FIFO 流事务为“写命令 + 地址 + 1..4 字节”。
// 两种事务都在同一状态机内完成，CS 在完整帧期间保持有效，结束后才产生完成脉冲。
// CPHA=0/1、CPOL=0/1 的采样和移位规则与原 24 位实现一致。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"

module ld3320_spi #(
    parameter integer HALF_CYCLES = 50,
    parameter bit CPOL = `PANEL_LD_CPOL,
    parameter bit CPHA = `PANEL_LD_CPHA,
    parameter logic [7:0] READ_BYTE = `PANEL_LD_SPI_READ,
    parameter logic [7:0] WRITE_BYTE = `PANEL_LD_SPI_WRITE
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        req_valid,
    output wire        req_ready,
    input  wire        req_read,
    input  wire [7:0]  req_addr,
    input  wire [7:0]  req_data,
    output reg         rsp_valid,
    output reg  [7:0]  rsp_data,
    input  wire        stream_valid,
    output wire        stream_ready,
    input  wire [7:0]  stream_addr,
    input  wire [31:0] stream_data,
    input  wire [2:0]  stream_len,
    output reg         stream_done,
    output reg         cs_n,
    output reg         sck,
    output wire        sdi,
    input  wire        sdo
);
    localparam integer TIMER_WIDTH = HALF_CYCLES > 1 ? $clog2(HALF_CYCLES) : 1;
    localparam [TIMER_WIDTH-1:0] HALF_LIMIT = TIMER_WIDTH'(HALF_CYCLES - 1);
    typedef enum logic [2:0] {IDLE, LEADING, TRAILING, HOLD_CS, GAP} state_t;
    state_t state;
    reg [TIMER_WIDTH-1:0] timer;
    reg [5:0] bit_index, last_bit;
    reg [47:0] tx_shift;
    reg [7:0] rx_shift;
    reg read_frame, stream_frame;

    // 常规请求优先；调用方在同一会话中只允许一种请求有效。
    assign req_ready = state == IDLE && !rst && !stream_valid;
    assign stream_ready = state == IDLE && !rst && !req_valid;
    assign sdi = tx_shift[47];

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            cs_n <= 1'b1;
            sck <= CPOL;
            rsp_valid <= 1'b0;
            stream_done <= 1'b0;
            rsp_data <= 8'd0;
            bit_index <= 0;
            last_bit <= 6'd23;
            tx_shift <= 0;
            rx_shift <= 0;
            read_frame <= 1'b0;
            stream_frame <= 1'b0;
            timer <= 0;
        end else begin
            rsp_valid <= 1'b0;
            stream_done <= 1'b0;
            if (state == IDLE) begin
                if (req_valid) begin
                    tx_shift <= {req_read ? READ_BYTE : WRITE_BYTE, req_addr,
                                 req_read ? 8'h00 : req_data, 24'd0};
                    read_frame <= req_read;
                    stream_frame <= 1'b0;
                    rx_shift <= 0;
                    bit_index <= 0;
                    last_bit <= 6'd23;
                    cs_n <= 1'b0;
                    state <= LEADING;
                end else if (stream_valid && stream_len >= 1 && stream_len <= 4) begin
                    case (stream_len)
                        1: tx_shift <= {WRITE_BYTE, stream_addr, stream_data[7:0], 24'd0};
                        2: tx_shift <= {WRITE_BYTE, stream_addr, stream_data[15:0], 16'd0};
                        3: tx_shift <= {WRITE_BYTE, stream_addr, stream_data[23:0], 8'd0};
                        default: tx_shift <= {WRITE_BYTE, stream_addr, stream_data};
                    endcase
                    read_frame <= 1'b0;
                    stream_frame <= 1'b1;
                    rx_shift <= 0;
                    bit_index <= 0;
                    last_bit <= 6'((stream_len + 2) * 8 - 1);
                    cs_n <= 1'b0;
                    state <= LEADING;
                end
            end else if (timer == HALF_LIMIT) begin
                timer <= 0;
                case (state)
                    LEADING: begin
                        if (!CPHA && read_frame && bit_index >= 16)
                            rx_shift <= {rx_shift[6:0], sdo};
                        if (CPHA && bit_index != 0) tx_shift <= {tx_shift[46:0], 1'b0};
                        sck <= !CPOL;
                        state <= TRAILING;
                    end
                    TRAILING: begin
                        sck <= CPOL;
                        if (CPHA && read_frame && bit_index >= 16)
                            rx_shift <= {rx_shift[6:0], sdo};
                        if (bit_index == last_bit) begin
                            state <= HOLD_CS;
                        end else begin
                            if (!CPHA) tx_shift <= {tx_shift[46:0], 1'b0};
                            bit_index <= bit_index + 1'b1;
                            state <= LEADING;
                        end
                    end
                    HOLD_CS: begin
                        cs_n <= 1'b1;
                        if (stream_frame) stream_done <= 1'b1;
                        else begin
                            rsp_data <= rx_shift;
                            rsp_valid <= 1'b1;
                        end
                        state <= GAP;
                    end
                    GAP: state <= IDLE;
                    default: state <= IDLE;
                endcase
            end else begin
                timer <= timer + 1'b1;
            end
        end
    end
endmodule
