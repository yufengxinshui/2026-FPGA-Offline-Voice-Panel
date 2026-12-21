// ============================================================================
// ASR-PRO 5.0 事务适配器：把 UART 命令帧转换成与 ld3320_adapter 相同的事务。
// 复用 voice_guard 的抽象事务状态机；注意当前双读仅为FPGA本地快照，
// 并非向ASR-PRO重新请求结果，初始化也仅等待启动，未由FPGA写入词库。
// 本适配层不能作为赛题“芯片初始化/词条写入/外部回读重试”已满足的证据。
// 因此 panel_logic_top / panel_core 不需要知道语音芯片换成了 ASR-PRO。
//
// UART 帧（115200 8N1，3.3V TTL）：
//   SOF=0xA5 + CMD[7:0] + CHK[7:0]，CHK = SOF ^ CMD。
//   CMD 为 panel_defs.svh 的 1..63；其他值作为 CMD_UNRECOGNIZED 发布。
//   唤醒词必须配置为 CMD_WAKE(0x01)，否则 ld3320_wake 不会打开命令窗口。
//
// 事务映射：
//   req_op=0：等待模块启动（INIT_MS），返回 OK；
//   req_op=1：返回已锁存的 UART 命令快照，连续两次读必须相同；
//   req_op=2：释放当前快照，清除 result_pending。
// 新帧在 pending 期间到达会被丢弃并计数，避免覆盖 voice_guard 正在双读的快照。
// ============================================================================
`timescale 1ns/1ps
`include "panel_defs.svh"
`include "panel_config.svh"

module uart_voice_adapter #(
    parameter integer CLK_HZ = `PANEL_CLK_HZ,
    parameter integer BAUD = 115_200,
    parameter integer INIT_MS = 100,
    parameter bit VERIFIED_INPUT = 0
) (
    input  wire        clk,
    input  wire        chip_reset,
    input  wire        tick_ms,
    input  wire        uart_rx,
    input  wire        voice_inhibit,
    input wire wire_valid,wire_error,input wire [7:0] wire_byte,
    input wire asr_link_healthy,asr_verified_valid,input wire [6:0] asr_verified_cmd,
    output wire        module_rst_n,
    input  wire        req_valid,
    output wire        req_ready,
    input  wire [1:0]  req_op,
    output reg         rsp_valid,
    output reg         rsp_ok,
    output reg  [15:0] rsp_result,
    output reg  [6:0]  rsp_cmd,
    output wire        result_pending,
    output reg config_valid,
    output reg [3:0] config_flags,
    output reg volume_reply_valid,
    output reg [7:0] volume_reply_data,
    output wire [63:0] voice_diag
);
    localparam [7:0] SOF = 8'hA5;
    localparam [1:0] WAIT_SOF = 2'd0, WAIT_CMD = 2'd1, WAIT_CHK = 2'd2;
    localparam [1:0] IDLE = 2'd0, INIT = 2'd1, RESP = 2'd2;
    localparam integer INIT_W = INIT_MS <= 1 ? 1 : $clog2(INIT_MS + 1);

    reg [1:0] state;
    reg [INIT_W-1:0] init_count;
    reg pending;
    reg [6:0] snapshot_cmd;
    reg [15:0] snapshot_result;

    wire physical_valid,physical_error;wire [7:0] physical_data;
    wire rx_valid=VERIFIED_INPUT ? wire_valid : physical_valid;
    wire rx_frame_error=VERIFIED_INPUT ? wire_error : physical_error;
    wire [7:0] rx_data=VERIFIED_INPUT ? wire_byte : physical_data;

    reg [1:0] frame_state;
    reg [7:0] frame_cmd_byte;
    reg [7:0] frame_header;
    reg [7:0] rx_count, drop_count, bad_count;
    reg last_error;

    assign module_rst_n = !chip_reset;
    assign result_pending = pending;
    assign req_ready = !chip_reset && state == IDLE &&
                       ((req_op == 0) || (pending && (req_op == 1 || req_op == 2)));

    uart_rx_8n1 #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) uart (
        .clk(clk), .rst(chip_reset), .rx(uart_rx),
        .data_valid(physical_valid), .data(physical_data), .frame_error(physical_error)
    );

    always @(posedge clk) begin
        if (chip_reset) begin
            state <= IDLE;
            init_count <= 0;
            pending <= 0;
            snapshot_cmd <= 0;
            snapshot_result <= 0;
            frame_header <= SOF;
            config_valid<=0;config_flags<=0;volume_reply_valid<=0;volume_reply_data<=0;
            frame_state <= WAIT_SOF;
            frame_cmd_byte <= 0;
            rx_count <= 0;
            drop_count <= 0;
            bad_count <= 0;
            last_error <= 0;
            rsp_valid <= 0;
            rsp_ok <= 0;
            rsp_result <= 0;
            rsp_cmd <= 0;
        end else begin
            rsp_valid <= 0;
            config_valid <= 0;volume_reply_valid<=0;

            // Discard partial command frames during lock, without losing C4 acknowledgements.
            if (voice_inhibit === 1'b1 && frame_header == SOF && frame_state != WAIT_SOF)
                frame_state <= WAIT_SOF;
            // UART 帧解析：只接受 SOF + CMD + CHK，校验失败不改变当前快照。
            if (rx_frame_error) begin
                frame_state <= WAIT_SOF; // Discard partial packet after UART framing error.
                bad_count <= bad_count + 1'b1;
                last_error <= 1'b1;
            end
            if (rx_valid && !rx_frame_error) begin
                case (frame_state)
                    WAIT_SOF: begin
                        if (rx_data == SOF || rx_data == 8'hC4 || rx_data==8'hC7) begin frame_header<=rx_data;frame_state <= WAIT_CMD;end
                    end
                    WAIT_CMD: begin
                        // SOF is not a valid command: repeated headers restart the packet.
                        if (rx_data != SOF || frame_header!=SOF) begin
                            frame_cmd_byte <= rx_data;
                            frame_state <= WAIT_CHK;
                        end
                    end
                    WAIT_CHK: begin
                        frame_state <= WAIT_SOF;
                        if (rx_data == (frame_header ^ frame_cmd_byte)) begin
                          if(frame_header==8'hC4) begin
                            if (frame_cmd_byte[7:4] == 0) begin config_flags<=frame_cmd_byte[3:0];config_valid<=1;end
                            else begin bad_count<=bad_count+1'b1;last_error<=1'b1;end
                          end
                          else if(frame_header==8'hC7)begin
                            volume_reply_valid<=1;volume_reply_data<=frame_cmd_byte;
                          end
                          else if (!(voice_inhibit === 1'b1) && !VERIFIED_INPUT) begin
                            rx_count <= rx_count + 1'b1;
                            if (pending) begin
                                // 双读期间不覆盖快照；新事件留给下一次识别。
                                drop_count <= drop_count + 1'b1;
                                last_error <= 1'b1;
                            end else begin
                                pending <= 1'b1;
                                last_error <= 1'b0;
                                snapshot_cmd <= (frame_cmd_byte >= 8'd1 &&
                                                 frame_cmd_byte <= 8'd73) ?
                                                frame_cmd_byte[6:0] :
                                                `CMD_UNRECOGNIZED;
                                snapshot_result <= {SOF, 1'b0, frame_cmd_byte[6:0]};
                            end
                          end
                        end else begin
                            // Reuse a new header immediately instead of discarding it.
                            if (rx_data == SOF || rx_data == 8'hC4 || rx_data==8'hC7) begin frame_header<=rx_data;frame_state <= WAIT_CMD;end
                            bad_count <= bad_count + 1'b1;
                            last_error <= 1'b1;
                        end
                    end
                    default: frame_state <= WAIT_SOF;
                endcase
            end

            // 事务响应：初始化延时只用于等待 ASR-PRO 启动，不依赖模块握手。
            // Drain any already-committed local guard transaction under the
            // business gate; clearing its pending bit could stall release and
            // spuriously reset the chip during manual-key protection.
            if(VERIFIED_INPUT && asr_link_healthy && asr_verified_valid &&
               !(voice_inhibit===1'b1) && !pending)begin
                pending<=1;snapshot_cmd<=asr_verified_cmd;snapshot_result<={SOF,1'b0,asr_verified_cmd};
                rx_count<=rx_count+1'b1;last_error<=0;
            end
            case (state)
                IDLE: if (req_valid && req_ready) begin
                    if (req_op == 0) begin
                        init_count <= INIT_MS;
                        state <= INIT;
                    end else begin
                        rsp_valid <= 1'b1;
                        rsp_ok <= 1'b1;
                        rsp_result <= snapshot_result;
                        rsp_cmd <= snapshot_cmd;
                        if (req_op == 2) pending <= 1'b0;
                        state <= RESP;
                    end
                end
                INIT: begin
                    if (init_count == 0) begin
                        rsp_valid <= 1'b1;
                        rsp_ok <= 1'b1;
                        state <= RESP;
                    end else if (tick_ms) init_count <= init_count - 1'b1;
                end
                RESP: state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end

    // 仅供 ILA 观察的被动诊断总线；不参与控制。
    assign voice_diag = {3'b000, SOF, state, frame_state, pending, last_error,
                         rx_count, drop_count, bad_count, snapshot_cmd, snapshot_result};
endmodule
