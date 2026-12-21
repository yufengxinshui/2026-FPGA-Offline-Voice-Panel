`timescale 1ns / 1ps
// ============================================================================
// esp32_voice_ctrl：ESP32-S3 语音链路 FPGA 控制器（替代 ld3320_ctrl）
//   流程：EN 复位 → READY → SET_CONFIG → INIT_BEGIN → ADD_WORD×28 →
//         INIT_COMMIT → START → LISTEN(POLL/NOTIFY) → READ_RESULT → VERIFY → ACK
//   重传：同一请求 50ms×3 复用同一 SEQ；回读失败 3 次 → voice_abnormal + EN 复位
// ============================================================================
module esp32_voice_ctrl #(
    parameter integer CLK_HZ     = 50_000_000,
    parameter integer BAUD       = 115200,
    parameter integer RESET_MS   = 100,
    parameter integer READY_MS   = 5000,
    parameter integer ACK_MS     = 50,
    parameter integer POLL_MS    = 100,
    parameter integer RETRY_MAX  = 3,
    parameter integer VERIFY_MAX = 3,
    parameter integer WORD_NUM   = 28
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       init_req,
    input  wire       chip_reset_req,
    input  wire       voice_mode,
    input  wire       wake_en,
    input  wire       window_open,
    input  wire [7:0] window_gen,
    input  wire       window_renew,
    input  wire       numpad_open,   // r17.13：确认页语音数字词窗口（1=确认页打开）

    output wire       uart_tx,
    input  wire       uart_rx,
    output reg        esp_en,

    output reg  [7:0] voice_cmd_id,
    output reg        voice_event,
    output reg        voice_result_confirmed,
    output reg        unrecog_event,
    output reg  [1:0] readback_fail_cnt,
    output reg        voice_abnormal,
    output reg        init_done,
    output reg        init_error,
    output reg        busy,
    output reg  [3:0] state,

    output wire [7:0] dbg_rx_type,
    output wire [7:0] dbg_rx_seq,
    output wire [7:0] dbg_tx_type
);

    localparam integer MS      = CLK_HZ / 1000;
    localparam integer RESET_C = RESET_MS * MS;
    localparam integer READY_C = READY_MS * MS;
    localparam integer ACK_C   = ACK_MS * MS;
    localparam integer POLL_C  = POLL_MS * MS;
    localparam integer COOL_C  = 500 * MS;
    localparam integer WD_C    = 3000 * MS; /* UART 发送活动看门狗 */

    localparam [7:0] T_READY         = 8'h01;
    localparam [7:0] T_INIT_BEGIN    = 8'h02;
    localparam [7:0] T_ADD_WORD      = 8'h03;
    localparam [7:0] T_INIT_COMMIT   = 8'h04;
    localparam [7:0] T_START         = 8'h05;
    localparam [7:0] T_SET_CONFIG    = 8'h06;
    localparam [7:0] T_WINDOW_CTRL   = 8'h07;
    localparam [7:0] T_POLL_RESULT   = 8'h08;
    localparam [7:0] T_RESULT_NOTIFY = 8'h10;
    localparam [7:0] T_READ_RESULT   = 8'h11;
    localparam [7:0] T_RESULT_DATA   = 8'h12;
    localparam [7:0] T_RESULT_ACK    = 8'h13;
    localparam [7:0] T_ACK           = 8'h7F;

    // 必须与 esp_word_rom.v 的 WORDSET_CRC 同步（r17.16：回滚为「晓歌你好」后为 0xDB54）
    localparam [15:0] WORDSET_CRC = 16'hDB54;
    localparam [7:0]  CFG_GEN     = 8'd1;

    localparam [4:0] S_RESET     = 5'd1;
    localparam [4:0] S_WAIT_RDY  = 5'd2;
    localparam [4:0] S_CONFIG    = 5'd3;
    localparam [4:0] S_INIT_B    = 5'd4;
    localparam [4:0] S_ADD       = 5'd5;
    localparam [4:0] S_COMMIT    = 5'd6;
    localparam [4:0] S_START     = 5'd7;
    localparam [4:0] S_LISTEN    = 5'd8;
    localparam [4:0] S_READ      = 5'd9;
    localparam [4:0] S_ACK       = 5'd11;
    localparam [4:0] S_ERROR     = 5'd12;

    reg [4:0]  fsm;
    reg [31:0] timer;
    reg [31:0] wd_cnt;
    reg [7:0]  seq_ctr;
    reg [7:0]  req_type;
    reg [7:0]  req_seq;
    reg [4:0]  word_idx;
    reg [1:0]  retry_cnt;
    reg [1:0]  verify_cnt;
    reg [31:0] boot_id;
    reg [7:0]  last_ev;
    reg        last_valid;
    reg        ack_started;

    // 窗口镜像：cmd_arbiter 的 10s 窗口 -> ESP WINDOW_CTRL
    reg        mir_open;
    reg [7:0]  mir_gen;
    reg        win_busy;
    reg [2:0]  win_action;   // 0=CLOSE 1=OPEN 2=RENEW 3=NUMPAD_OPEN 4=NUMPAD_CLOSE
    reg [7:0]  win_gen_tx;

    // r17.13：确认页数字词窗口镜像（WINDOW_CTRL action 3=OPEN / 4=CLOSE）
    reg        np_mir;
    reg        np_busy;
    reg [1:0]  np_retry;
    reg [31:0] np_cool;
    reg [1:0]  win_retry;
    reg [31:0] win_cool;

    reg        s1_valid;
    reg [31:0] s1_boot;
    reg [7:0]  s1_ev;
    reg [7:0]  s1_wgen;
    reg [7:0]  s1_status;
    reg [7:0]  s1_cmd;
    reg [7:0]  s1_param;
    reg [15:0] s1_crc;
    reg        cfg_voice_mode; /* 已下发的语音模态，用于 S_LISTEN 检测运行时变化 */
    reg        cfg_wake_en;    /* 已下发的唤醒门控 */

    // ---------------- 接收 ----------------
    wire       rx_valid;
    wire [7:0] rx_byte;

    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (
        .clk(clk), .rst_n(rst_n), .rx(uart_rx),
        .rx_valid(rx_valid), .rx_data(rx_byte)
    );

    wire       frame_valid;
    wire       crc_error;
    wire [7:0] frame_type;
    wire [7:0] frame_seq;
    wire [6:0] frame_len;
    wire [5:0] pl_addr;
    wire [7:0] pl_data;
    voice_frame_rx #(.CLK_HZ(CLK_HZ), .TIMEOUT_MS(20)) u_frx (
        .clk(clk), .rst_n(rst_n),
        .rx_valid(rx_valid), .rx_data(rx_byte),
        .frame_valid(frame_valid), .crc_error(crc_error),
        .frame_type(frame_type), .frame_seq(frame_seq), .frame_len(frame_len),
        .payload_addr(pl_addr), .payload_data(pl_data)
    );

    assign dbg_rx_type = frame_type;
    assign dbg_rx_seq  = frame_seq;

    reg        cap_busy;
    reg        rx_ready;
    reg [3:0]  cap_idx;
    reg [7:0]  cap [0:11];
    reg [7:0]  cap_type;
    reg [7:0]  cap_seq;
    reg [6:0]  cap_len;

    assign pl_addr = cap_busy ? cap_idx : 6'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cap_busy <= 1'b0;
            rx_ready <= 1'b0;
            cap_idx  <= 4'd0;
            cap_type <= 8'd0;
            cap_seq  <= 8'd0;
            cap_len  <= 7'd0;
        end else begin
            rx_ready <= 1'b0;
            if (frame_valid) begin
                cap_type <= frame_type;
                cap_seq  <= frame_seq;
                cap_len  <= frame_len;
                cap_idx  <= 4'd0;
                cap_busy <= 1'b1;
            end else if (cap_busy) begin
                cap[cap_idx] <= pl_data;
                if (({3'b000, cap_idx} + 7'd1 >= cap_len) || (cap_idx == 4'd11)) begin
                    cap_busy <= 1'b0;
                    rx_ready <= 1'b1;
                end else begin
                    cap_idx <= cap_idx + 4'd1;
                end
            end
        end
    end

    // ---------------- 发送 ----------------
    reg        tx_req;
    reg [7:0]  tx_type;
    reg [7:0]  tx_seq;
    reg [7:0]  tx_bi;
    reg [15:0] tx_crc;
    reg [2:0]  tx_st;
    reg [7:0]  tx_byte;
    reg        tx_start;
    reg [7:0]  tx_type_in;
    reg [7:0]  tx_seq_in;
    reg [7:0]  tx_len_in;

    wire       tx_busy;
    wire       tx_line;
    wire       tx_idle = (tx_st == 3'd0);

    wire [7:0] rom_byte;
    wire [6:0] rom_len;
    wire [5:0] rom_byte_idx = (tx_bi >= 8'd7) ? (tx_bi[5:0] - 6'd7) : 6'd0;

    esp_word_rom u_rom (
        .word_idx(word_idx),
        .byte_idx(rom_byte_idx),
        .byte_out(rom_byte),
        .word_len_out(rom_len)
    );

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (
        .clk(clk), .rst_n(rst_n),
        .tx_data(tx_byte), .tx_start(tx_start),
        .tx(tx_line), .tx_busy(tx_busy)
    );

    assign uart_tx = tx_line;

    // 发送活动看门狗：正常监听态每 100ms 至少一次 POLL，若 3 秒没有任何
    // UART 发送活动（含发送状态机卡死），强制回 S_RESET 重新初始化。
    // S_WAIT_RDY 由自身 5 秒超时负责，不在此中断。
    wire wd_reset = (wd_cnt >= WD_C);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wd_cnt <= 32'd0;
        end else if (tx_req || tx_busy || fsm == S_WAIT_RDY || fsm == S_RESET) begin
            wd_cnt <= 32'd0;
        end else if (wd_cnt < WD_C) begin
            wd_cnt <= wd_cnt + 32'd1;
        end else begin
            wd_cnt <= 32'd0; /* 触发后清零，形成单拍脉冲，避免锁死在 S_RESET */
        end
    end
    assign dbg_tx_type = tx_type;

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

    function [6:0] hdr_len;
        input [7:0] t;
        begin
            case (t)
                T_INIT_BEGIN, T_INIT_COMMIT: hdr_len = 7'd4;
                T_ADD_WORD:                  hdr_len = 7'd0;
                T_START:                     hdr_len = 7'd1;
                T_SET_CONFIG:                hdr_len = 7'd5;
                T_WINDOW_CTRL:               hdr_len = 7'd2;
                T_READ_RESULT, T_RESULT_ACK: hdr_len = 7'd6;
                default:                     hdr_len = 7'd0;
            endcase
        end
    endfunction

    wire [6:0] tx_pl_len = (tx_type == T_ADD_WORD) ? rom_len : hdr_len(tx_type);

    function [7:0] payload_byte;
        input [7:0] t;
        input [7:0] i;
        begin
            case (t)
                T_INIT_BEGIN, T_INIT_COMMIT: begin
                    case (i)
                        8'd0: payload_byte = WORD_NUM[7:0];
                        8'd1: payload_byte = WORDSET_CRC[7:0];
                        8'd2: payload_byte = WORDSET_CRC[15:8];
                        8'd3: payload_byte = CFG_GEN;
                        default: payload_byte = 8'd0;
                    endcase
                end
                T_ADD_WORD: payload_byte = rom_byte;
                T_START: payload_byte = (i == 8'd0) ? CFG_GEN : 8'd0;
                T_SET_CONFIG: begin
                    case (i)
                        8'd0: payload_byte = {7'd0, voice_mode};
                        8'd1: payload_byte = {7'd0, wake_en};
                        8'd2: payload_byte = CFG_GEN;
                        default: payload_byte = 8'd0;
                    endcase
                end
                T_WINDOW_CTRL: begin
                    case (i)
                        8'd0: payload_byte = {5'd0, win_action};
                        8'd1: payload_byte = win_gen_tx;
                        default: payload_byte = 8'd0;
                    endcase
                end
                T_READ_RESULT, T_RESULT_ACK: begin
                    case (i)
                        8'd0: payload_byte = boot_id[7:0];
                        8'd1: payload_byte = boot_id[15:8];
                        8'd2: payload_byte = boot_id[23:16];
                        8'd3: payload_byte = boot_id[31:24];
                        8'd4: payload_byte = s1_ev;
                        8'd5: payload_byte = 8'd0;
                        default: payload_byte = 8'd0;
                    endcase
                end
                default: payload_byte = 8'd0;
            endcase
        end
    endfunction

    wire [7:0] byte_for_index =
        (tx_bi == 8'd0) ? 8'hAA :
        (tx_bi == 8'd1) ? 8'h55 :
        (tx_bi == 8'd2) ? 8'h01 :
        (tx_bi == 8'd3) ? tx_type :
        (tx_bi == 8'd4) ? tx_seq :
        (tx_bi == 8'd5) ? {1'b0, tx_pl_len} :
        (tx_bi == 8'd6) ? 8'h00 :
        (tx_bi < 8'd7 + tx_pl_len) ? payload_byte(tx_type, tx_bi - 8'd7) :
        (tx_bi == 8'd7 + tx_pl_len) ? tx_crc[7:0] :
        tx_crc[15:8];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_st    <= 3'd0;
            tx_start <= 1'b0;
            tx_byte  <= 8'd0;
            tx_bi    <= 8'd0;
            tx_crc   <= 16'hFFFF;
            tx_type  <= 8'd0;
            tx_seq   <= 8'd0;
        end else begin
            tx_start <= 1'b0;
            case (tx_st)
                3'd0: begin
                    if (tx_req) begin
                        tx_type <= tx_type_in;
                        tx_seq  <= tx_seq_in;
                        tx_bi   <= 8'd0;
                        tx_crc  <= 16'hFFFF;
                        tx_st   <= 3'd1;
                    end
                end
                3'd1: begin
                    tx_byte  <= byte_for_index;
                    if (tx_bi >= 8'd2 && tx_bi < (8'd7 + tx_pl_len)) begin
                        tx_crc <= crc_step(tx_crc, byte_for_index);
                    end
                    tx_start <= 1'b1;
                    tx_st    <= 3'd2;
                end
                3'd2: begin
                    if (tx_busy) tx_st <= 3'd3;
                end
                3'd3: begin
                    if (!tx_busy) begin
                        if (tx_bi + 8'd1 >= 8'd7 + tx_pl_len + 8'd2) begin
                            tx_st <= 3'd0;
                        end else begin
                            tx_bi <= tx_bi + 8'd1;
                            tx_st <= 3'd1;
                        end
                    end
                end
                default: tx_st <= 3'd0;
            endcase
        end
    end

    // ---------------- 接收字段 ----------------
    wire ack_ok  = rx_ready && (cap_type == T_ACK) && (cap_len >= 7'd3) &&
                   (cap[0] == req_type) && (cap[1] == req_seq) && (cap[2] == 8'd0);
    wire ack_bad = rx_ready && (cap_type == T_ACK) && (cap_len >= 7'd3) &&
                   (cap[0] == req_type) && (cap[1] == req_seq) && (cap[2] != 8'd0);
    wire is_result = rx_ready && ((cap_type == T_RESULT_NOTIFY) || (cap_type == T_RESULT_DATA)) &&
                     (cap_len >= 7'd12);
    wire is_ready  = rx_ready && (cap_type == T_READY) && (cap_len >= 7'd15);

    wire [7:0] res_ev     = {cap[5], cap[4]};
    wire [7:0] res_status = cap[7];
    wire [7:0] res_cmd    = cap[8];
    wire [7:0] res_param  = cap[9];

    wire data_match_req = rx_ready && (cap_type == T_RESULT_DATA) && (cap_seq == req_seq) &&
                          (cap_len >= 7'd12) &&
                          ({cap[3], cap[2], cap[1], cap[0]} == s1_boot) &&
                          ({cap[5], cap[4]} == s1_ev);

    wire snapshot_match = (cap[0] == s1_boot[7:0]) && (cap[1] == s1_boot[15:8]) &&
                          (cap[2] == s1_boot[23:16]) && (cap[3] == s1_boot[31:24]) &&
                          ({cap[5], cap[4]} == s1_ev) && (cap[6] == s1_wgen) &&
                          (cap[7] == s1_status) && (cap[8] == s1_cmd) &&
                          (cap[9] == s1_param) && (cap[10] == s1_crc[7:0]) &&
                          (cap[11] == s1_crc[15:8]);

    wire [7:0] use_seq = (retry_cnt == 2'd0) ? seq_ctr : req_seq;

    wire win_need_open  = window_open && (!mir_open || (window_gen != mir_gen));
    wire win_need_close = !window_open && mir_open;
    wire win_need       = (win_need_open || win_need_close) && (win_cool == 32'd0);
    wire win_need_renew = window_open && mir_open && (window_gen == mir_gen) &&
                          window_renew && (win_cool == 32'd0);

    // r17.13：确认页数字词窗口镜像（电平变化即发一帧，丢帧由重传+冷却重试兜底）
    wire np_need_open  = numpad_open && !np_mir;
    wire np_need_close = !numpad_open && np_mir;
    wire np_need       = (np_need_open || np_need_close) && (np_cool == 32'd0);

    // ---------------- 主状态机 ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fsm                    <= S_RESET;
            timer                  <= 32'd0;
            seq_ctr                <= 8'd0;
            req_type               <= 8'd0;
            req_seq                <= 8'd0;
            word_idx               <= 5'd0;
            retry_cnt              <= 2'd0;
            verify_cnt             <= 2'd0;
            boot_id                <= 32'd0;
            last_ev                <= 8'd0;
            last_valid             <= 1'b0;
            ack_started            <= 1'b0;
            mir_open               <= 1'b0;
            mir_gen                <= 8'd0;
            win_busy               <= 1'b0;
            win_action             <= 3'd0;
            win_gen_tx             <= 8'd0;
            win_retry              <= 2'd0;
            win_cool               <= 32'd0;
            np_mir                 <= 1'b0;
            np_busy                <= 1'b0;
            np_retry               <= 2'd0;
            np_cool                <= 32'd0;
            s1_valid               <= 1'b0;
            s1_boot                <= 32'd0;
            s1_ev                  <= 8'd0;
            s1_wgen                <= 8'd0;
            s1_status              <= 8'd0;
            s1_cmd                 <= 8'd0;
            s1_param               <= 8'd0;
            s1_crc                 <= 16'd0;
            tx_req                 <= 1'b0;
            tx_type_in             <= 8'd0;
            tx_seq_in              <= 8'd0;
            tx_len_in              <= 8'd0;
            esp_en                 <= 1'b0;
            voice_cmd_id           <= 8'd0;
            voice_event            <= 1'b0;
            voice_result_confirmed <= 1'b0;
            unrecog_event          <= 1'b0;
            readback_fail_cnt      <= 2'd0;
            voice_abnormal         <= 1'b0;
            init_done              <= 1'b0;
            init_error             <= 1'b0;
            busy                   <= 1'b1;
            state                  <= 4'd1;
            cfg_voice_mode         <= 1'b1;
            cfg_wake_en            <= 1'b0;
        end else begin
            voice_event            <= 1'b0;
            voice_result_confirmed <= 1'b0;
            unrecog_event          <= 1'b0;
            voice_abnormal         <= 1'b0;
            init_error             <= 1'b0;
            tx_req                 <= 1'b0;

            if (win_cool != 32'd0) win_cool <= win_cool - 32'd1;
            if (np_cool != 32'd0) np_cool <= np_cool - 32'd1;

            if (chip_reset_req || init_req || wd_reset) begin
                fsm        <= S_RESET;
                timer      <= 32'd0;
                init_done  <= 1'b0;
                busy       <= 1'b1;
                s1_valid   <= 1'b0;
                last_valid <= 1'b0;
                retry_cnt  <= 2'd0;
                mir_open   <= 1'b0;
                mir_gen    <= 8'd0;
                win_busy   <= 1'b0;
                win_cool   <= 32'd0;
                np_mir     <= 1'b0;
                np_busy    <= 1'b0;
                np_cool    <= 32'd0;
            end else begin
                case (fsm)
                    S_RESET: begin
                        state     <= 4'd1;
                        esp_en    <= 1'b0;
                        init_done <= 1'b0;
                        busy      <= 1'b1;
                        if (timer >= RESET_C) begin
                            esp_en <= 1'b1;
                            timer  <= 32'd0;
                            fsm    <= S_WAIT_RDY;
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    S_WAIT_RDY: begin
                        state <= 4'd2;
                        if (is_ready) begin
                            boot_id   <= {cap[3], cap[2], cap[1], cap[0]};
                            timer     <= 32'd0;
                            retry_cnt <= 2'd0;
                            fsm       <= S_CONFIG;
                        end else if (timer >= READY_C) begin
                            init_error <= 1'b1;
                            fsm        <= S_ERROR;
                            timer      <= 32'd0;
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    S_CONFIG, S_INIT_B, S_ADD, S_COMMIT, S_START: begin
                        if (timer == 32'd0) begin
                            if (fsm == S_CONFIG)      begin req_type <= T_SET_CONFIG;  tx_len_in <= 8'd5; end
                            else if (fsm == S_INIT_B) begin req_type <= T_INIT_BEGIN;  tx_len_in <= 8'd4; end
                            else if (fsm == S_ADD)    begin req_type <= T_ADD_WORD;    tx_len_in <= rom_len; end
                            else if (fsm == S_COMMIT) begin req_type <= T_INIT_COMMIT; tx_len_in <= 8'd4; end
                            else                      begin req_type <= T_START;       tx_len_in <= 8'd1; end
                            req_seq    <= use_seq;
                            tx_type_in <= (fsm == S_CONFIG) ? T_SET_CONFIG :
                                          (fsm == S_INIT_B) ? T_INIT_BEGIN :
                                          (fsm == S_ADD)    ? T_ADD_WORD :
                                          (fsm == S_COMMIT) ? T_INIT_COMMIT : T_START;
                            tx_seq_in  <= use_seq;
                            tx_req     <= 1'b1;
                            if (retry_cnt == 2'd0) seq_ctr <= seq_ctr + 8'd1;
                            timer      <= 32'd1;
                        end else if (ack_ok) begin
                            retry_cnt <= 2'd0;
                            timer     <= 32'd0;
                            if (fsm == S_CONFIG) begin
                                cfg_voice_mode <= voice_mode;
                                cfg_wake_en    <= wake_en;
                                fsm            <= S_INIT_B;
                            end
                            else if (fsm == S_INIT_B)  begin word_idx <= 5'd0; fsm <= S_ADD; end
                            else if (fsm == S_ADD) begin
                                if (word_idx + 5'd1 >= WORD_NUM[4:0]) fsm <= S_COMMIT;
                                else word_idx <= word_idx + 5'd1;
                            end
                            else if (fsm == S_COMMIT)  fsm <= S_START;
                            else begin
                                init_done <= 1'b1;
                                busy      <= 1'b0;
                                state     <= 4'd4;
                                fsm       <= S_LISTEN;
                            end
                        end else if (ack_bad) begin
                            timer <= 32'd0;
                            fsm   <= S_ERROR;
                        end else if (timer >= ACK_C) begin
                            if (retry_cnt >= RETRY_MAX - 1) begin
                                init_error <= 1'b1;
                                fsm        <= S_ERROR;
                                timer      <= 32'd0;
                            end else begin
                                retry_cnt <= retry_cnt + 2'd1;
                                timer     <= 32'd0;
                            end
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    S_LISTEN: begin
                        state <= 4'd4;
                        busy  <= 1'b0;
                        if (is_ready) begin
                            // ESP 重启（如串口 DTR/RTS 翻转）：重新写词并初始化
                            boot_id    <= {cap[3], cap[2], cap[1], cap[0]};
                            s1_valid   <= 1'b0;
                            last_valid <= 1'b0;
                            retry_cnt  <= 2'd0;
                            verify_cnt <= 2'd0;
                            readback_fail_cnt <= 2'd0;
                            init_done  <= 1'b0;
                            busy       <= 1'b1;
                            timer      <= 32'd0;
                            mir_open   <= 1'b0;
                            mir_gen    <= 8'd0;
                            win_busy   <= 1'b0;
                            win_cool   <= 32'd0;
                            np_mir     <= 1'b0;
                            np_busy    <= 1'b0;
                            np_cool    <= 32'd0;
                            fsm        <= S_CONFIG;
                        end else if (win_busy) begin
                            // 窗口镜像帧：50ms x3 同 SEQ 重传
                            if (ack_ok) begin
                                mir_open <= (win_action != 3'd0);
                                mir_gen  <= win_gen_tx;
                                win_busy <= 1'b0;
                                timer    <= 32'd0;
                            end else if (ack_bad) begin
                                win_busy <= 1'b0;
                                win_cool <= COOL_C;
                                timer    <= 32'd0;
                            end else if (timer >= ACK_C) begin
                                if (win_retry >= RETRY_MAX - 1) begin
                                    win_busy <= 1'b0;
                                    win_cool <= COOL_C;
                                    timer    <= 32'd0;
                                end else begin
                                    win_retry  <= win_retry + 2'd1;
                                    tx_type_in <= T_WINDOW_CTRL;
                                    tx_seq_in  <= req_seq;
                                    tx_len_in  <= 8'd2;
                                    tx_req     <= 1'b1;
                                    timer      <= 32'd1;
                                end
                            end else begin
                                timer <= timer + 32'd1;
                            end
                        end else if (np_busy) begin
                            // r17.13：确认页数字词窗口帧，50ms x3 同 SEQ 重传
                            if (ack_ok) begin
                                np_mir  <= (win_action == 3'd3);
                                np_busy <= 1'b0;
                                timer   <= 32'd0;
                            end else if (ack_bad) begin
                                np_busy <= 1'b0;
                                np_cool <= COOL_C;
                                timer   <= 32'd0;
                            end else if (timer >= ACK_C) begin
                                if (np_retry >= RETRY_MAX - 1) begin
                                    np_busy <= 1'b0;
                                    np_cool <= COOL_C;
                                    timer   <= 32'd0;
                                end else begin
                                    np_retry   <= np_retry + 2'd1;
                                    tx_type_in <= T_WINDOW_CTRL;
                                    tx_seq_in  <= req_seq;
                                    tx_len_in  <= 8'd2;
                                    tx_req     <= 1'b1;
                                    timer      <= 32'd1;
                                end
                            end else begin
                                timer <= timer + 32'd1;
                            end
                        end else if (is_result && tx_idle) begin
                            if (last_valid && (res_ev == last_ev)) begin
                                req_type   <= T_RESULT_ACK;
                                req_seq    <= seq_ctr;
                                seq_ctr    <= seq_ctr + 8'd1;
                                tx_type_in <= T_RESULT_ACK;
                                tx_seq_in  <= seq_ctr;
                                tx_len_in  <= 8'd6;
                                tx_req     <= 1'b1;
                                timer      <= 32'd0;
                            end else begin
                                s1_valid   <= 1'b1;
                                s1_boot    <= {cap[3], cap[2], cap[1], cap[0]};
                                s1_ev      <= res_ev;
                                s1_wgen    <= cap[6];
                                s1_status  <= res_status;
                                s1_cmd     <= res_cmd;
                                s1_param   <= res_param;
                                s1_crc     <= {cap[11], cap[10]};
                                verify_cnt <= 2'd0;
                                req_type   <= T_READ_RESULT;
                                req_seq    <= seq_ctr;
                                seq_ctr    <= seq_ctr + 8'd1;
                                tx_type_in <= T_READ_RESULT;
                                tx_seq_in  <= seq_ctr;
                                tx_len_in  <= 8'd6;
                                tx_req     <= 1'b1;
                                timer      <= 32'd0;
                                fsm        <= S_READ;
                            end
                        end else if (tx_idle &&
                                     ((voice_mode != cfg_voice_mode) ||
                                      (wake_en != cfg_wake_en))) begin
                            // P0：运行时模式/唤醒变化，走软重配；不拉 EN、不重启 ESP
                            busy      <= 1'b1;
                            init_done <= 1'b0;
                            timer     <= 32'd0;
                            mir_open  <= 1'b0;
                            win_busy  <= 1'b0;
                            np_mir    <= 1'b0;
                            np_busy   <= 1'b0;
                            np_cool   <= 32'd0;
                            fsm       <= S_CONFIG;
                        end else if (tx_idle && win_need) begin
                            win_action <= win_need_open ? 3'd1 : 3'd0;
                            win_gen_tx <= window_gen;
                            req_type   <= T_WINDOW_CTRL;
                            req_seq    <= seq_ctr;
                            seq_ctr    <= seq_ctr + 8'd1;
                            tx_type_in <= T_WINDOW_CTRL;
                            tx_seq_in  <= seq_ctr;
                            tx_len_in  <= 8'd2;
                            tx_req     <= 1'b1;
                            win_retry  <= 2'd0;
                            win_busy   <= 1'b1;
                            timer      <= 32'd1;
                        end else if (tx_idle && win_need_renew) begin
                            win_action <= 3'd2;
                            win_gen_tx <= window_gen;
                            req_type   <= T_WINDOW_CTRL;
                            req_seq    <= seq_ctr;
                            seq_ctr    <= seq_ctr + 8'd1;
                            tx_type_in <= T_WINDOW_CTRL;
                            tx_seq_in  <= seq_ctr;
                            tx_len_in  <= 8'd2;
                            tx_req     <= 1'b1;
                            win_retry  <= 2'd0;
                            win_busy   <= 1'b1;
                            timer      <= 32'd1;
                        end else if (tx_idle && np_need) begin
                            // r17.13：确认页数字词窗口 OPEN(3)/CLOSE(4)，payload 仍为 action+gen
                            win_action <= np_need_open ? 3'd3 : 3'd4;
                            win_gen_tx <= 8'd0;
                            req_type   <= T_WINDOW_CTRL;
                            req_seq    <= seq_ctr;
                            seq_ctr    <= seq_ctr + 8'd1;
                            tx_type_in <= T_WINDOW_CTRL;
                            tx_seq_in  <= seq_ctr;
                            tx_len_in  <= 8'd2;
                            tx_req     <= 1'b1;
                            np_retry   <= 2'd0;
                            np_busy    <= 1'b1;
                            timer      <= 32'd1;
                        end else if (timer >= POLL_C && tx_idle) begin
                            req_type   <= T_POLL_RESULT;
                            req_seq    <= seq_ctr;
                            seq_ctr    <= seq_ctr + 8'd1;
                            tx_type_in <= T_POLL_RESULT;
                            tx_seq_in  <= seq_ctr;
                            tx_len_in  <= 8'd0;
                            tx_req     <= 1'b1;
                            timer      <= 32'd0;
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    S_READ: begin
                        state <= 4'd5;
                        if (is_ready) begin
                            // ESP 重启：放弃本次回读，重新写词并初始化
                            boot_id    <= {cap[3], cap[2], cap[1], cap[0]};
                            s1_valid   <= 1'b0;
                            last_valid <= 1'b0;
                            retry_cnt  <= 2'd0;
                            verify_cnt <= 2'd0;
                            readback_fail_cnt <= 2'd0;
                            init_done  <= 1'b0;
                            busy       <= 1'b1;
                            timer      <= 32'd0;
                            mir_open   <= 1'b0;
                            mir_gen    <= 8'd0;
                            win_busy   <= 1'b0;
                            win_cool   <= 32'd0;
                            np_mir     <= 1'b0;
                            np_busy    <= 1'b0;
                            np_cool    <= 32'd0;
                            fsm        <= S_CONFIG;
                        end else if (data_match_req) begin
                            if (snapshot_match) begin
                                verify_cnt <= 2'd0;
                                fsm        <= S_ACK;
                                timer      <= 32'd0;
                            end else if (verify_cnt >= VERIFY_MAX - 1) begin
                                voice_abnormal    <= 1'b1;
                                readback_fail_cnt <= 2'd3;
                                fsm               <= S_ERROR;
                                timer             <= 32'd0;
                            end else begin
                                // 同 SEQ 重发：ESP 初始化后可能有请求积压，响应会晚到，
                                // 换新 SEQ 会让所有晚到响应都对不上而误判回读失败
                                verify_cnt <= verify_cnt + 2'd1;
                                tx_type_in <= T_READ_RESULT;
                                tx_seq_in  <= req_seq;
                                tx_len_in  <= 8'd6;
                                tx_req     <= 1'b1;
                                timer      <= 32'd0;
                            end
                        end else if (timer >= ACK_C) begin
                            if (verify_cnt >= VERIFY_MAX - 1) begin
                                voice_abnormal    <= 1'b1;
                                readback_fail_cnt <= 2'd3;
                                fsm               <= S_ERROR;
                                timer             <= 32'd0;
                            end else begin
                                verify_cnt <= verify_cnt + 2'd1;
                                tx_type_in <= T_READ_RESULT;
                                tx_seq_in  <= req_seq;
                                tx_len_in  <= 8'd6;
                                tx_req     <= 1'b1;
                                timer      <= 32'd0;
                            end
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    S_ACK: begin
                        state <= 4'd6;
                        if (timer == 32'd0) begin
                            /* 等待发送通道空闲后发 ACK；tx_req 单拍脉冲若落在
                             * UART 忙时会被丢弃，此前会永久停在 S_ACK。
                             * timer 保持 0 并在每拍重新拉高 tx_req，直到被接受 */
                            if (tx_idle) begin
                                req_type    <= T_RESULT_ACK;
                                req_seq     <= seq_ctr;
                                seq_ctr     <= seq_ctr + 8'd1;
                                tx_type_in  <= T_RESULT_ACK;
                                tx_seq_in   <= seq_ctr;
                                tx_len_in   <= 8'd6;
                                tx_req      <= 1'b1;
                                ack_started <= 1'b0;
                                timer       <= 32'd1;
                            end
                        end else if (!tx_idle) begin
                            ack_started <= 1'b1;
                            timer       <= timer + 32'd1;
                        end else if (ack_started) begin
                            last_ev    <= s1_ev;
                            last_valid <= 1'b1;
                            s1_valid   <= 1'b0;
                            retry_cnt  <= 2'd0;
                            readback_fail_cnt <= 2'd0;
                            if (s1_status == 8'd1) begin
                                unrecog_event <= 1'b1;
                            end else begin
                                voice_cmd_id           <= s1_cmd;
                                voice_event            <= 1'b1;
                                voice_result_confirmed <= 1'b1;
                            end
                            timer <= 32'd0;
                            fsm   <= S_LISTEN;
                        end else if (timer >= ACK_C) begin
                            /* 兜底：ACK 始终未被发送通道接受，放弃本次 ACK
                             * 直接回监听，避免永久卡死（ESP 会重发 NOTIFY） */
                            last_ev    <= s1_ev;
                            last_valid <= 1'b1;
                            s1_valid   <= 1'b0;
                            retry_cnt  <= 2'd0;
                            readback_fail_cnt <= 2'd0;
                            timer <= 32'd0;
                            fsm   <= S_LISTEN;
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    S_ERROR: begin
                        state     <= 4'd7;
                        busy      <= 1'b1;
                        init_done <= 1'b0;
                        if (timer >= RESET_C) begin
                            timer <= 32'd0;
                            fsm   <= S_RESET;
                        end else begin
                            timer <= timer + 32'd1;
                        end
                    end

                    default: fsm <= S_RESET;
                endcase
            end
        end
    end

endmodule
