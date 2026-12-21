`timescale 1ns / 1ps
// 通用 I2C 从机行为模型：AT24C64（2 字节字地址，32B 页）或 PCF8563（1 字节寄存器指针）
// 依据：AT24C64 手册（0x50、32 字节页）；PCF8563 手册（0x51、寄存器 0x00~0x0F）
// 采样方式：50MHz 过采样 SCL/SDA，检测 START/STOP 与 SCL 边沿（仅仿真模型）
// ACK 时序：第 8 个 SCL 上升沿后，在随后的 SCL 低电平拉低 SDA；保持到第 9 个上升沿后的低电平再释放
// 注入：inject_nack（地址字节 NACK）、inject_abort_write（丢弃数据字节）、inject_read_fail（读回 0xFF）
module model_i2c_dev #(
    parameter [6:0]  DEV_ADDR  = 7'h50,
    parameter        IS_EEPROM = 1,
    parameter integer MEM_BYTES = 8192
)(
    input  wire clk,
    input  wire scl,
    inout  wire sda,

    input  wire inject_nack,
    input  wire inject_abort_write,
    input  wire inject_read_fail
);

    localparam S_IDLE      = 3'd0;
    localparam S_RX_BITS   = 3'd1;
    localparam S_ACK_LOW   = 3'd2;
    localparam S_ACK_HIGH  = 3'd3;
    localparam S_TX_BITS   = 3'd4;
    localparam S_MACK_LOW  = 3'd5;
    localparam S_MACK_HIGH = 3'd6;

    reg [7:0] mem [0:MEM_BYTES-1];

    reg        sda_oe;
    reg        scl_d;
    reg        sda_d;
    reg [2:0]  state;
    reg [3:0]  bitcnt;
    reg [7:0]  sh;
    reg [7:0]  rx_byte;
    reg [7:0]  tx_byte;
    reg [3:0]  tx_bit;
    reg        first_byte;
    reg        is_read;
    reg        ack_nack;
    reg [1:0]  addr_phase;   // EEPROM: 0=高字节,1=低字节,2=数据; RTC: 0=指针,1=数据
    reg [7:0]  addr_hi;
    reg [15:0] ptr;

    integer i;

    assign sda = sda_oe ? 1'b0 : 1'bz;

    wire [7:0] rx_now   = {sh[6:0], sda};
    wire       scl_rise = scl & ~scl_d;
    wire       scl_fall = ~scl & scl_d;
    wire       sda_fall = ~sda & sda_d;
    wire       sda_rise = sda & ~sda_d;

    initial begin
        for (i = 0; i < MEM_BYTES; i = i + 1) begin
            mem[i] = 8'hFF;
        end
        if (!IS_EEPROM) begin
            mem[0] = 8'h00;
            mem[1] = 8'h00;
            mem[2] = 8'h00;   // 秒
            mem[3] = 8'h00;   // 分
            mem[4] = 8'h12;   // 时
            mem[5] = 8'h01;   // 日
            mem[6] = 8'h01;   // 星期
            mem[7] = 8'h01;   // 月
            mem[8] = 8'h25;   // 年
        end
        sda_oe     = 1'b0;
        scl_d      = 1'b1;
        sda_d      = 1'b1;
        state      = S_IDLE;
        bitcnt     = 4'd0;
        sh         = 8'd0;
        rx_byte    = 8'd0;
        tx_byte    = 8'd0;
        tx_bit     = 4'd7;
        first_byte = 1'b1;
        is_read    = 1'b0;
        ack_nack   = 1'b0;
        addr_phase = 2'd0;
        addr_hi    = 8'd0;
        ptr        = 16'd0;
    end

    always @(posedge clk) begin
        scl_d <= scl;
        sda_d <= sda;

        if (sda_fall && scl) begin
            // START / 重复 START
            state      <= S_RX_BITS;
            bitcnt     <= 4'd0;
            sh         <= 8'd0;
            first_byte <= 1'b1;
            sda_oe     <= 1'b0;
            addr_phase <= 2'd0;
        end else if (sda_rise && scl) begin
            // STOP
            state  <= S_IDLE;
            sda_oe <= 1'b0;
        end else begin
            case (state)
                S_RX_BITS: begin
                    if (scl_fall && sda_oe) begin
                        sda_oe <= 1'b0;   // 释放上一字节的 ACK
                    end
                    if (scl_rise) begin
                        sh     <= rx_now;
                        bitcnt <= bitcnt + 4'd1;

                        if (bitcnt == 4'd7) begin
                            rx_byte <= rx_now;
                            if (first_byte && (rx_now[7:1] != DEV_ADDR)) begin
                                ack_nack <= 1'b1;
                            end else if (first_byte && inject_nack) begin
                                ack_nack <= 1'b1;
                            end else begin
                                ack_nack <= 1'b0;
                            end
                            bitcnt <= 4'd8;
                            state  <= S_ACK_LOW;
                        end
                    end
                end

                S_ACK_LOW: begin
                    if (scl_fall) begin
                        sda_oe <= ack_nack ? 1'b0 : 1'b1;
                        state  <= S_ACK_HIGH;
                    end
                end

                S_ACK_HIGH: begin
                    if (scl_rise) begin
                        if (first_byte) begin
                            if (rx_byte[7:1] == DEV_ADDR) begin
                                first_byte <= 1'b0;
                                is_read    <= rx_byte[0];
                                addr_phase <= 2'd0;
                                if (rx_byte[0]) begin
                                    tx_byte <= inject_read_fail ? 8'hFF :
                                               (IS_EEPROM ? mem[ptr[12:0]] : mem[ptr[3:0]]);
                                    tx_bit  <= 4'd7;
                                    state   <= S_TX_BITS;
                                end else begin
                                    state <= S_RX_BITS;
                                    bitcnt<= 4'd0;
                                    sh    <= 8'd0;
                                end
                            end else begin
                                state <= S_IDLE;
                            end
                        end else if (!is_read) begin
                            if (IS_EEPROM) begin
                                case (addr_phase)
                                    2'd0: begin
                                        addr_hi    <= rx_byte;
                                        addr_phase <= 2'd1;
                                    end
                                    2'd1: begin
                                        ptr        <= {addr_hi, rx_byte};
                                        addr_phase <= 2'd2;
                                    end
                                    default: begin
                                        if (!inject_abort_write) begin
                                            mem[ptr[12:0]] <= rx_byte;
                                            ptr <= {ptr[12:5], ptr[4:0] + 5'd1}; // 页内回绕
                                        end
                                    end
                                endcase
                            end else begin
                                if (addr_phase == 2'd0) begin
                                    ptr        <= {12'd0, rx_byte[3:0]};
                                    addr_phase <= 2'd1;
                                end else begin
                                    if (!inject_abort_write) begin
                                        mem[ptr[3:0]] <= rx_byte;
                                    end
                                    ptr <= {12'd0, ptr[3:0] + 4'd1};
                                end
                            end
                            state  <= S_RX_BITS;
                            bitcnt <= 4'd0;
                            sh     <= 8'd0;
                        end
                    end
                end

                S_TX_BITS: begin
                    if (scl_fall) begin
                        sda_oe <= ~tx_byte[tx_bit];
                        if (tx_bit == 4'd0) begin
                            state <= S_MACK_LOW;
                        end else begin
                            tx_bit <= tx_bit - 4'd1;
                        end
                    end
                end

                S_MACK_LOW: begin
                    if (scl_fall) begin
                        sda_oe <= 1'b0;   // 释放 SDA，等主机 ACK/NACK
                        state  <= S_MACK_HIGH;
                    end
                end

                S_MACK_HIGH: begin
                    if (scl_rise) begin
                        if (!sda) begin
                            // 主机 ACK：继续读
                            if (IS_EEPROM) begin
                                ptr     <= ptr + 16'd1;
                                tx_byte <= inject_read_fail ? 8'hFF : mem[ptr[12:0] + 13'd1];
                            end else begin
                                ptr      <= {12'd0, ptr[3:0] + 4'd1};
                                tx_byte  <= inject_read_fail ? 8'hFF : mem[ptr[3:0] + 4'd1];
                            end
                            tx_bit <= 4'd7;
                            state  <= S_TX_BITS;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
