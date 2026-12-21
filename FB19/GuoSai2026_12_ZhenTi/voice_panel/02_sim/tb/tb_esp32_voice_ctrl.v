`timescale 1ns / 1ps
// ============================================================================
// testbench : tb_esp32_voice_ctrl（WP4 协议异常注入）
// 覆盖：
//   T1 正常初始化 + 普通命令（0x01）
//   T2 NOTIFY 丢失，由 POLL 发现结果（0x02）
//   T3 连续 3 次回读被篡改 -> voice_abnormal + EN 复位 + 重新初始化
// 自检：SELFCHECK: PASS/FAIL
// ============================================================================
module tb_esp32_voice_ctrl;

    localparam integer CLK_HZ = 50_000_000;

    reg clk = 1'b0;
    always #10 clk = ~clk;

    reg rst_n = 1'b0;

    // 模型注入
    reg        inject = 1'b0;
    reg  [7:0] inj_cmd = 8'd0;
    reg  [7:0] inj_status = 8'd0;
    reg        drop_notify = 1'b0;
    reg  [3:0] bad_reads = 4'd0;
    reg  [3:0] drop_acks = 4'd2;   // 初始化前 2 个 ACK 丢弃，验证同 SEQ 重传

    wire       dut_uart_tx;
    wire       model_uart_tx;
    wire       model_busy;
    wire       esp_en;

    wire [7:0] voice_cmd_id;
    wire       voice_event;
    wire       voice_confirmed;
    wire       voice_unrecog;
    wire [1:0] fail_cnt;
    wire       voice_abnormal;
    wire       init_done;
    wire       init_error;
    wire       busy;
    wire [3:0] state;

    esp32_voice_ctrl #(
        .CLK_HZ      (CLK_HZ),
        .BAUD        (115200),
        .RESET_MS    (1),
        .READY_MS    (50),
        .ACK_MS      (10),
        .POLL_MS     (5),
        .RETRY_MAX   (3),
        .VERIFY_MAX  (3),
        .WORD_NUM    (20)
    ) dut (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .init_req              (1'b0),
        .chip_reset_req        (1'b0),
        .voice_mode            (1'b0),
        .wake_en               (1'b0),
        .window_open           (1'b0),
        .window_gen            (8'd0),
        .window_renew          (1'b0),
        .numpad_open           (1'b0),
        .uart_tx               (dut_uart_tx),
        .uart_rx               (model_uart_tx),
        .esp_en                (esp_en),
        .voice_cmd_id          (voice_cmd_id),
        .voice_event           (voice_event),
        .voice_result_confirmed(voice_confirmed),
        .unrecog_event         (voice_unrecog),
        .readback_fail_cnt     (fail_cnt),
        .voice_abnormal        (voice_abnormal),
        .init_done             (init_done),
        .init_error            (init_error),
        .busy                  (busy),
        .state                 (state),
        .dbg_rx_type           (),
        .dbg_rx_seq            (),
        .dbg_tx_type           ()
    );

    model_esp32_proto #(
        .CLK_HZ  (CLK_HZ),
        .BAUD    (115200),
        .BOOT_ID (32'hA5A51234)
    ) model (
        .clk         (clk),
        .rst_n       (rst_n),
        .esp_en      (esp_en),
        .dut_tx      (dut_uart_tx),
        .dut_rx      (model_uart_tx),
        .busy        (model_busy),
        .inject      (inject),
        .inj_cmd     (inj_cmd),
        .inj_status  (inj_status),
        .drop_notify (drop_notify),
        .bad_reads   (bad_reads),
        .drop_acks   (drop_acks)
    );

    // ---------------- 观测 ----------------
    integer ev_cnt = 0;
    integer conf_cnt = 0;
    integer abn_cnt = 0;
    integer init_rise = 0;
    integer unrec_cnt = 0;
    reg [7:0] last_cmd = 8'd0;
    reg init_d = 1'b0;
    reg en_low_seen = 1'b0;
    integer fails = 0;
    integer cyc = 0;
    integer ev_target = 0;

    always @(posedge clk) begin
        if (!rst_n) begin
            ev_cnt <= 0; conf_cnt <= 0; abn_cnt <= 0; init_rise <= 0;
            unrec_cnt <= 0; last_cmd <= 8'd0; init_d <= 1'b0; en_low_seen <= 1'b0;
        end else begin
            if (voice_event) begin
                ev_cnt <= ev_cnt + 1;
                last_cmd <= voice_cmd_id;
            end
            if (voice_confirmed) conf_cnt <= conf_cnt + 1;
            if (voice_abnormal)  abn_cnt <= abn_cnt + 1;
            if (voice_unrecog)   unrec_cnt <= unrec_cnt + 1;
            if (!esp_en)         en_low_seen <= 1'b1;
            init_d <= init_done;
            if (init_done && !init_d) init_rise <= init_rise + 1;
        end
    end

    task pulse_inject;
        input [7:0] cmd;
        input [7:0] status;
        begin
            cyc = 0;
            while (model_busy && (cyc < 2_000_000)) begin
                @(posedge clk); cyc = cyc + 1;
            end
            inj_cmd    = cmd;
            inj_status = status;
            @(negedge clk); inject = 1'b1;
            @(negedge clk); inject = 1'b0;
        end
    endtask

    task wait_event;
        input integer max_cyc;
        begin
            cyc = 0;
            while ((ev_cnt < ev_target) && (cyc < max_cyc)) begin
                @(posedge clk); cyc = cyc + 1;
            end
            if (ev_cnt < ev_target) begin
                fails = fails + 1;
                $display("FAIL: timeout waiting event (ev_cnt=%0d target=%0d)", ev_cnt, ev_target);
            end else if (last_cmd !== inj_cmd) begin
                fails = fails + 1;
                $display("FAIL: cmd mismatch last=0x%02X exp=0x%02X", last_cmd, inj_cmd);
            end
        end
    endtask

    task wait_abnormal;
        input integer max_cyc;
        begin
            cyc = 0;
            while ((abn_cnt == 0) && (cyc < max_cyc)) begin
                @(posedge clk); cyc = cyc + 1;
            end
            if (abn_cnt == 0) begin
                fails = fails + 1;
                $display("FAIL: timeout waiting voice_abnormal");
            end
        end
    endtask

    task wait_init_rise;
        input integer target;
        input integer max_cyc;
        begin
            cyc = 0;
            while ((init_rise < target) && (cyc < max_cyc)) begin
                @(posedge clk); cyc = cyc + 1;
            end
            if (init_rise < target) begin
                fails = fails + 1;
                $display("FAIL: timeout waiting init_rise>=%0d (got %0d)", target, init_rise);
            end
        end
    endtask

    task wait_en_low;
        input integer max_cyc;
        begin
            cyc = 0;
            while (!en_low_seen && (cyc < max_cyc)) begin
                @(posedge clk); cyc = cyc + 1;
            end
            if (!en_low_seen) begin
                fails = fails + 1;
                $display("FAIL: ESP EN never went low after abnormal");
            end
        end
    endtask

    initial begin
        #1000 rst_n = 1'b1;

        // T1：初始化
        wait_init_rise(1, 10_000_000);      // 200 ms
        if (init_done !== 1'b1) begin
            fails = fails + 1;
            $display("FAIL: init_done not high");
        end
        $display("INFO: init done (after %0d dropped ACK), state=%0d", drop_acks, state);

        // T1：普通命令 0x01
        ev_target = ev_cnt + 1;
        pulse_inject(8'h01, 8'd0);
        wait_event(3_000_000);              // 60 ms
        if (last_cmd === 8'h01 || ev_cnt >= ev_target) begin
            $display("INFO: T1 voice cmd=0x%02X confirmed=%0d", last_cmd, conf_cnt);
        end

        // T2：NOTIFY 丢失，POLL 发现 0x02
        drop_notify = 1'b1;
        ev_target = ev_cnt + 1;
        pulse_inject(8'h02, 8'd0);
        wait_event(4_000_000);              // 80 ms
        drop_notify = 1'b0;
        $display("INFO: T2 voice cmd=0x%02X (poll discover)", last_cmd);

        // T3：三次回读被篡改 -> abnormal -> EN 复位 -> 重新初始化
        en_low_seen = 1'b0;
        ev_target = ev_cnt + 1;
        bad_reads = 4'd3;
        pulse_inject(8'h05, 8'd0);
        wait_abnormal(3_000_000);           // 60 ms
        wait_en_low(3_000_000);
        bad_reads = 4'd0;
        wait_init_rise(2, 12_000_000);      // 240 ms
        $display("INFO: T3 abnormal=%0d en_low=%0d init_rise=%0d", abn_cnt, en_low_seen, init_rise);

        if (abn_cnt < 1) begin
            fails = fails + 1;
            $display("FAIL: voice_abnormal not asserted");
        end
        if (fail_cnt !== 2'd3) begin
            fails = fails + 1;
            $display("FAIL: readback_fail_cnt=%0d (expect 3, may be cleared by reinit)", fail_cnt);
        end

        if (fails == 0) begin
            $display("SELFCHECK: PASS checks=6 fails=0 ev=%0d init_rise=%0d", ev_cnt, init_rise);
        end else begin
            $display("SELFCHECK: FAIL fails=%0d ev=%0d abn=%0d init_rise=%0d",
                     fails, ev_cnt, abn_cnt, init_rise);
        end
        $finish;
    end

    // 全局超时
    initial begin
        #600_000_000;                       // 600 ms
        $display("SELFCHECK: FAIL global timeout");
        $finish;
    end

endmodule
