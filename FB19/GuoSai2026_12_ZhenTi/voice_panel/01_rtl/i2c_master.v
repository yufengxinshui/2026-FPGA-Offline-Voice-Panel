`timescale 1ns / 1ps
// I2C 主机（7 位地址，1 或 2 字节字地址，1~32 字节读写）
// 依据：AT24C64/PCF8563 手册（标准 I2C：START/重复 START/ACK/STOP，开漏 SCL/SDA）
// 缓冲：wr_buf[0:31] / rd_buf[0:31] 由调用者装载/读取
// 时序：每位 3 个 H 相位，H=CLK_HZ/(SCL_HZ*2)=250；实际 SCL 周期 3H=15us -> 约 66.7kHz，
//       SCL 高 5us、低 10us，满足 100kHz 标准时序（tHIGH>=4us、tLOW>=4.7us）
// 超时：单次事务超过 10ms 强制 STOP 并置 ack_error，防止总线卡死
module i2c_master #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer SCL_HZ = 100_000
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire        req,
    input  wire [6:0]  dev_addr,
    input  wire        rd,           // 0=写，1=读
    input  wire [15:0] word_addr,
    input  wire [1:0]  addr_bytes,   // 1 或 2
    input  wire [5:0]  len,          // 1~32

    input  wire        wr_en,
    input  wire [4:0]  wr_addr,
    input  wire [7:0]  wr_data,

    input  wire [4:0]  rd_addr,
    output wire [7:0]  rd_data,

    output reg         busy,
    output reg         done,
    output reg         ack_error,

    inout  wire        scl,
    inout  wire        sda
);

    localparam integer H = CLK_HZ / (SCL_HZ * 2);   // 250

    localparam S_IDLE   = 4'd0;
    localparam S_START  = 4'd1;
    localparam S_SEND   = 4'd2;
    localparam S_ACK    = 4'd3;
    localparam S_RSTART = 4'd4;
    localparam S_READ   = 4'd5;
    localparam S_MACK   = 4'd6;
    localparam S_STOP   = 4'd7;
    localparam S_DONE   = 4'd8;

    localparam B_DEVW   = 3'd0;
    localparam B_ADDRH  = 3'd1;
    localparam B_ADDRL  = 3'd2;
    localparam B_DATAW  = 3'd3;
    localparam B_DEVR   = 3'd4;

    reg [7:0] wr_buf [0:31];
    reg [7:0] rd_buf [0:31];

    reg [3:0]  state;
    reg [2:0]  sub;
    reg [15:0] q;

    reg [6:0]  dev_r;
    reg        rd_r;
    reg [15:0] word_r;
    reg [1:0]  abytes_r;
    reg [5:0]  len_r;

    reg [2:0]  byte_sel;
    reg [4:0]  data_idx;
    reg [3:0]  bit_idx;
    reg [7:0]  sh;
    reg        ack_bit;

    reg        scl_oe;
    reg        sda_oe;

    reg [31:0] to_cnt;

    integer i;

    assign scl = scl_oe ? 1'b0 : 1'bz;
    assign sda = sda_oe ? 1'b0 : 1'bz;
    assign rd_data = rd_buf[rd_addr];

    wire sda_in = sda;

    reg [7:0] tx_byte;
    always @(*) begin
        case (byte_sel)
            B_DEVW:  tx_byte = {dev_r, 1'b0};
            B_ADDRH: tx_byte = word_r[15:8];
            B_ADDRL: tx_byte = word_r[7:0];
            B_DATAW: tx_byte = wr_buf[data_idx];
            default: tx_byte = {dev_r, 1'b1};
        endcase
    end

    // 写缓冲
    always @(posedge clk) begin
        if (wr_en) begin
            wr_buf[wr_addr] <= wr_data;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            sub      <= 3'd0;
            q        <= 16'd0;
            busy     <= 1'b0;
            done     <= 1'b0;
            ack_error<= 1'b0;
            scl_oe   <= 1'b0;
            sda_oe   <= 1'b0;
            byte_sel <= B_DEVW;
            data_idx <= 5'd0;
            bit_idx  <= 4'd7;
            sh       <= 8'd0;
            to_cnt   <= 32'd0;
        end else begin
            done <= 1'b0;

            if (state == S_IDLE) begin
                scl_oe <= 1'b0;
                sda_oe <= 1'b0;
                q      <= 16'd0;
                sub    <= 3'd0;

                if (req) begin
                    dev_r    <= dev_addr;
                    rd_r     <= rd;
                    word_r   <= word_addr;
                    abytes_r <= addr_bytes;
                    len_r    <= len;
                    busy     <= 1'b1;
                    ack_error<= 1'b0;
                    to_cnt   <= 32'd0;
                    byte_sel <= B_DEVW;
                    bit_idx  <= 4'd7;
                    data_idx <= 5'd0;
                    state    <= S_START;
                end
            end else begin
                // 事务超时保护（10ms）
                if (to_cnt >= (CLK_HZ / 100)) begin
                    ack_error <= 1'b1;
                    state     <= S_STOP;
                    sub       <= 3'd0;
                    q         <= 16'd0;
                    to_cnt    <= 32'd0;
                end else begin
                    to_cnt <= to_cnt + 32'd1;

                    if (q >= (H - 1)) begin
                        q <= 16'd0;

                        case (state)
                            S_START: begin
                                case (sub)
                                    3'd0: begin
                                        // 起始前 SCL/SDA 均为高
                                        scl_oe <= 1'b0;
                                        sda_oe <= 1'b0;
                                        sub    <= 3'd1;
                                    end
                                    3'd1: begin
                                        sda_oe <= 1'b1;   // SCL 高时 SDA 下降 = START
                                        sub    <= 3'd2;
                                    end
                                    default: begin
                                        scl_oe   <= 1'b1; // 拉低 SCL，准备发送
                                        sda_oe   <= ~tx_byte[7];
                                        bit_idx  <= 4'd7;
                                        sub      <= 3'd0;
                                        state    <= S_SEND;
                                    end
                                endcase
                            end

                            S_SEND: begin
                                if (sub == 3'd0) begin
                                    scl_oe <= 1'b1;   // SCL 低，建立数据
                                    sda_oe <= ~tx_byte[bit_idx];
                                    sub    <= 3'd1;
                                end else if (sub == 3'd1) begin
                                    scl_oe <= 1'b0;   // SCL 高，从机采样
                                    sub    <= 3'd2;
                                end else begin
                                    scl_oe <= 1'b1;   // SCL 低，准备下一位/ACK
                                    if (bit_idx == 4'd0) begin
                                        sda_oe <= 1'b0;   // 释放 SDA 等 ACK
                                        sub    <= 3'd0;
                                        state  <= S_ACK;
                                    end else begin
                                        bit_idx <= bit_idx - 4'd1;
                                        sub     <= 3'd0;
                                    end
                                end
                            end

                            S_ACK: begin
                                case (sub)
                                    3'd0: begin
                                        scl_oe <= 1'b1;   // ACK 低位
                                        sda_oe <= 1'b0;
                                        sub    <= 3'd1;
                                    end
                                    3'd1: begin
                                        scl_oe  <= 1'b0;   // ACK 高电平，采样 SDA
                                        ack_bit <= sda_in;
                                        sub     <= 3'd2;
                                    end
                                    default: begin
                                        scl_oe  <= 1'b1;

                                        if (ack_bit) begin
                                            // NACK：终止
                                            ack_error <= 1'b1;
                                            state     <= S_STOP;
                                            sub       <= 3'd0;
                                        end else begin
                                            case (byte_sel)
                                                B_DEVW: begin
                                                    if (abytes_r == 2'd1) begin
                                                        byte_sel <= B_ADDRL;
                                                        bit_idx  <= 4'd7;
                                                        state    <= S_SEND;
                                                    end else begin
                                                        byte_sel <= B_ADDRH;
                                                        bit_idx  <= 4'd7;
                                                        state    <= S_SEND;
                                                    end
                                                    sub <= 3'd0;
                                                end
                                                B_ADDRH: begin
                                                    byte_sel <= B_ADDRL;
                                                    bit_idx  <= 4'd7;
                                                    state    <= S_SEND;
                                                    sub      <= 3'd0;
                                                end
                                                B_ADDRL: begin
                                                    if (rd_r) begin
                                                        state <= S_RSTART;
                                                        sub   <= 3'd0;
                                                    end else begin
                                                        byte_sel <= B_DATAW;
                                                        data_idx <= 5'd0;
                                                        bit_idx  <= 4'd7;
                                                        state    <= S_SEND;
                                                        sub      <= 3'd0;
                                                    end
                                                end
                                                B_DATAW: begin
                                                    if ((data_idx + 5'd1) >= len_r) begin
                                                        state <= S_STOP;
                                                        sub   <= 3'd0;
                                                    end else begin
                                                        data_idx <= data_idx + 5'd1;
                                                        bit_idx  <= 4'd7;
                                                        state    <= S_SEND;
                                                        sub      <= 3'd0;
                                                    end
                                                end
                                                default: begin   // B_DEVR
                                                    data_idx <= 5'd0;
                                                    bit_idx  <= 4'd7;
                                                    sh       <= 8'd0;
                                                    state    <= S_READ;
                                                    sub      <= 3'd0;
                                                end
                                            endcase
                                        end
                                    end
                                endcase
                            end

                            S_RSTART: begin
                                case (sub)
                                    3'd0: begin
                                        scl_oe <= 1'b1;   // 保持低
                                        sda_oe <= 1'b0;
                                        sub    <= 3'd1;
                                    end
                                    3'd1: begin
                                        scl_oe <= 1'b0;   // SCL 高
                                        sub    <= 3'd2;
                                    end
                                    default: begin
                                        sda_oe   <= 1'b1; // SCL 高时 SDA 下降 = 重复 START
                                        byte_sel <= B_DEVR;
                                        bit_idx  <= 4'd7;
                                        state    <= S_SEND;
                                        sub      <= 3'd0;
                                    end
                                endcase
                            end

                            S_READ: begin
                                case (sub)
                                    3'd0: begin
                                        scl_oe <= 1'b1;   // 低，SDA 释放
                                        sda_oe <= 1'b0;
                                        sub    <= 3'd1;
                                    end
                                    3'd1: begin
                                        scl_oe <= 1'b0;   // 高，采样
                                        sh     <= {sh[6:0], sda_in};
                                        if (bit_idx == 4'd0) begin
                                            rd_buf[data_idx] <= {sh[6:0], sda_in};
                                        end
                                        sub    <= 3'd2;
                                    end
                                    default: begin
                                        scl_oe <= 1'b1;   // 低
                                        if (bit_idx == 4'd0) begin
                                            state <= S_MACK;
                                            sub   <= 3'd0;
                                        end else begin
                                            bit_idx <= bit_idx - 4'd1;
                                            sub     <= 3'd0;
                                        end
                                    end
                                endcase
                            end

                            S_MACK: begin
                                case (sub)
                                    3'd0: begin
                                        scl_oe <= 1'b1;
                                        // 最后一字节回 NACK，其余 ACK
                                        sda_oe <= ((data_idx + 5'd1) >= len_r) ? 1'b0 : 1'b1;
                                        sub    <= 3'd1;
                                    end
                                    3'd1: begin
                                        scl_oe <= 1'b0;
                                        sub    <= 3'd2;
                                    end
                                    default: begin
                                        scl_oe <= 1'b1;
                                        sda_oe <= 1'b0;
                                        if ((data_idx + 5'd1) >= len_r) begin
                                            state <= S_STOP;
                                            sub   <= 3'd0;
                                        end else begin
                                            data_idx <= data_idx + 5'd1;
                                            bit_idx  <= 4'd7;
                                            sh       <= 8'd0;
                                            state    <= S_READ;
                                            sub      <= 3'd0;
                                        end
                                    end
                                endcase
                            end

                            S_STOP: begin
                                case (sub)
                                    3'd0: begin
                                        scl_oe <= 1'b1;
                                        sda_oe <= 1'b1;
                                        sub    <= 3'd1;
                                    end
                                    3'd1: begin
                                        scl_oe <= 1'b0;   // SCL 高
                                        sub    <= 3'd2;
                                    end
                                    default: begin
                                        sda_oe <= 1'b0;   // SDA 高 = STOP
                                        sub    <= 3'd0;
                                        state  <= S_DONE;
                                    end
                                endcase
                            end

                            S_DONE: begin
                                busy <= 1'b0;
                                done <= 1'b1;
                                state<= S_IDLE;
                                scl_oe <= 1'b0;
                                sda_oe <= 1'b0;
                            end

                            default: state <= S_IDLE;
                        endcase
                    end else begin
                        q <= q + 16'd1;
                    end
                end
            end
        end
    end

endmodule
