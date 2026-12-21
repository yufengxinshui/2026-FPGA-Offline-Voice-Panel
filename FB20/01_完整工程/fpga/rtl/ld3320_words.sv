// ============================================================================
// 答辩导读：LD3320 词条装载器，将词库中的结果编号和拼音字符串逐条写入芯片。
// 单词流程：查询空闲 -> 设置结果 ID -> 清空/使能 FIFO -> 发送拼音 -> 设置长度 -> 提交词条。
// 词库组织：vocabulary_entry 返回“ID + 定长拼音字段”，零字节表示当前词条结束，LAST_WORD 控制装载完成。
// 流量控制：reg_valid/reg_ready 受理一次寄存器请求，waiting 等待 reg_rsp，确保每次写入都有明确完成边界。
// 异常处理：芯片未进入空闲状态时限时重试，达到次数后 done=1、ok=0，禁止带着失败状态继续识别。
// 设计价值：词条编号与业务命令码一一对应，修改词库不需要改动 SPI 引擎或控制核心。
// 验证入口：tb_ld3320_words 检查装载顺序、完成握手与失败返回。
// ============================================================================
`timescale 1ns/1ps

// 仅在装载词条期间占用寄存器总线，其余时间交还语音适配器。
// ASR 初始化完成且芯片尚未开始识别时，才能启动词条装载。
module ld3320_words #(
    parameter integer CLK_HZ = 50_000_000
) (
    input  wire       clk, rst,
    input  wire       start,
    input  wire       command_mode,
    output wire       busy,
    output reg        done, ok,
    output wire       reg_valid,
    input  wire       reg_ready,
    output wire       reg_read,
    output reg  [7:0] reg_addr, reg_data,
    input  wire       reg_rsp,
    input  wire [7:0] reg_result
);
    // 每条词条由结果 ID 和以零结束的拼音字符串组成。
    `include "ld3320_vocab.svh"
    localparam integer MS_CYCLES = CLK_HZ / 1000;
    localparam integer WAIT_WIDTH = $clog2(20 * MS_CYCLES + 1);
    typedef enum logic [3:0] {
        IDLE, POLL, SET_ID, SET_META, FIFO_RESET, FIFO_ENABLE,
        SEND_BYTE, SET_LENGTH, ARM, COMMIT
    } state_t;
    state_t state;
    reg [5:0] word_index;
    reg [4:0] byte_index;
    reg [2:0] polls;
    reg [WAIT_WIDTH-1:0] delay_left;
    reg waiting;
    wire [7:0] word_id;
    wire [WORD_BYTES*8-1:0] word_text;
    assign {word_id, word_text} = vocabulary_entry(word_index);
    wire [7:0] word_byte = word_text[WORD_BYTES*8 - 1 - 8*byte_index -: 8];

    assign busy = state != IDLE;
    wire end_of_word = state == SEND_BYTE && word_byte == 8'd0;
    assign reg_valid = busy && !rst && !waiting && delay_left == 0 && !end_of_word;
    assign reg_read = state == POLL;

    always @* begin
        reg_addr = 8'd0;
        reg_data = 8'd0;
        case (state)
            POLL:        reg_addr = 8'hB2;
            SET_ID:      {reg_addr, reg_data} = {8'hC1, word_id};
            SET_META:    {reg_addr, reg_data} = 16'hC300;
            FIFO_RESET:  {reg_addr, reg_data} = 16'h0804;
            FIFO_ENABLE: {reg_addr, reg_data} = 16'h0800;
            SEND_BYTE:   {reg_addr, reg_data} = {8'h05, word_byte};
            SET_LENGTH:  {reg_addr, reg_data} = {8'hB9, 3'd0, byte_index};
            ARM:         {reg_addr, reg_data} = 16'hB2FF;
            COMMIT:      {reg_addr, reg_data} = 16'h3704;
            default: ;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            word_index <= 6'd1;
            byte_index <= 0;
            polls <= 0;
            delay_left <= 0;
            waiting <= 0;
            done <= 0;
            ok <= 0;
        end else begin
            done <= 0;
            if (state == IDLE) begin
                if (start) begin
                    state <= POLL;
                    word_index <= 6'd1;
                    byte_index <= 0;
                    polls <= 0;
                    ok <= 0;
                end
            end else if (delay_left != 0) begin
                delay_left <= delay_left - 1'b1;
            end else if (end_of_word && !waiting) begin
                state <= SET_LENGTH;
            end else if (reg_valid && reg_ready) begin
                waiting <= 1;
            end else if (waiting && reg_rsp) begin
                waiting <= 0;
                case (state)
                    POLL: begin
                        if (reg_result == 8'h21) begin
                            state <= SET_ID;
                        end else if (polls == 4) begin
                            state <= IDLE;
                            done <= 1;
                            ok <= 0;
                        end else begin
                            polls <= polls + 1'b1;
                            delay_left <= WAIT_WIDTH'(20 * MS_CYCLES);
                        end
                    end
                    SET_ID:   state <= SET_META;
                    SET_META: state <= FIFO_RESET;
                    FIFO_RESET: begin
                        state <= FIFO_ENABLE;
                        delay_left <= WAIT_WIDTH'(MS_CYCLES);
                    end
                    FIFO_ENABLE: begin
                        state <= SEND_BYTE;
                        delay_left <= WAIT_WIDTH'(MS_CYCLES);
                    end
                    SEND_BYTE: byte_index <= byte_index + 1'b1;
                    SET_LENGTH: state <= ARM;
                    ARM:        state <= COMMIT;
                    COMMIT: begin
                        if (!command_mode || word_index == LAST_WORD) begin
                            state <= IDLE;
                            done <= 1;
                            ok <= 1;
                        end else begin
                            word_index <= word_index + 1'b1;
                            byte_index <= 0;
                            polls <= 0;
                            state <= POLL;
                        end
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
