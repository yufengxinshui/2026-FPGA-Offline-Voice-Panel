`timescale 1ns / 1ps
// ============================================================================
// testbench : tb_ld3320_ctrl
// 验证对象 : ld3320_ctrl + ld3320_spi + model_ld3320
// 覆盖     : 复位/初始化 24 写/19 词/启动 ASR/有效结果/回读失败 1-3 次/
//            复位恢复/无法识别/非法 ID/初始化失败/复位请求/重新监听/SPI 时序
// 自检     : 末尾输出 SELFCHECK: PASS/FAIL, checks=N, fails=M
// ============================================================================

module tb_ld3320_ctrl;

    // ---------------- 时钟/复位 ----------------
    reg clk;
    reg rst_n;

    // ---------------- DUT 接口 ----------------
    reg         init_req;
    reg         chip_reset_req;
    wire        voice_cs_n;
    wire        voice_sclk;
    wire        voice_mosi;
    wire        voice_miso;
    wire        voice_rst_n;
    wire        voice_int_n;
    wire [7:0]  voice_cmd_id;
    wire        voice_event;
    wire        voice_result_confirmed;
    wire        unrecog_event;
    wire [1:0]  readback_fail_cnt;
    wire        voice_abnormal;
    wire        init_done;
    wire        init_error;
    wire        busy;
    wire [3:0]  state;

    // ---------------- 模型注入 ----------------
    reg         inject_valid;
    reg         inject_unrecog;
    reg         inject_status_mismatch;
    reg [3:0]   inject_mismatch_times;
    reg         inject_illegal_id;
    reg [7:0]   inject_word_id;
    reg [7:0]   inject_ba;
    reg         inject_no_irq;
    reg         inject_spi_dead;
    reg         inject_reset_stuck;

    // ---------------- 模型观测 ----------------
    wire [7:0]  word_count;
    wire [7:0]  last_word_id;
    wire [7:0]  reset_count;
    wire [15:0] trans_count;
    wire        protocol_error;
    wire        word_overflow;
    wire        model_irq_n;

    // ---------------- 独立 SPI 时序实例 ----------------
    reg         spi_t_start;
    reg         spi_t_rw;
    reg  [7:0]  spi_t_addr;
    reg  [7:0]  spi_t_wdata;
    wire        spi_t_busy;
    wire        spi_t_done;
    wire [7:0]  spi_t_rdata;
    wire        spi_t_sclk;
    wire        spi_t_cs_n;
    wire        spi_t_mosi;
    reg         spi_t_miso;

    // ---------------- 自检计数 ----------------
    integer checks;
    integer fails;
    integer event_cnt;
    integer confirmed_cnt;
    integer unrecog_cnt;
    integer abnormal_cnt;
    reg [7:0] last_id;
    reg [1:0] abnormal_fail_cnt;
    integer last_wr_idx;
    integer last_rd_idx;
    integer prev;
    integer prev_reset;
    integer spi_t_edges;

    // ---------------- 期望序列 ----------------
    reg [7:0] exp_wr_addr [0:23];
    reg [7:0] exp_wr_data [0:23];
    integer   exp_len [0:19];

    // ---------------- DUT ----------------
    ld3320_ctrl #(
        .CLK_HZ       (50_000_000),
        .SCLK_HZ      (1_000_000),
        .DELAY_SCALE  (1000),
        .RESET_MS     (1),
        .CS_GAP_MS    (1),
        .WORD_NUM     (20),
        .VERIFY_RETRY (3)
    ) dut (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .init_req              (init_req),
        .chip_reset_req        (chip_reset_req),
        .tune_mic_gain         (8'h38),
        .tune_vad              (8'h38),
        .tune_vad_start        (8'h28),
        .tune_pass_frame       (8'h05),
        .voice_cs_n            (voice_cs_n),
        .voice_sclk            (voice_sclk),
        .voice_mosi            (voice_mosi),
        .voice_miso            (voice_miso),
        .voice_rst_n           (voice_rst_n),
        .voice_int_n           (voice_int_n),
        .voice_cmd_id          (voice_cmd_id),
        .voice_event           (voice_event),
        .voice_result_confirmed(voice_result_confirmed),
        .unrecog_event         (unrecog_event),
        .readback_fail_cnt     (readback_fail_cnt),
        .voice_abnormal        (voice_abnormal),
        .init_done             (init_done),
        .init_error            (init_error),
        .busy                  (busy),
        .state                 (state)
    );

    // ---------------- 模型 ----------------
    model_ld3320 #(
        .IRQ_DELAY_CYCLES (20000)
    ) u_model (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .cs_n                  (voice_cs_n),
        .sclk                  (voice_sclk),
        .mosi                  (voice_mosi),
        .miso                  (voice_miso),
        .rstb                  (voice_rst_n),
        .irq_n                 (model_irq_n),
        .inject_valid          (inject_valid),
        .inject_unrecog        (inject_unrecog),
        .inject_status_mismatch(inject_status_mismatch),
        .inject_mismatch_times (inject_mismatch_times),
        .inject_illegal_id     (inject_illegal_id),
        .inject_word_id        (inject_word_id),
        .inject_ba             (inject_ba),
        .inject_no_irq         (inject_no_irq),
        .inject_spi_dead       (inject_spi_dead),
        .inject_reset_stuck    (inject_reset_stuck),
        .word_count            (word_count),
        .last_word_id          (last_word_id),
        .reset_count           (reset_count),
        .trans_count           (trans_count),
        .protocol_error        (protocol_error),
        .word_overflow         (word_overflow)
    );

    assign voice_int_n = model_irq_n;

    // ---------------- 独立 SPI 时序实例（默认 1MHz）----------------
    ld3320_spi #(
        .CLK_HZ  (50_000_000),
        .SCLK_HZ (1_000_000)
    ) u_spi_t (
        .clk   (clk),
        .rst_n (rst_n),
        .start (spi_t_start),
        .rw    (spi_t_rw),
        .addr  (spi_t_addr),
        .wdata (spi_t_wdata),
        .busy  (spi_t_busy),
        .done  (spi_t_done),
        .rdata (spi_t_rdata),
        .sclk  (spi_t_sclk),
        .cs_n  (spi_t_cs_n),
        .mosi  (spi_t_mosi),
        .miso  (spi_t_miso)
    );

    // ---------------- 时钟 ----------------
    initial clk = 1'b0;
    always #10 clk = ~clk;

    // ---------------- SPI 边沿计数 ----------------
    initial spi_t_edges = 0;
    always @(posedge spi_t_sclk) begin
        if (!spi_t_cs_n) begin
            spi_t_edges = spi_t_edges + 1;
        end
    end

    // ---------------- 事件监视（负沿采样，避免竞争）----------------
    initial begin
        event_cnt       = 0;
        confirmed_cnt   = 0;
        unrecog_cnt     = 0;
        abnormal_cnt    = 0;
        last_id         = 8'd0;
        abnormal_fail_cnt = 2'd0;
        last_wr_idx     = 0;
        last_rd_idx     = 0;
    end

    always @(negedge clk) begin
        if (voice_event) begin
            event_cnt     = event_cnt + 1;
            last_id       = voice_cmd_id;
            last_wr_idx   = u_model.wr_count;
            last_rd_idx   = u_model.rd_count;
        end
        if (voice_result_confirmed) begin
            confirmed_cnt = confirmed_cnt + 1;
        end
        if (unrecog_event) begin
            unrecog_cnt   = unrecog_cnt + 1;
        end
        if (voice_abnormal) begin
            abnormal_cnt     = abnormal_cnt + 1;
            abnormal_fail_cnt = readback_fail_cnt;
        end
    end

    // ---------------- 自检任务 ----------------
    task check;
        input cond;
        input integer id;
        begin
            checks = checks + 1;
            if (!cond) begin
                fails = fails + 1;
                $display("FAIL[%0d] t=%0t", id, $time);
            end else begin
                $display("PASS[%0d] t=%0t", id, $time);
            end
        end
    endtask

    task wait_init;
        input integer id;
        integer t;
        begin
            t = 0;
            while ((init_done != 1'b1) && (t < 2500000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(init_done == 1'b1, id);
        end
    endtask

    task wait_error;
        input integer id;
        integer t;
        begin
            t = 0;
            while ((init_error != 1'b1) && (t < 2500000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(init_error == 1'b1, id);
        end
    endtask

    task wait_reinit;
        input integer id;
        integer t;
        begin
            t = 0;
            while (init_done && (t < 200)) begin
                @(negedge clk);
                t = t + 1;
            end
            t = 0;
            while ((!init_done) && (t < 2500000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(init_done == 1'b1, id);
        end
    endtask

    task wait_event;
        input integer id;
        integer t;
        begin
            t = 0;
            while ((event_cnt == prev) && (t < 1000000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(event_cnt != prev, id);
        end
    endtask

    task wait_unrecog;
        input integer id;
        integer t;
        begin
            t = 0;
            while ((unrecog_cnt == prev) && (t < 1000000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(unrecog_cnt != prev, id);
        end
    endtask

    task wait_abnormal;
        input integer id;
        integer t;
        begin
            t = 0;
            while ((abnormal_cnt == prev) && (t < 1000000)) begin
                @(negedge clk);
                t = t + 1;
            end
            check(abnormal_cnt != prev, id);
        end
    endtask

    // ---------------- 期望拼音字符 ----------------
    function [7:0] exp_char;
        input [4:0] w;
        input [5:0] c;
        reg [159:0] s;
        begin
            case (w)
                5'd0:  s = {"da kai deng", 72'd0};
                5'd1:  s = {"guan bi deng", 64'd0};
                5'd2:  s = {"deng liang yi dian", 16'd0};
                5'd3:  s = {"deng an yi dian", 40'd0};
                5'd4:  s = {"da kai feng shan", 32'd0};
                5'd5:  s = {"guan bi feng shan", 24'd0};
                5'd6:  s = {"feng shan jia su", 32'd0};
                5'd7:  s = {"feng shan jian su", 24'd0};
                5'd8:  s = {"lian tong cha zuo", 24'd0};
                5'd9:  s = {"duan kai cha zuo", 32'd0};
                5'd10: s = {"pu tong mo shi", 48'd0};
                5'd11: s = {"shui mian mo shi", 32'd0};
                5'd12: s = "jin ru li jia mo shi";
                5'd13: s = {"bao chi jing yin", 32'd0};
                5'd14: s = {"hui fu xiang ling", 24'd0};
                5'd15: s = {"guan bi", 104'd0};
                5'd16: s = {"qi dong", 104'd0};
                5'd17: s = {"que ren", 104'd0};
                5'd18: s = {"qu xiao", 104'd0};
                5'd19: s = {"xiao ge zai ma", 48'd0};
                default: s = 160'd0;
            endcase
            exp_char = s[159 - (c * 8) -: 8];
        end
    endfunction

    // ---------------- 主激励 ----------------
    integer i;
    integer w;
    integer c;
    integer r;
    integer idx;
    integer base;
    integer t1;
    integer t2;

    initial begin
        checks = 0;
        fails  = 0;

        rst_n          = 1'b0;
        init_req       = 1'b0;
        chip_reset_req = 1'b0;

        inject_valid           = 1'b1;
        inject_unrecog         = 1'b0;
        inject_status_mismatch = 1'b0;
        inject_mismatch_times  = 4'd0;
        inject_illegal_id      = 1'b0;
        inject_word_id         = 8'd5;
        inject_ba              = 8'd1;
        inject_no_irq          = 1'b0;
        inject_spi_dead        = 1'b0;
        inject_reset_stuck     = 1'b0;

        spi_t_start = 1'b0;
        spi_t_rw    = 1'b0;
        spi_t_addr  = 8'h17;
        spi_t_wdata = 8'h35;
        spi_t_miso  = 1'b0;

        // 期望初始化写序列（24 写；0x06 为读，不在写日志中）
        exp_wr_addr[0]=8'h17; exp_wr_data[0]=8'h35;
        exp_wr_addr[1]=8'h89; exp_wr_data[1]=8'h03;
        exp_wr_addr[2]=8'hCF; exp_wr_data[2]=8'h43;
        exp_wr_addr[3]=8'hCB; exp_wr_data[3]=8'h02;
        exp_wr_addr[4]=8'h11; exp_wr_data[4]=8'h0B;
        exp_wr_addr[5]=8'h1E; exp_wr_data[5]=8'h00;
        exp_wr_addr[6]=8'h19; exp_wr_data[6]=8'h3F;
        exp_wr_addr[7]=8'h1B; exp_wr_data[7]=8'h48;
        exp_wr_addr[8]=8'h1D; exp_wr_data[8]=8'h1F;
        exp_wr_addr[9]=8'hCD; exp_wr_data[9]=8'h04;
        exp_wr_addr[10]=8'h17; exp_wr_data[10]=8'h4C;
        exp_wr_addr[11]=8'hB9; exp_wr_data[11]=8'h00;
        exp_wr_addr[12]=8'hCF; exp_wr_data[12]=8'h4F;
        exp_wr_addr[13]=8'h6F; exp_wr_data[13]=8'hFF;
        exp_wr_addr[14]=8'hBD; exp_wr_data[14]=8'h00;
        exp_wr_addr[15]=8'h17; exp_wr_data[15]=8'h48;
        exp_wr_addr[16]=8'h3C; exp_wr_data[16]=8'h80;
        exp_wr_addr[17]=8'h3E; exp_wr_data[17]=8'h07;
        exp_wr_addr[18]=8'h38; exp_wr_data[18]=8'hFF;
        exp_wr_addr[19]=8'h3A; exp_wr_data[19]=8'h07;
        exp_wr_addr[20]=8'h40; exp_wr_data[20]=8'h00;
        exp_wr_addr[21]=8'h42; exp_wr_data[21]=8'h08;
        exp_wr_addr[22]=8'h44; exp_wr_data[22]=8'h00;
        exp_wr_addr[23]=8'h46; exp_wr_data[23]=8'h08;

        exp_len[0]=11;  exp_len[1]=12;  exp_len[2]=18;  exp_len[3]=15;
        exp_len[4]=16;  exp_len[5]=17;  exp_len[6]=16;  exp_len[7]=17;
        exp_len[8]=17;  exp_len[9]=16;  exp_len[10]=14; exp_len[11]=16;
        exp_len[12]=20; exp_len[13]=16; exp_len[14]=17; exp_len[15]=7;
        exp_len[16]=7;  exp_len[17]=7;  exp_len[18]=7;  exp_len[19]=14;

        #200 rst_n = 1'b1;

        // ---------------- T1/T2/T3：初始化与词条 ----------------
        wait_init(1);
        check(init_done == 1'b1, 2);
        check(init_error == 1'b0, 3);
        check(reset_count >= 8'd1, 4);
        check(word_count == 8'd20, 5);
        check(protocol_error == 1'b0, 6);
        check(word_overflow == 1'b0, 7);
        check(u_model.rd_count == 16'd22, 9);

        // 写事务总数按词条长度自动核算：24(初始化写) + Σ(4+len+3) + 13(ASR 启动)
        begin : wr_exp
            integer ew;
            ew = 24;
            for (w = 0; w < 20; w = w + 1) ew = ew + 4 + exp_len[w] + 3;
            ew = ew + 13;
            check(u_model.wr_count == ew, 8);
        end

        for (i = 0; i < 24; i = i + 1) begin
            check(u_model.wr_addr_log[i] == exp_wr_addr[i], 100 + i);
            check(u_model.wr_data_log[i] == exp_wr_data[i], 200 + i);
        end
        check(u_model.rd_addr_log[0] == 8'h06, 300);

        idx = 24;
        for (w = 0; w < 20; w = w + 1) begin
            check(u_model.wr_addr_log[idx] == 8'hC1, 1000 + w*100 + 0);
            check(u_model.wr_data_log[idx] == (w + 1),  1000 + w*100 + 1);
            idx = idx + 1;
            check(u_model.wr_addr_log[idx] == 8'hC3, 1000 + w*100 + 2);
            check(u_model.wr_data_log[idx] == 8'h00, 1000 + w*100 + 3);
            idx = idx + 1;
            check(u_model.wr_addr_log[idx] == 8'h08, 1000 + w*100 + 4);
            check(u_model.wr_data_log[idx] == 8'h04, 1000 + w*100 + 5);
            idx = idx + 1;
            check(u_model.wr_addr_log[idx] == 8'h08, 1000 + w*100 + 6);
            check(u_model.wr_data_log[idx] == 8'h00, 1000 + w*100 + 7);
            idx = idx + 1;
            for (c = 0; c < exp_len[w]; c = c + 1) begin
                check(u_model.wr_addr_log[idx] == 8'h05, 1000 + w*100 + 20 + c);
                check(u_model.wr_data_log[idx] == exp_char(w[4:0], c[5:0]), 1000 + w*100 + 40 + c);
                idx = idx + 1;
            end
            check(u_model.wr_addr_log[idx] == 8'hB9, 1000 + w*100 + 8);
            check(u_model.wr_data_log[idx] == exp_len[w], 1000 + w*100 + 9);
            idx = idx + 1;
            check(u_model.wr_addr_log[idx] == 8'hB2, 1000 + w*100 + 10);
            check(u_model.wr_data_log[idx] == 8'hFF, 1000 + w*100 + 11);
            idx = idx + 1;
            check(u_model.wr_addr_log[idx] == 8'h37, 1000 + w*100 + 12);
            check(u_model.wr_data_log[idx] == 8'h04, 1000 + w*100 + 13);
            idx = idx + 1;
        end

        // 启动 ASR 序列（11 写）
        check(u_model.wr_addr_log[idx] == 8'h35, 2000);
        check(u_model.wr_data_log[idx] == 8'h38, 2001); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'h1C, 2002);
        check(u_model.wr_data_log[idx] == 8'h09, 2003); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'hBD, 2004);
        check(u_model.wr_data_log[idx] == 8'h20, 2005); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'h08, 2006);
        check(u_model.wr_data_log[idx] == 8'h01, 2007); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'h08, 2008);
        check(u_model.wr_data_log[idx] == 8'h00, 2009); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'hB2, 2010);
        check(u_model.wr_data_log[idx] == 8'hFF, 2011); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'hB3, 2020);
        check(u_model.wr_data_log[idx] == 8'h38, 2021); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'hB4, 2022);
        check(u_model.wr_data_log[idx] == 8'h28, 2023); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'hB7, 2024);
        check(u_model.wr_data_log[idx] == 8'h05, 2025); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'h37, 2012);
        check(u_model.wr_data_log[idx] == 8'h06, 2013); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'h1C, 2014);
        check(u_model.wr_data_log[idx] == 8'h0B, 2015); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'h29, 2016);
        check(u_model.wr_data_log[idx] == 8'h10, 2017); idx = idx + 1;
        check(u_model.wr_addr_log[idx] == 8'hBD, 2018);
        check(u_model.wr_data_log[idx] == 8'h00, 2019); idx = idx + 1;

        // ---------------- T5：有效结果 ID=5 ----------------
        inject_word_id = 8'd5;
        inject_ba      = 8'd1;
        inject_unrecog = 1'b0;
        inject_status_mismatch = 1'b0;
        inject_illegal_id = 1'b0;

        prev = event_cnt;
        wait_event(3000);
        check(event_cnt == (prev + 1), 3001);
        check(last_id == 8'd5, 3002);
        check(confirmed_cnt == event_cnt, 3003);
        check(readback_fail_cnt == 2'd0, 3004);
        check(abnormal_cnt == 0, 3005);

        base = last_rd_idx - 9;
        check(u_model.rd_addr_log[base + 0] == 8'h2B, 3010);
        check(u_model.rd_addr_log[base + 1] == 8'h29, 3011);
        check(u_model.rd_addr_log[base + 2] == 8'h02, 3012);
        check(u_model.rd_addr_log[base + 3] == 8'hBF, 3013);
        check(u_model.rd_addr_log[base + 4] == 8'hB2, 3014);
        check(u_model.rd_addr_log[base + 5] == 8'hBA, 3015);
        check(u_model.rd_addr_log[base + 6] == 8'hC5, 3016);
        check(u_model.rd_addr_log[base + 7] == 8'hBF, 3017);
        check(u_model.rd_addr_log[base + 8] == 8'hBA, 3018);

        #100000; // 等待 2B/1C 清中断写完成
        check(u_model.wr_addr_log[last_wr_idx] == 8'h2B, 3020);
        check(u_model.wr_data_log[last_wr_idx] == 8'h00, 3021);
        check(u_model.wr_addr_log[last_wr_idx + 1] == 8'h1C, 3022);
        check(u_model.wr_data_log[last_wr_idx + 1] == 8'h00, 3023);

        // ---------------- T6：回读失败 1 次后成功 ----------------
        inject_status_mismatch = 1'b1;
        inject_mismatch_times  = 4'd1;
        inject_word_id         = 8'd6;
        prev = event_cnt;
        wait_event(4000);
        check(event_cnt == (prev + 1), 4001);
        check(last_id == 8'd6, 4002);
        check(abnormal_cnt == 0, 4003);
        check(readback_fail_cnt == 2'd0, 4004);

        // ---------------- T7：回读失败 2 次后成功 ----------------
        inject_mismatch_times = 4'd2;
        inject_word_id        = 8'd7;
        prev = event_cnt;
        wait_event(5000);
        check(event_cnt == (prev + 1), 5001);
        check(last_id == 8'd7, 5002);
        check(abnormal_cnt == 0, 5003);
        check(readback_fail_cnt == 2'd0, 5004);

        // ---------------- T8：回读失败 3 次 -> 异常 + 复位 ----------------
        inject_mismatch_times = 4'd3;
        inject_word_id        = 8'd8;
        prev = abnormal_cnt;
        wait_abnormal(6000);
        check(abnormal_cnt == (prev + 1), 6001);
        check(abnormal_fail_cnt == 2'd3, 6002);
        wait_reinit(6003);
        check(readback_fail_cnt == 2'd0, 6004);
        check(word_count == 8'd20, 6005);
        check(init_error == 1'b0, 6006);
        inject_status_mismatch = 1'b0;
        inject_mismatch_times  = 4'd0;

        // ---------------- T9：复位后恢复识别 ----------------
        inject_word_id = 8'd9;
        prev = event_cnt;
        wait_event(7000);
        check(last_id == 8'd9, 7001);
        check(readback_fail_cnt == 2'd0, 7002);

        // ---------------- T10：无法识别 ----------------
        inject_unrecog = 1'b1;
        prev = unrecog_cnt;
        prev_reset = event_cnt;
        wait_unrecog(8000);
        check(unrecog_cnt == 1, 8001);
        check(event_cnt == prev_reset, 8002);
        inject_unrecog = 1'b0;

        // ---------------- T11：非法 ID -> 3 次失败复位 ----------------
        inject_illegal_id = 1'b1;
        inject_word_id    = 8'd5;
        prev = abnormal_cnt;
        wait_abnormal(9000);
        check(abnormal_cnt == (prev + 1), 9001);
        wait_reinit(9002);
        check(readback_fail_cnt == 2'd0, 9003);
        inject_illegal_id = 1'b0;

        // ---------------- T12：初始化失败 -> init_error ----------------
        inject_spi_dead = 1'b1;
        chip_reset_req = 1'b1;
        @(negedge clk);
        chip_reset_req = 1'b0;
        wait_error(10000);
        check(init_error == 1'b1, 10001);
        check(busy == 1'b0, 10002);
        check(init_done == 1'b0, 10003);

        inject_spi_dead = 1'b0;
        init_req = 1'b1;
        @(negedge clk);
        init_req = 1'b0;
        wait_init(10004);
        check(init_done == 1'b1, 10005);
        check(init_error == 1'b0, 10006);

        // ---------------- T13：等待中复位请求 ----------------
        prev_reset = reset_count;
        chip_reset_req = 1'b1;
        @(negedge clk);
        chip_reset_req = 1'b0;
        wait_reinit(11000);
        check(reset_count == (prev_reset + 1), 11001);
        check(init_done == 1'b1, 11002);
        check(init_error == 1'b0, 11003);

        // ---------------- T14：复位后再次识别 ----------------
        inject_word_id = 8'd10;
        prev = event_cnt;
        wait_event(12000);
        check(last_id == 8'd10, 12001);
        check(readback_fail_cnt == 2'd0, 12002);

        // ---------------- T15：独立 SPI 默认 1MHz 时序 ----------------
        spi_t_edges = 0;
        spi_t_rw    = 1'b0;
        spi_t_addr  = 8'h17;
        spi_t_wdata = 8'h35;
        spi_t_start = 1'b1;
        @(negedge clk);
        spi_t_start = 1'b0;

        @(posedge spi_t_sclk);
        t1 = $time;
        @(posedge spi_t_sclk);
        t2 = $time;
        check(((t2 - t1) >= 950) && ((t2 - t1) <= 1050), 13001);
        while (!spi_t_done) begin
            @(negedge clk);
        end
        check(spi_t_edges == 24, 13002);
        check(spi_t_cs_n == 1'b1, 13003);
        check(spi_t_sclk == 1'b0, 13004);

        // ---------------- T16：协议与最终状态 ----------------
        check(protocol_error == 1'b0, 14001);
        check(trans_count > 16'd0, 14002);
        check(word_count == 8'd20, 14003);
        check(last_word_id == 8'd20, 14004);
        check(confirmed_cnt == event_cnt, 14005);

        if (fails == 0) begin
            $display("SELFCHECK: PASS, checks=%0d, fails=0", checks);
        end else begin
            $display("SELFCHECK: FAIL, checks=%0d, fails=%0d", checks, fails);
        end
        $finish;
    end

    // ---------------- 全局超时 ----------------
    initial begin
        #200000000;
        $display("SELFCHECK: FAIL, checks=%0d, fails=%0d, GLOBAL_TIMEOUT", checks, fails);
        $finish;
    end

endmodule
