`timescale 1ns / 1ps
// ============================================================================
// 模块名  : ld3320_spi
// 功能    : LD3320 SPI 串行总线主机（SPI Mode 1）
// 依据    : LD3320 开发手册图 3/图 4（手册 p.4-5）
//           - SCLK 空闲低；数据在 SCLK 下降沿有效
//           - 写：0x04 + addr + data；读：0x05 + addr + 读 data
//           - CS 全程低有效；每个事务固定 24 个 SCLK
// 时序    : SCLK 默认 1MHz（50MHz/50），参数可调
// ============================================================================

module ld3320_spi #(
    parameter integer CLK_HZ  = 50_000_000,
    parameter integer SCLK_HZ = 1_000_000
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,     // 单周期启动
    input  wire       rw,        // 0=写 1=读
    input  wire [7:0] addr,
    input  wire [7:0] wdata,
    output reg        busy,
    output reg        done,      // 单周期完成
    output reg  [7:0] rdata,
    output reg        sclk,
    output reg        cs_n,
    output reg        mosi,
    input  wire       miso
);

    // 半周期分频：SCLK = CLK / (2*HALF_DIV)
    localparam integer HALF_DIV_RAW = CLK_HZ / (SCLK_HZ * 2);
    localparam integer HALF_DIV     = (HALF_DIV_RAW < 1) ? 1 : HALF_DIV_RAW;

    localparam [1:0] PH_LOW  = 2'd0;  // SCLK 低，MOSI 保持
    localparam [1:0] PH_HIGH = 2'd1;  // SCLK 高
    localparam [1:0] PH_HOLD = 2'd2;  // 最后一个下降沿后保持 CS 低

    reg [1:0]  phase;
    reg [15:0] half_cnt;
    reg [5:0]  bit_cnt;    // 当前位 0..23
    reg [23:0] shreg;      // 发送移位寄存器
    reg [23:0] rshreg;     // 接收移位寄存器
    reg        load_next;  // 下降沿后装载下一位 MOSI
    reg        rw_lat;     // 事务内锁存的读写方向

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy     <= 1'b0;
            done     <= 1'b0;
            rdata    <= 8'd0;
            sclk     <= 1'b0;
            cs_n     <= 1'b1;
            mosi     <= 1'b0;
            phase    <= PH_LOW;
            half_cnt <= 16'd0;
            bit_cnt  <= 6'd0;
            shreg    <= 24'd0;
            rshreg   <= 24'd0;
            load_next<= 1'b0;
            rw_lat   <= 1'b0;
        end else begin
            done <= 1'b0;

            if (!busy) begin
                sclk     <= 1'b0;
                cs_n     <= 1'b1;
                mosi     <= 1'b0;
                half_cnt <= 16'd0;
                bit_cnt  <= 6'd0;
                phase    <= PH_LOW;
                load_next<= 1'b0;

                if (start) begin
                    busy     <= 1'b1;
                    cs_n     <= 1'b0;
                    shreg    <= { (rw ? 8'h05 : 8'h04), addr, wdata };
                    rw_lat   <= rw;
                    rshreg   <= 24'd0;
                    mosi     <= 1'b0;   // 0x04/0x05 的 MSB 均为 0
                    bit_cnt  <= 6'd0;
                    half_cnt <= 16'd0;
                    phase    <= PH_LOW;
                    load_next<= 1'b0;
                end
            end else begin
                case (phase)
                    PH_LOW: begin
                        sclk <= 1'b0;
                        if (load_next) begin
                            shreg    <= {shreg[22:0], 1'b0};
                            mosi     <= shreg[22];
                            load_next<= 1'b0;
                        end
                        if (half_cnt >= (HALF_DIV - 1)) begin
                            half_cnt <= 16'd0;
                            sclk     <= 1'b1;
                            phase    <= PH_HIGH;
                        end else begin
                            half_cnt <= half_cnt + 16'd1;
                        end
                    end

                    PH_HIGH: begin
                        if (half_cnt >= (HALF_DIV - 1)) begin
                            half_cnt <= 16'd0;
                            sclk     <= 1'b0;   // 下降沿：从机采样 MOSI，主机采样 MISO
                            if (rw_lat) begin
                                rshreg <= {rshreg[22:0], miso};
                            end
                            if (bit_cnt >= 6'd23) begin
                                phase <= PH_HOLD;
                                if (rw_lat) begin
                                    rdata <= {rshreg[22:0], miso};
                                end
                            end else begin
                                bit_cnt  <= bit_cnt + 6'd1;
                                phase    <= PH_LOW;
                                load_next<= 1'b1;
                            end
                        end else begin
                            half_cnt <= half_cnt + 16'd1;
                        end
                    end

                    PH_HOLD: begin
                        if (half_cnt >= (HALF_DIV - 1)) begin
                            half_cnt <= 16'd0;
                            cs_n     <= 1'b1;
                            busy     <= 1'b0;
                            done     <= 1'b1;
                            phase    <= PH_LOW;
                        end else begin
                            half_cnt <= half_cnt + 16'd1;
                        end
                    end

                    default: phase <= PH_LOW;
                endcase
            end
        end
    end

endmodule
