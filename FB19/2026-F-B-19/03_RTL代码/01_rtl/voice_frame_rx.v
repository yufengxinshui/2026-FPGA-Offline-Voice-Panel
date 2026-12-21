`timescale 1ns / 1ps
// ============================================================================
// voice_frame_rx：AA55 帧解析（115200 8N1，CRC16-CCITT）
// 说明：
//   1. 按字节流搜索 AA 55，校验 VER/TYPE/SEQ/LEN/PAYLOAD/CRC
//   2. LEN>64 或 20ms 无后续字节则丢弃并重新同步
//   3. payload 以异步读口暴露，供控制器按地址取字节
// ============================================================================
module voice_frame_rx #(
    parameter integer CLK_HZ    = 50_000_000,
    parameter integer TIMEOUT_MS = 20
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx_valid,
    input  wire [7:0] rx_data,

    output reg        frame_valid,   // 单周期：完整且 CRC 正确的帧
    output reg        crc_error,     // 单周期：CRC 错
    output reg  [7:0] frame_type,
    output reg  [7:0] frame_seq,
    output reg  [6:0] frame_len,

    input  wire [5:0] payload_addr,
    output wire [7:0] payload_data
);

    localparam integer TO_CYC = (CLK_HZ / 1000) * TIMEOUT_MS;

    localparam [3:0] S_SYNC1 = 4'd0;
    localparam [3:0] S_SYNC2 = 4'd1;
    localparam [3:0] S_VER   = 4'd2;
    localparam [3:0] S_TYPE  = 4'd3;
    localparam [3:0] S_SEQ   = 4'd4;
    localparam [3:0] S_LENL  = 4'd5;
    localparam [3:0] S_LENH  = 4'd6;
    localparam [3:0] S_DATA  = 4'd7;
    localparam [3:0] S_CRCL  = 4'd8;
    localparam [3:0] S_CRCH  = 4'd9;

    reg [3:0]  st;
    reg [7:0]  pl [0:63];
    reg [6:0]  cnt;
    reg [15:0] crc;
    reg [7:0]  crc_lo;
    reg [31:0] to_cnt;

    assign payload_data = pl[payload_addr];

    function [15:0] crc_step;
        input [15:0] c_in;
        input [7:0]  b;
        integer i;
        reg [15:0] c;
        begin
            c = c_in ^ {b, 8'h00};
            for (i = 0; i < 8; i = i + 1) begin
                c = c[15] ? ((c << 1) ^ 16'h1021) : (c << 1);
            end
            crc_step = c;
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st          <= S_SYNC1;
            cnt         <= 7'd0;
            crc         <= 16'hFFFF;
            crc_lo      <= 8'd0;
            frame_valid <= 1'b0;
            crc_error   <= 1'b0;
            frame_type  <= 8'd0;
            frame_seq   <= 8'd0;
            frame_len   <= 7'd0;
            to_cnt      <= 32'd0;
        end else begin
            frame_valid <= 1'b0;
            crc_error   <= 1'b0;

            if (rx_valid) begin
                to_cnt <= 32'd0;
                case (st)
                    S_SYNC1: if (rx_data == 8'hAA) st <= S_SYNC2;
                    S_SYNC2: st <= (rx_data == 8'h55) ? S_VER : (rx_data == 8'hAA ? S_SYNC2 : S_SYNC1);
                    S_VER: begin
                        if (rx_data == 8'h01) begin
                            crc <= crc_step(16'hFFFF, rx_data);
                            st  <= S_TYPE;
                        end else begin
                            st <= S_SYNC1;
                        end
                    end
                    S_TYPE: begin
                        frame_type <= rx_data;
                        crc <= crc_step(crc, rx_data);
                        st  <= S_SEQ;
                    end
                    S_SEQ: begin
                        frame_seq <= rx_data;
                        crc <= crc_step(crc, rx_data);
                        st  <= S_LENL;
                    end
                    S_LENL: begin
                        frame_len[6:0] <= {1'b0, rx_data[6:0]};
                        crc <= crc_step(crc, rx_data);
                        st  <= S_LENH;
                    end
                    S_LENH: begin
                        if (rx_data != 8'd0 || frame_len > 7'd64) begin
                            st  <= S_SYNC1;
                        end else begin
                            crc <= crc_step(crc, rx_data);
                            cnt <= 7'd0;
                            st  <= (frame_len == 7'd0) ? S_CRCL : S_DATA;
                        end
                    end
                    S_DATA: begin
                        pl[cnt] <= rx_data;
                        crc <= crc_step(crc, rx_data);
                        if (cnt + 7'd1 == frame_len) st <= S_CRCL;
                        else cnt <= cnt + 7'd1;
                    end
                    S_CRCL: begin
                        crc_lo <= rx_data;
                        st     <= S_CRCH;
                    end
                    S_CRCH: begin
                        if ({rx_data, crc_lo} == crc) begin
                            frame_valid <= 1'b1;
                        end else begin
                            crc_error <= 1'b1;
                        end
                        st <= S_SYNC1;
                    end
                    default: st <= S_SYNC1;
                endcase
            end else if (st != S_SYNC1) begin
                if (to_cnt >= TO_CYC) begin
                    st     <= S_SYNC1;
                    to_cnt <= 32'd0;
                end else begin
                    to_cnt <= to_cnt + 32'd1;
                end
            end
        end
    end
endmodule
