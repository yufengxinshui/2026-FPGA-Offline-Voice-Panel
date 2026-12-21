// ============================================================================
// 答辩导读：语音结果可靠性控制器，位于芯片适配器与业务核心之间。
// 工作流程：复位芯片 -> 初始化并装词条 -> 等待结果 -> 第一次回读 -> 第二次回读 -> 比对 -> 释放结果。
// 接收条件：两次状态快照和命令码完全一致才发布 compare_valid；释放成功后才向业务层发布 event_valid。
// 异常处理：事务超时、响应失败或双读不一致会重试；连续失败进入芯片恢复并产生语音故障事件。
// 握手约束：req_valid 必须等到 req_ready 才视为受理，rsp_valid 为单周期响应；每个请求只完成一次。
// 设计价值：用事务级校验抑制 SPI 干扰、芯片状态残留和重复识别，避免错误语音直接驱动负载。
// 验证入口：tb_voice_guard 覆盖正常、不一致、超时、重试和恢复路径。
// ============================================================================
`timescale 1ns/1ps
`include "panel_config.svh"
`include "panel_defs.svh"

// 事务级控制器；实际 SPI 总线细节由设备适配器处理。
// 每个受理请求只返回一次响应，且响应最早出现在下一时钟沿。
module voice_guard #(
    parameter integer RESPONSE_TIMEOUT_MS = `PANEL_RESPONSE_MS,
    parameter integer RESET_MS = `PANEL_VOICE_RESET_MS,
    parameter integer INIT_TIMEOUT_MS = RESPONSE_TIMEOUT_MS,
    parameter integer RELEASE_TIMEOUT_MS = RESPONSE_TIMEOUT_MS
) (
    input logic clk, rst, tick_ms,
    input logic result_pending,
    output logic chip_reset,
    output logic req_valid,
    input logic req_ready,
    output logic [1:0] req_op, // 事务编码：0 初始化并装词条；1 读取快照；2 释放当前结果。
    input logic rsp_valid, rsp_ok,
    input logic [15:0] rsp_result,
    input logic [6:0] rsp_cmd,
    output logic event_valid,
    output logic [6:0] event_code,
    output logic compare_valid,
    output logic [5:0] compare_code
);
    typedef enum logic [3:0] {
        RESET_CHIP, INIT_REQ, INIT_RSP, IDLE, FIRST_REQ, FIRST_RSP,
        SECOND_REQ, SECOND_RSP, RELEASE_REQ, RELEASE_RSP
    } state_t;
    state_t state;
    logic [15:0] first_result;
    logic [6:0] first_cmd, accepted_cmd;
    logic [1:0] failures;
    logic [15:0] timer_ms;
    wire expired = tick_ms && timer_ms == RESPONSE_TIMEOUT_MS - 1;
    wire init_expired = tick_ms && timer_ms == INIT_TIMEOUT_MS - 1;
    wire release_expired = tick_ms && timer_ms == RELEASE_TIMEOUT_MS - 1;

    always_comb begin
        req_valid = 1;
        req_op = 0;
        case (state)
            INIT_REQ: req_op = 0;
            FIRST_REQ, SECOND_REQ: req_op = 1;
            RELEASE_REQ: req_op = 2;
            default: req_valid = 0;
        endcase
    end
    assign chip_reset = rst || state == RESET_CHIP;

    task automatic recover;
        state <= RESET_CHIP;
        timer_ms <= 0;
        failures <= 0;
        event_valid <= 1;
        event_code <= `CMD_VOICE_FAULT;
    endtask

    task automatic retry_result;
        timer_ms <= 0;
        if (failures == 2) recover();
        else begin
            failures <= failures + 1'b1;
            state <= FIRST_REQ;
        end
    endtask

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= RESET_CHIP;
            timer_ms <= 0;
            failures <= 0;
            first_result <= 0;
            first_cmd <= 0;
            accepted_cmd <= 0;
            event_valid <= 0;
            event_code <= 0;
            compare_valid <= 0;
            compare_code <= 0;
        end else begin
            event_valid <= 0;
            compare_valid <= 0;
            if (tick_ms) timer_ms <= timer_ms + 1'b1;
            // 每个 REQ 状态只负责请求受理，每个 RSP 状态只负责响应判定。
            // 这样可把“总线超时”和“数据不一致”分开处理，也便于在仿真波形中定位失败阶段。
            case (state)
                RESET_CHIP: if (tick_ms && timer_ms == RESET_MS - 1) begin
                    state <= INIT_REQ;
                    timer_ms <= 0;
                end
                INIT_REQ: if (req_ready) begin state <= INIT_RSP; timer_ms <= 0; end
                          else if (expired) recover();
                INIT_RSP: if (rsp_valid && rsp_ok) begin state <= IDLE; timer_ms <= 0; end
                          else if (rsp_valid || init_expired) recover();
                IDLE: begin
                    timer_ms <= 0;
                    failures <= 0;
                    if (result_pending) state <= FIRST_REQ;
                end
                FIRST_REQ: if (req_ready) begin state <= FIRST_RSP; timer_ms <= 0; end
                           else if (expired) recover();
                FIRST_RSP: if (rsp_valid && rsp_ok) begin
                    first_result <= rsp_result;
                    first_cmd <= rsp_cmd;
                    state <= SECOND_REQ;
                    timer_ms <= 0;
                end else if (rsp_valid) retry_result();
                else if (expired) recover(); // 尚未完成的事务可能晚到；恢复流程负责重新建立有效事务边界。
                SECOND_REQ: if (req_ready) begin state <= SECOND_RSP; timer_ms <= 0; end
                            else if (expired) recover();
                SECOND_RSP: if (rsp_valid && rsp_ok && rsp_result == first_result && rsp_cmd == first_cmd) begin
                    accepted_cmd <= rsp_cmd;
                    compare_valid <= 1;
                    compare_code <= `VALID_VOICE_CODE(rsp_cmd) && rsp_cmd != `CMD_UNSUPPORTED ? (rsp_cmd>7'd63 ? `CMD_CONFIRM : rsp_cmd[5:0]) : `CMD_UNRECOGNIZED;
                    state <= RELEASE_REQ;
                    timer_ms <= 0;
                end else if (rsp_valid) retry_result();
                else if (expired) recover();
                RELEASE_REQ: if (req_ready) begin state <= RELEASE_RSP; timer_ms <= 0; end
                             else if (expired) recover();
                RELEASE_RSP: if (rsp_valid && rsp_ok) begin
                    state <= IDLE;
                    timer_ms <= 0;
                    event_valid <= 1;
                    // 不支持的原始结果映射为零，统一作为无法识别事件处理。
                    event_code <= `VALID_VOICE_CODE(accepted_cmd) ?
                                  accepted_cmd : `CMD_UNRECOGNIZED;
                end else if (rsp_valid || release_expired) recover();
                default: recover();
            endcase
        end
    end
endmodule
