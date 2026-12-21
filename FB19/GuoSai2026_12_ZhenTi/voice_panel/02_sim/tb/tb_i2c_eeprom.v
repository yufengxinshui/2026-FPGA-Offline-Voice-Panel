`timescale 1ns / 1ps
// EEPROM 存储自检：
//   1. 空白 EEPROM：默认参数 + 生成首份有效记录
//   2. 保存后断电重启：恢复保存的当前场景与三套场景参数
//   3. A/B 双副本交替写、单副本损坏回退
//   4. 双副本 CRC 损坏：回默认参数并重建
//   5. 写中断/回读失败/地址 NACK：save_error，旧副本仍可恢复
// 说明：模型无复位，rst_n 只复位 FPGA 侧（store + master），模拟掉电重启
module tb_i2c_eeprom;

    reg clk;
    reg rst_n;

    // 存储参数输出
    wire        load_done;
    wire        load_error;
    wire [1:0]  current_scene;
    wire        mute_out;
    wire        wake_out;
    wire        voice_mode_out;
    wire        rtc_enable_out;
    wire [7:0]  rtc_hour_out, rtc_min_out, rtc_sec_out;
    wire [1:0]  rtc_scene_out;
    wire [1:0]  scene0_light, scene0_fan;
    wire [1:0]  scene1_light, scene1_fan;
    wire [1:0]  scene2_light, scene2_fan;
    wire        save_busy, save_done, save_error;

    // 保存输入
    reg         save_req;
    reg  [1:0]  save_scene;
    reg         save_mute;
    reg         save_wake;
    reg         save_voice_mode;
    reg         save_rtc_valid;
    reg         save_rtc_enable;
    reg  [7:0]  save_rtc_hour, save_rtc_min, save_rtc_sec;
    reg  [1:0]  save_rtc_scene;
    reg  [1:0]  save_s0_light, save_s0_fan;
    reg  [1:0]  save_s1_light, save_s1_fan;
    reg  [1:0]  save_s2_light, save_s2_fan;

    // I2C
    wire        i2c_req;
    wire [6:0]  i2c_dev;
    wire        i2c_rd;
    wire [15:0] i2c_addr;
    wire [1:0]  i2c_addr_bytes;
    wire [5:0]  i2c_len;
    wire        i2c_wr_en;
    wire [4:0]  i2c_wr_addr;
    wire [7:0]  i2c_wr_data;
    wire [4:0]  i2c_rd_addr;
    wire [7:0]  i2c_rd_data;
    wire        i2c_done;
    wire        i2c_ack_error;
    wire        i2c_busy;

    wire        scl;
    wire        sda;

    reg         inject_nack;
    reg         inject_abort;
    reg         inject_read_fail;

    integer errors;
    integer checks;
    integer t;
    integer i;
    integer n;

    always #10 clk = ~clk;   // 50MHz

    pullup (scl);
    pullup (sda);

    eeprom_store #(
        .DEV_ADDR (7'h50),
        .ADDR_A   (16'h0000),
        .ADDR_B   (16'h0020)
    ) u_store (
        .clk           (clk),
        .rst_n         (rst_n),
        .load_done     (load_done),
        .load_error    (load_error),
        .current_scene (current_scene),
        .mute_out      (mute_out),
        .wake_out      (wake_out),
        .voice_mode_out(voice_mode_out),
        .rtc_enable_out(rtc_enable_out),
        .rtc_hour_out  (rtc_hour_out),
        .rtc_min_out   (rtc_min_out),
        .rtc_sec_out   (rtc_sec_out),
        .rtc_scene_out (rtc_scene_out),
        .scene0_light  (scene0_light),
        .scene0_fan    (scene0_fan),
        .scene1_light  (scene1_light),
        .scene1_fan    (scene1_fan),
        .scene2_light  (scene2_light),
        .scene2_fan    (scene2_fan),
        .save_req      (save_req),
        .save_scene    (save_scene),
        .save_mute     (save_mute),
        .save_wake     (save_wake),
        .save_voice_mode(save_voice_mode),
        .save_rtc_valid(save_rtc_valid),
        .save_rtc_enable(save_rtc_enable),
        .save_rtc_hour (save_rtc_hour),
        .save_rtc_min  (save_rtc_min),
        .save_rtc_sec  (save_rtc_sec),
        .save_rtc_scene(save_rtc_scene),
        .save_s0_light (save_s0_light),
        .save_s0_fan   (save_s0_fan),
        .save_s1_light (save_s1_light),
        .save_s1_fan   (save_s1_fan),
        .save_s2_light (save_s2_light),
        .save_s2_fan   (save_s2_fan),
        .save_busy     (save_busy),
        .save_done     (save_done),
        .save_error    (save_error),
        .i2c_req       (i2c_req),
        .i2c_dev       (i2c_dev),
        .i2c_rd        (i2c_rd),
        .i2c_addr      (i2c_addr),
        .i2c_addr_bytes(i2c_addr_bytes),
        .i2c_len       (i2c_len),
        .i2c_wr_en     (i2c_wr_en),
        .i2c_wr_addr   (i2c_wr_addr),
        .i2c_wr_data   (i2c_wr_data),
        .i2c_rd_addr   (i2c_rd_addr),
        .i2c_rd_data   (i2c_rd_data),
        .i2c_done      (i2c_done),
        .i2c_ack_error (i2c_ack_error)
    );

    i2c_master #(
        .CLK_HZ (50_000_000),
        .SCL_HZ (100_000)
    ) u_i2c (
        .clk           (clk),
        .rst_n         (rst_n),
        .req           (i2c_req),
        .dev_addr      (i2c_dev),
        .rd            (i2c_rd),
        .word_addr     (i2c_addr),
        .addr_bytes    (i2c_addr_bytes),
        .len           (i2c_len),
        .wr_en         (i2c_wr_en),
        .wr_addr       (i2c_wr_addr),
        .wr_data       (i2c_wr_data),
        .rd_addr       (i2c_rd_addr),
        .rd_data       (i2c_rd_data),
        .busy          (i2c_busy),
        .done          (i2c_done),
        .ack_error     (i2c_ack_error),
        .scl           (scl),
        .sda           (sda)
    );

    model_i2c_dev #(
        .DEV_ADDR  (7'h50),
        .IS_EEPROM (1),
        .MEM_BYTES (8192)
    ) u_model (
        .clk                (clk),
        .scl                (scl),
        .sda                (sda),
        .inject_nack        (inject_nack),
        .inject_abort_write (inject_abort),
        .inject_read_fail   (inject_read_fail)
    );

    function [15:0] crc16_byte;
        input [15:0] c;
        input [7:0]  d;
        integer b;
        reg [15:0] x;
        begin
            x = c ^ {d, 8'h00};
            for (b = 0; b < 8; b = b + 1) begin
                if (x[15]) x = (x << 1) ^ 16'h1021;
                else       x = x << 1;
            end
            crc16_byte = x;
        end
    endfunction

    task expect_rtc_cfg;
        input       en;
        input [7:0] hr;
        input [7:0] mi;
        input [1:0] sc;
        begin
            checks = checks + 1;
            if ((rtc_enable_out !== en) || (rtc_hour_out !== hr) ||
                (rtc_min_out !== mi) || (rtc_scene_out !== sc)) begin
                errors = errors + 1;
                $display("ERROR rtc cfg en=%b %0d:%0d sc=%0d exp %b %0d:%0d sc=%0d",
                         rtc_enable_out, rtc_hour_out, rtc_min_out, rtc_scene_out,
                         en, hr, mi, sc);
            end
        end
    endtask

    task expect_rtc_sec;
        input [7:0] se;
        begin
            checks = checks + 1;
            if (rtc_sec_out !== se) begin
                errors = errors + 1;
                $display("ERROR rtc sec=%0d exp %0d", rtc_sec_out, se);
            end
        end
    endtask

    // 手工构造 A/B 记录，用于 v1 兼容与 v2 非法字段注入
    task build_record;
        input integer base;
        input [7:0] ver;
        input [7:0] seq;
        input [7:0] scene;
        input [7:0] mute;
        input [7:0] wake;
        input [7:0] vmode;
        input [7:0] s0l, s0f, s1l, s1f, s2l, s2f;
        input [7:0] rtc_en, rtc_hr, rtc_mi, rtc_sc;
        integer j;
        reg [15:0] c;
        begin
            for (j = 0; j < 32; j = j + 1)
                u_model.mem[base + j] = 8'h00;
            u_model.mem[base + 0]  = 8'h56;
            u_model.mem[base + 1]  = 8'h50;
            u_model.mem[base + 2]  = ver;
            u_model.mem[base + 3]  = seq;
            u_model.mem[base + 4]  = scene;
            u_model.mem[base + 5]  = mute;
            u_model.mem[base + 6]  = wake;
            u_model.mem[base + 7]  = vmode;
            u_model.mem[base + 8]  = s0l;
            u_model.mem[base + 9]  = s0f;
            u_model.mem[base + 12] = s1l;
            u_model.mem[base + 13] = s1f;
            u_model.mem[base + 16] = s2l;
            u_model.mem[base + 17] = s2f;
            u_model.mem[base + 22] = rtc_en;
            u_model.mem[base + 23] = rtc_hr;
            u_model.mem[base + 24] = rtc_mi;
            u_model.mem[base + 25] = rtc_sc;
            c = 16'hFFFF;
            for (j = 0; j < 20; j = j + 1)
                c = crc16_byte(c, u_model.mem[base + j]);
            if (ver == 8'h02) begin
                for (j = 22; j < 26; j = j + 1)
                    c = crc16_byte(c, u_model.mem[base + j]);
            end
            u_model.mem[base + 20] = c[15:8];
            u_model.mem[base + 21] = c[7:0];
        end
    endtask

    task wait_load;
        begin
            t = 0;
            while (!load_done && t < 3_000_000) begin
                @(negedge clk);
                t = t + 1;
            end
            checks = checks + 1;
            if (!load_done) begin
                errors = errors + 1;
                $display("ERROR timeout waiting load_done");
            end
            repeat (10) @(negedge clk);
        end
    endtask

    task do_save;
        begin
            save_req <= 1'b1;
            @(negedge clk);
            save_req <= 1'b0;
            t = 0;
            while (!save_done && !save_error && t < 2_000_000) begin
                @(negedge clk);
                t = t + 1;
            end
            checks = checks + 1;
            if (!save_done && !save_error) begin
                errors = errors + 1;
                $display("ERROR timeout waiting save_done/save_error");
            end
            repeat (10) @(negedge clk);
        end
    endtask

    task power_cycle;
        begin
            rst_n = 1'b0;
            repeat (20) @(negedge clk);
            rst_n = 1'b1;
            repeat (10) @(negedge clk);
            wait_load();
        end
    endtask

    task expect_params;
        input [1:0] sc;
        input       mu;
        input [1:0] s0l, s0f, s1l, s1f, s2l, s2f;
        begin
            checks = checks + 1;
            if ((current_scene !== sc) || (mute_out !== mu) ||
                (scene0_light !== s0l) || (scene0_fan !== s0f) ||
                (scene1_light !== s1l) || (scene1_fan !== s1f) ||
                (scene2_light !== s2l) || (scene2_fan !== s2f)) begin
                errors = errors + 1;
                $display("ERROR params scene=%0d mute=%b L=%0d/%0d/%0d F=%0d/%0d/%0d",
                         current_scene, mute_out, scene0_light, scene1_light, scene2_light,
                         scene0_fan, scene1_fan, scene2_fan);
            end
        end
    endtask

    initial begin
        clk             = 1'b0;
        rst_n           = 1'b0;
        save_req        = 1'b0;
        save_scene      = 2'd0;
        save_mute       = 1'b0;
        save_wake       = 1'b0;
        save_voice_mode = 1'b1;
        save_rtc_valid  = 1'b1;
        save_rtc_enable = 1'b1;
        save_rtc_hour   = 8'd22;
        save_rtc_min    = 8'd0;
        save_rtc_sec    = 8'd0;
        save_rtc_scene  = 2'd1;
        save_s0_light   = 2'd1;
        save_s0_fan     = 2'd1;
        save_s1_light   = 2'd0;
        save_s1_fan     = 2'd1;
        save_s2_light   = 2'd0;
        save_s2_fan     = 2'd0;
        inject_nack     = 1'b0;
        inject_abort    = 1'b0;
        inject_read_fail= 1'b0;
        errors          = 0;
        checks          = 0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;

        // 1) 空白 EEPROM
        wait_load();
        expect_params(2'd0, 1'b0, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);
        checks = checks + 1;
        if (load_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR blank load_error=%b exp 1", load_error);
        end
        checks = checks + 1;
        if (voice_mode_out !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR blank voice_mode=%b exp 1(denoise)", voice_mode_out);
        end
        checks = checks + 1;
        if ((u_model.mem[0] !== 8'h56) || (u_model.mem[1] !== 8'h50) ||
            (u_model.mem[2] !== 8'h03)) begin
            errors = errors + 1;
            $display("ERROR blank record not written: %02X %02X %02X",
                     u_model.mem[0], u_model.mem[1], u_model.mem[2]);
        end
        expect_rtc_cfg(1'b1, 8'd22, 8'd0, 2'd1);
        expect_rtc_sec(8'd0);
        checks = checks + 1;
        if ((u_model.mem[22] !== 8'd1) || (u_model.mem[23] !== 8'd22) ||
            (u_model.mem[24] !== 8'd0) || (u_model.mem[25] !== 8'd1) ||
            (u_model.mem[26] !== 8'd0)) begin
            errors = errors + 1;
            $display("ERROR blank rtc bytes %0d %0d %0d %0d %0d",
                     u_model.mem[22], u_model.mem[23], u_model.mem[24],
                     u_model.mem[25], u_model.mem[26]);
        end

        // 2) 保存 -> 断电重启 -> 恢复
        save_scene      = 2'd2;
        save_mute       = 1'b1;
        save_wake       = 1'b1;
        save_rtc_enable = 1'b0;
        save_rtc_hour   = 8'd6;
        save_rtc_min    = 8'd30;
        save_rtc_sec    = 8'd5;
        save_rtc_scene  = 2'd2;
        save_s0_light = 2'd2;
        save_s0_fan   = 2'd2;
        save_s1_light = 2'd1;
        save_s1_fan   = 2'd0;
        save_s2_light = 2'd0;
        save_s2_fan   = 2'd1;
        do_save();
        checks = checks + 1;
        if (save_error !== 1'b0 || save_done !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR save1 done=%b error=%b", save_done, save_error);
        end
        power_cycle();
        expect_params(2'd2, 1'b1, 2'd2, 2'd2, 2'd1, 2'd0, 2'd0, 2'd1);
        expect_rtc_cfg(1'b0, 8'd6, 8'd30, 2'd2);
        expect_rtc_sec(8'd5);
        checks = checks + 1;
        if (u_model.mem[32 + 2] !== 8'h03) begin
            errors = errors + 1;
            $display("ERROR v3 save version B=%02X exp 03", u_model.mem[32 + 2]);
        end
        checks = checks + 1;
        if (wake_out !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR wake restore=%b exp 1", wake_out);
        end
        checks = checks + 1;
        if (voice_mode_out !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR voice_mode restore=%b exp 1(denoise)", voice_mode_out);
        end

        // 3) 再保存一次，A/B 交替
        save_scene      = 2'd1;
        save_mute       = 1'b0;
        save_wake       = 1'b0;
        save_voice_mode = 1'b0;
        save_rtc_enable = 1'b1;
        save_rtc_hour   = 8'd23;
        save_rtc_min    = 8'd59;
        save_rtc_sec    = 8'd7;
        save_rtc_scene  = 2'd0;
        save_s0_light = 2'd0;
        save_s0_fan   = 2'd2;
        save_s1_light = 2'd2;
        save_s1_fan   = 2'd1;
        save_s2_light = 2'd1;
        save_s2_fan   = 2'd0;
        do_save();
        power_cycle();
        expect_params(2'd1, 1'b0, 2'd0, 2'd2, 2'd2, 2'd1, 2'd1, 2'd0);
        expect_rtc_cfg(1'b1, 8'd23, 8'd59, 2'd0);
        expect_rtc_sec(8'd7);
        checks = checks + 1;
        if (wake_out !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR wake clear=%b exp 0", wake_out);
        end
        checks = checks + 1;
        if (voice_mode_out !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR voice_mode clear=%b exp 0(sensitive)", voice_mode_out);
        end

        // 4) 破坏 B 区（较旧副本），应回退到 A 区（当前参数）
        u_model.mem[16'h0020] = 8'h00;
        power_cycle();
        expect_params(2'd1, 1'b0, 2'd0, 2'd2, 2'd2, 2'd1, 2'd1, 2'd0);
        expect_rtc_cfg(1'b1, 8'd23, 8'd59, 2'd0);
        expect_rtc_sec(8'd7);

        // 5) 破坏两份副本，应回默认参数
        for (i = 0; i < 32; i = i + 1) begin
            u_model.mem[i]      = 8'h00;
            u_model.mem[32 + i] = 8'h00;
        end
        power_cycle();
        expect_params(2'd0, 1'b0, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);
        expect_rtc_cfg(1'b1, 8'd22, 8'd0, 2'd1);
        checks = checks + 1;
        if (load_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR double-corrupt load_error=%b exp 1", load_error);
        end
        checks = checks + 1;
        if (voice_mode_out !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR double-corrupt voice_mode=%b exp 1", voice_mode_out);
        end

        // 6) 保存时写中断：save_error，旧副本仍有效
        inject_abort = 1'b1;
        save_scene    = 2'd2;
        save_mute     = 1'b1;
        do_save();
        inject_abort = 1'b0;
        checks = checks + 1;
        if (save_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR abort save_error=%b exp 1", save_error);
        end
        power_cycle();
        expect_params(2'd0, 1'b0, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);

        // 7) 回读失败（同时写中断，确保数据未真正写入）：save_error，旧副本仍有效
        inject_read_fail = 1'b1;
        inject_abort     = 1'b1;
        save_scene       = 2'd0;
        save_mute        = 1'b1;
        do_save();
        inject_read_fail = 1'b0;
        inject_abort     = 1'b0;
        checks = checks + 1;
        if (save_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR readback fail save_error=%b exp 1", save_error);
        end
        power_cycle();
        expect_params(2'd0, 1'b0, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);

        // 8) 地址 NACK：save_error
        inject_nack = 1'b1;
        save_scene  = 2'd1;
        do_save();
        inject_nack = 1'b0;
        checks = checks + 1;
        if (save_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR nack save_error=%b exp 1", save_error);
        end

        // 9) v1 记录兼容：场景参数正常加载，定时配置取默认值；保存升级 v2
        build_record(0, 8'h01, 8'd5, 8'd1, 8'd1, 8'd1, 8'hA5,
                     8'd1, 8'd1, 8'd0, 8'd1, 8'd0, 8'd0,
                     8'd0, 8'd0, 8'd0, 8'd0);
        for (i = 0; i < 32; i = i + 1)
            u_model.mem[32 + i] = 8'h00;
        power_cycle();
        expect_params(2'd1, 1'b1, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);
        expect_rtc_cfg(1'b1, 8'd22, 8'd0, 2'd1);
        checks = checks + 1;
        if (u_model.mem[2] !== 8'h01) begin
            errors = errors + 1;
            $display("ERROR v1 record version=%02X exp 01", u_model.mem[2]);
        end

        save_scene      = 2'd1;
        save_mute       = 1'b1;
        save_wake       = 1'b1;
        save_voice_mode = 1'b1;
        save_rtc_enable = 1'b0;
        save_rtc_hour   = 8'd7;
        save_rtc_min    = 8'd15;
        save_rtc_sec    = 8'd9;
        save_rtc_scene  = 2'd2;
        save_s0_light   = 2'd1;
        save_s0_fan     = 2'd1;
        save_s1_light   = 2'd0;
        save_s1_fan     = 2'd1;
        save_s2_light   = 2'd0;
        save_s2_fan     = 2'd0;
        do_save();
        checks = checks + 1;
        if (u_model.mem[32 + 2] !== 8'h03) begin
            errors = errors + 1;
            $display("ERROR v1 upgrade version B=%02X exp 03", u_model.mem[32 + 2]);
        end
        power_cycle();
        expect_params(2'd1, 1'b1, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);
        expect_rtc_cfg(1'b0, 8'd7, 8'd15, 2'd2);
        expect_rtc_sec(8'd9);
        checks = checks + 1;
        if ((wake_out !== 1'b1) || (voice_mode_out !== 1'b1)) begin
            errors = errors + 1;
            $display("ERROR v1 upgrade globals wake=%b vmode=%b", wake_out, voice_mode_out);
        end

        // 10) v2 定时字段非法：A 副本 CRC 正确但 hour=24，应判无效并回退 B
        build_record(0, 8'h02, 8'd9, 8'd2, 8'd1, 8'd0, 8'hA5,
                     8'd0, 8'd0, 8'd0, 8'd0, 8'd0, 8'd0,
                     8'd1, 8'd24, 8'd0, 8'd2);
        build_record(32, 8'h02, 8'd8, 8'd1, 8'd0, 8'd1, 8'h5A,
                     8'd1, 8'd1, 8'd0, 8'd1, 8'd0, 8'd0,
                     8'd1, 8'd5, 8'd45, 8'd0);
        power_cycle();
        expect_params(2'd1, 1'b0, 2'd1, 2'd1, 2'd0, 2'd1, 2'd0, 2'd0);
        expect_rtc_cfg(1'b1, 8'd5, 8'd45, 2'd0);
        checks = checks + 1;
        if ((load_error !== 1'b0) || (wake_out !== 1'b1) || (voice_mode_out !== 1'b0)) begin
            errors = errors + 1;
            $display("ERROR invalid v2 fallback err=%b wake=%b vmode=%b",
                     load_error, wake_out, voice_mode_out);
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #1_500_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
