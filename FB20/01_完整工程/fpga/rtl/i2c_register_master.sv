// ============================================================================
// 答辩导读：I2C 单主机寄存器事务引擎，统一服务 EEPROM 与 RTC。
// 请求模型：req_valid/req_ready 锁存器件地址、寄存器地址、读写方向、字节数和数据，done/ok 返回完成结果。
// 读操作流程：先写 8/16 位寄存器指针，再发送重复起始和读地址，最后逐字节接收；末字节发送 NACK 后停止。
// 电气实现：scl_low/sda_low 只负责拉低，释放时由外部上拉形成高电平，符合 I2C 开漏与线与规则。
// 位级时序：QUARTER 将 SCL 周期分为四段，只在低电平阶段改变 SDA，避免误生成 START/STOP。
// 可靠性：输入双触发同步，支持从机时钟拉伸；10 ms 看门狗在总线卡死时释放总线并报告失败。
// 答辩重点：本模块只保证总线事务正确，双页选择、CRC 和重试策略属于上层 panel_storage。
// 验证入口：tb_panel_storage 通过 EEPROM/RTC 模型覆盖 ACK、NACK、读写和超时行为。
// ============================================================================
`timescale 1ns/1ps

// 单主机开漏 I²C 总线；第一个数据字节位于 [7:0]，最多传输 MAX_BYTES 字节。
// 读操作先写入一或两字节的寄存器地址，再用重复起始条件转为读取。
module i2c_register_master #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer I2C_HZ = 100_000,
    parameter integer MAX_BYTES = 8
) (
    input  wire clk, rst,
    input  wire scl, sda,
    output reg scl_low, sda_low,
    input  wire req_valid,
    output wire req_ready,
    input  wire [6:0] req_device,
    input  wire [15:0] req_pointer,
    input  wire req_pointer_16, req_read,
    input  wire [4:0] req_count,
    input  wire [8*MAX_BYTES-1:0] req_data,
    output reg done, ok,
    output reg [8*MAX_BYTES-1:0] read_data
);
    localparam integer QUARTER = (CLK_HZ + 4 * I2C_HZ - 1) / (4 * I2C_HZ);
    localparam integer DIV_W = QUARTER > 1 ? $clog2(QUARTER) : 1;
    localparam integer TIMEOUT_CYCLES = CLK_HZ / 100; // 事务持续 10 毫秒仍未完成时超时。
    localparam integer TIMEOUT_W = $clog2(TIMEOUT_CYCLES + 1);
    // 两个维度共同描述一帧：state 决定 SCL/SDA 的起停和位级阶段，
    // byte_kind 决定当前属于地址、寄存器指针、写数据、读地址还是读数据字节。
    typedef enum logic [3:0] {
        IDLE, BUS_FREE, START, BIT_LOW, BIT_SETUP, BIT_RISE, BIT_HIGH,
        RESTART_SETUP, RESTART_RISE, RESTART_HIGH, STOP_LOW, STOP_RISE,
        STOP_HIGH, STOP_RELEASE
    } state_t;
    typedef enum logic [2:0] {ADDRESS_W, POINTER_H, POINTER_L, WRITE, ADDRESS_R, READ} byte_t;
    state_t state;
    byte_t byte_kind;
    (* ASYNC_REG = "TRUE" *) reg [1:0] scl_sync, sda_sync;
    reg [DIV_W-1:0] divider;
    reg [TIMEOUT_W-1:0] watchdog;
    reg [6:0] device;
    reg [15:0] pointer;
    reg pointer_16, reading;
    reg [4:0] remaining;
    reg [$clog2(MAX_BYTES)-1:0] index;
    reg [3:0] bit_index;
    reg [7:0] tx, rx;
    reg [8*MAX_BYTES-1:0] write_data;
    wire quarter_tick = divider == DIV_W'(QUARTER - 1);
    assign req_ready = state == IDLE && !rst;

    always @(posedge clk) begin
        if (rst) begin
            scl_sync <= 2'b11;
            sda_sync <= 2'b11;
        end else begin
            scl_sync <= {scl_sync[0], scl};
            sda_sync <= {sda_sync[0], sda};
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            byte_kind <= ADDRESS_W;
            scl_low <= 0;
            sda_low <= 0;
            divider <= 0;
            watchdog <= 0;
            done <= 0;
            ok <= 0;
            read_data <= 0;
            device <= 0;
            pointer <= 0;
            pointer_16 <= 0;
            reading <= 0;
            remaining <= 0;
            index <= 0;
            bit_index <= 0;
            tx <= 0;
            rx <= 0;
            write_data <= 0;
        end else begin
            done <= 0;
            if (state == IDLE) begin
                watchdog <= 0;
                divider <= 0;
                if (req_valid) begin
                    ok <= req_count <= MAX_BYTES && (!req_read || req_count != 0);
                    if (req_count > MAX_BYTES || (req_read && req_count == 0)) done <= 1;
                    else begin
                        device <= req_device;
                        pointer <= req_pointer;
                        pointer_16 <= req_pointer_16;
                        reading <= req_read;
                        remaining <= req_count;
                        write_data <= req_data;
                        read_data <= 0;
                        index <= 0;
                        bit_index <= 0;
                        byte_kind <= ADDRESS_W;
                        tx <= {req_device, 1'b0};
                        state <= BUS_FREE;
                    end
                end
            end else if (watchdog == TIMEOUT_W'(TIMEOUT_CYCLES - 1)) begin
                // 总线卡住或从机持续拉低时钟时，通过超时退出，避免应用永久等待。
                scl_low <= 0;
                sda_low <= 0;
                state <= IDLE;
                done <= 1;
                ok <= 0;
            end else begin
                watchdog <= watchdog + 1'b1;
                divider <= quarter_tick ? 0 : divider + 1'b1;
                if (quarter_tick) case (state)
                    BUS_FREE: if (scl_sync[1] && sda_sync[1]) state <= START;
                    START: begin
                        sda_low <= 1;
                        state <= BIT_LOW;
                    end
                    BIT_LOW: begin
                        scl_low <= 1;
                        state <= BIT_SETUP;
                    end
                    BIT_SETUP: begin
                        if (byte_kind == READ)
                            sda_low <= bit_index == 8 && remaining != 1;
                        else sda_low <= bit_index != 8 && !tx[7];
                        state <= BIT_RISE;
                    end
                    BIT_RISE: begin
                        scl_low <= 0;
                        state <= BIT_HIGH;
                    end
                    BIT_HIGH: if (scl_sync[1]) begin
                        // 先进入独立的时钟低电平阶段，再改变 SDA，避免误产生起停条件。
                        state <= BIT_LOW;
                        if (bit_index != 8) begin
                            bit_index <= bit_index + 1'b1;
                            if (byte_kind == READ) rx <= {rx[6:0], sda_sync[1]};
                            else tx <= {tx[6:0], 1'b0};
                        end else begin
                            bit_index <= 0;
                            if (byte_kind != READ && sda_sync[1]) begin
                                ok <= 0;
                                state <= STOP_LOW;
                            end else case (byte_kind)
                                ADDRESS_W: if (!reading && remaining == 0) state <= STOP_LOW;
                                else begin
                                    byte_kind <= pointer_16 ? POINTER_H : POINTER_L;
                                    tx <= pointer_16 ? pointer[15:8] : pointer[7:0];
                                end
                                POINTER_H: begin
                                    byte_kind <= POINTER_L;
                                    tx <= pointer[7:0];
                                end
                                POINTER_L: if (reading) begin
                                    state <= RESTART_SETUP;
                                    byte_kind <= ADDRESS_R;
                                    tx <= {device, 1'b1};
                                end else if (remaining != 0) begin
                                    byte_kind <= WRITE;
                                    tx <= write_data[7:0];
                                    write_data <= write_data >> 8;
                                end else state <= STOP_LOW;
                                WRITE: if (remaining == 1) state <= STOP_LOW;
                                       else begin
                                           tx <= write_data[7:0];
                                           write_data <= write_data >> 8;
                                           remaining <= remaining - 1'b1;
                                       end
                                ADDRESS_R: byte_kind <= READ;
                                READ: begin
                                    read_data[8*index +: 8] <= rx;
                                    index <= index + 1'b1;
                                    remaining <= remaining - 1'b1;
                                    if (remaining == 1) state <= STOP_LOW;
                                end
                                default: state <= STOP_LOW;
                            endcase
                        end
                    end
                    RESTART_SETUP: begin
                        scl_low <= 1;
                        state <= RESTART_RISE;
                    end
                    RESTART_RISE: begin
                        sda_low <= 0;
                        state <= RESTART_HIGH;
                    end
                    RESTART_HIGH: begin
                        scl_low <= 0;
                        if (scl_sync[1] && sda_sync[1]) state <= START;
                    end
                    STOP_LOW: begin
                        scl_low <= 1;
                        state <= STOP_RISE;
                    end
                    STOP_RISE: begin
                        sda_low <= 1;
                        state <= STOP_HIGH;
                    end
                    STOP_HIGH: begin
                        scl_low <= 0;
                        if (scl_sync[1]) state <= STOP_RELEASE;
                    end
                    STOP_RELEASE: begin
                        sda_low <= 0;
                        done <= 1;
                        state <= IDLE;
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
