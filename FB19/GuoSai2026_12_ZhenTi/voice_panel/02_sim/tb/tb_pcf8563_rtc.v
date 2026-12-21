`timescale 1ns / 1ps
// PCF8563 RTC 自检：
//   1. 启动 10ms 后读取一次，BCD 解析与合法性正确
//   2. 非法 BCD（秒=6A）：valid=0、read_error=1
//   3. 地址 NACK：read_error=1
//   4. 恢复合法时间后 valid=1
module tb_pcf8563_rtc;

    reg clk;
    reg rst_n;

    wire [7:0] hour_bcd, min_bcd, sec_bcd;
    wire [7:0] day_bcd, month_bcd, year_bcd;
    wire       valid;
    wire       sample_valid;
    wire       read_error;

    reg        set_req;
    reg  [7:0] set_hour, set_min, set_sec;
    wire       set_done;
    wire       set_error;
    wire       set_busy;

    wire        i2c_req;
    wire [6:0]  i2c_dev;
    wire        i2c_rd;
    wire [15:0] i2c_addr;
    wire [1:0]  i2c_addr_bytes;
    wire [5:0]  i2c_len;
    wire [4:0]  i2c_rd_addr;
    wire [7:0]  i2c_rd_data;
    wire        i2c_done;
    wire        i2c_ack_error;
    wire        i2c_busy;
    wire        i2c_wr_en;
    wire [4:0]  i2c_wr_addr;
    wire [7:0]  i2c_wr_data;

    wire scl;
    wire sda;

    reg inject_nack;
    reg inject_abort;
    reg inject_read_fail;

    integer errors;
    integer checks;
    integer t;
    integer sv_count;
    integer sv_errors;
    reg     sample_valid_d;

    always #10 clk = ~clk;

    pullup (scl);
    pullup (sda);

    // sample_valid 监视：只能与 valid 同拍、只能单周期、每个合法样本恰好一次
    always @(posedge clk) begin
        if (sample_valid && !valid)
            sv_errors = sv_errors + 1;
        if (sample_valid && sample_valid_d)
            sv_errors = sv_errors + 1;
        if (sample_valid)
            sv_count = sv_count + 1;
        sample_valid_d <= sample_valid;
    end

    pcf8563_rtc #(
        .DEV_ADDR (7'h51)
    ) u_rtc (
        .clk            (clk),
        .rst_n          (rst_n),
        .hour_bcd       (hour_bcd),
        .min_bcd        (min_bcd),
        .sec_bcd        (sec_bcd),
        .day_bcd        (day_bcd),
        .month_bcd      (month_bcd),
        .year_bcd       (year_bcd),
        .valid          (valid),
        .sample_valid   (sample_valid),
        .read_error     (read_error),
        .set_req        (set_req),
        .set_hour       (set_hour),
        .set_min        (set_min),
        .set_sec        (set_sec),
        .set_done       (set_done),
        .set_error      (set_error),
        .set_busy       (set_busy),
        .i2c_req        (i2c_req),
        .i2c_dev        (i2c_dev),
        .i2c_rd         (i2c_rd),
        .i2c_addr       (i2c_addr),
        .i2c_addr_bytes (i2c_addr_bytes),
        .i2c_len        (i2c_len),
        .i2c_wr_en      (i2c_wr_en),
        .i2c_wr_addr    (i2c_wr_addr),
        .i2c_wr_data    (i2c_wr_data),
        .i2c_rd_addr    (i2c_rd_addr),
        .i2c_rd_data    (i2c_rd_data),
        .i2c_done       (i2c_done),
        .i2c_ack_error  (i2c_ack_error)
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
        .DEV_ADDR  (7'h51),
        .IS_EEPROM (0),
        .MEM_BYTES (16)
    ) u_model (
        .clk                (clk),
        .scl                (scl),
        .sda                (sda),
        .inject_nack        (inject_nack),
        .inject_abort_write (inject_abort),
        .inject_read_fail   (inject_read_fail)
    );

    task wait_valid;
        begin
            t = 0;
            while (!valid && !read_error && t < 3_000_000) begin
                @(negedge clk);
                t = t + 1;
            end
            checks = checks + 1;
            if (!valid && !read_error) begin
                errors = errors + 1;
                $display("ERROR timeout waiting RTC read result");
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
            wait_valid();
        end
    endtask

    task wait_ms;
        input integer n;
        integer j;
        begin
            for (j = 0; j < n * 50_000; j = j + 1) @(negedge clk);
        end
    endtask

    // 强制一拍 tick_1s，模拟 1s 轮询（避免等待整秒）
    task poll_now;
        begin
            @(negedge clk);
            force u_rtc.u_tick.tick_1s = 1'b1;
            @(negedge clk);
            release u_rtc.u_tick.tick_1s;
            wait_ms(3);   // 7B @100kHz 约 0.8ms
        end
    endtask

    task set_time;
        input [7:0] s, mi, h, d, mo, y;
        begin
            u_model.mem[2] = s;
            u_model.mem[3] = mi;
            u_model.mem[4] = h;
            u_model.mem[5] = d;
            u_model.mem[6] = 8'h01;
            u_model.mem[7] = mo;
            u_model.mem[8] = y;
        end
    endtask

    initial begin
        clk             = 1'b0;
        rst_n           = 1'b0;
        inject_nack     = 1'b0;
        inject_abort    = 1'b0;
        inject_read_fail= 1'b0;
        errors          = 0;
        checks          = 0;
        sv_count        = 0;
        sv_errors       = 0;
        sample_valid_d  = 1'b0;
        set_req         = 1'b0;
        set_hour        = 8'd0;
        set_min         = 8'd0;
        set_sec         = 8'd0;

        // 预置 23:59:58，2025-12-31
        set_time(8'h58, 8'h59, 8'h23, 8'h31, 8'h12, 8'h25);

        repeat (20) @(negedge clk);
        rst_n = 1'b1;

        // 1) 合法时间
        wait_valid();
        checks = checks + 1;
        if (valid !== 1'b1 || read_error !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR valid=%b read_error=%b exp 1/0", valid, read_error);
        end
        checks = checks + 1;
        if ((hour_bcd !== 8'h23) || (min_bcd !== 8'h59) || (sec_bcd !== 8'h58) ||
            (day_bcd !== 8'h31) || (month_bcd !== 8'h12) || (year_bcd !== 8'h25)) begin
            errors = errors + 1;
            $display("ERROR time %02X:%02X:%02X %02X-%02X-%02X",
                     hour_bcd, min_bcd, sec_bcd, year_bcd, month_bcd, day_bcd);
        end

        // 2) 非法 BCD：秒=6A
        set_time(8'h6A, 8'h59, 8'h23, 8'h31, 8'h12, 8'h25);
        power_cycle();
        checks = checks + 1;
        if (valid !== 1'b0 || read_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR invalid BCD valid=%b read_error=%b exp 0/1", valid, read_error);
        end

        // 3) 地址 NACK
        set_time(8'h58, 8'h59, 8'h23, 8'h31, 8'h12, 8'h25);
        inject_nack = 1'b1;
        power_cycle();
        inject_nack = 1'b0;
        checks = checks + 1;
        if (read_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR NACK read_error=%b exp 1", read_error);
        end

        // 4) 恢复合法时间
        power_cycle();
        checks = checks + 1;
        if (valid !== 1'b1 || sec_bcd !== 8'h58) begin
            errors = errors + 1;
            $display("ERROR recover valid=%b sec=%02X", valid, sec_bcd);
        end

        // 5) 1s 轮询刷新：芯片走到 23:59:59，强制轮询后应读到新值
        set_time(8'h59, 8'h59, 8'h23, 8'h31, 8'h12, 8'h25);
        poll_now();
        checks = checks + 1;
        if (valid !== 1'b1 || read_error !== 1'b0 ||
            hour_bcd !== 8'h23 || min_bcd !== 8'h59 || sec_bcd !== 8'h59) begin
            errors = errors + 1;
            $display("ERROR poll refresh %02X:%02X:%02X valid=%b err=%b",
                     hour_bcd, min_bcd, sec_bcd, valid, read_error);
        end

        // 6) 掉电保持：FPGA 复位期间芯片继续走时（电池供电），重启应读到 00:00:05
        set_time(8'h05, 8'h00, 8'h00, 8'h01, 8'h01, 8'h26);
        power_cycle();
        checks = checks + 1;
        if (valid !== 1'b1 || read_error !== 1'b0 ||
            hour_bcd !== 8'h00 || min_bcd !== 8'h00 || sec_bcd !== 8'h05 ||
            year_bcd !== 8'h26) begin
            errors = errors + 1;
            $display("ERROR power retain %02X:%02X:%02X %02X valid=%b",
                     hour_bcd, min_bcd, sec_bcd, year_bcd, valid);
        end

        // 7) VL 位（秒寄存器 bit7=1）：首次读到时 valid=0、read_error=1（时间不可信）
        set_time(8'h80, 8'h00, 8'h00, 8'h01, 8'h01, 8'h26);
        poll_now();
        checks = checks + 1;
        if (valid !== 1'b0 || read_error !== 1'b1) begin
            errors = errors + 1;
            $display("ERROR VL valid=%b read_error=%b exp 0/1", valid, read_error);
        end

        // 8) VL 自愈（r17.4 新增）：仅 VL 位被置位且其余 BCD 合法时，
        //    RTL 自动回写秒寄存器清 VL，10ms 后回读恢复 valid=1。
        //    这里等待自愈窗口完成后验证恢复，不放宽第 7 项的初始断言。
        wait_ms(20);
        checks = checks + 1;
        if (valid !== 1'b1 || read_error !== 1'b0) begin
            errors = errors + 1;
            $display("ERROR VL selfheal valid=%b err=%b exp 1/0", valid, read_error);
        end
        // 自愈后模型内 VL 位应已被清零
        checks = checks + 1;
        if ((u_model.mem[2] & 8'h80) !== 8'h00) begin
            errors = errors + 1;
            $display("ERROR VL selfheal not cleared sec_reg=%02X", u_model.mem[2]);
        end

        // 8b) 自愈成功后继续轮询，应持续有效且秒值正常推进
        set_time(8'h05, 8'h00, 8'h00, 8'h01, 8'h01, 8'h26);
        poll_now();
        checks = checks + 1;
        if (valid !== 1'b1 || read_error !== 1'b0 || sec_bcd !== 8'h05) begin
            errors = errors + 1;
            $display("ERROR VL recover valid=%b err=%b sec=%02X", valid, read_error, sec_bcd);
        end

        // 9) 校时写入：12:34:56 写入控制寄存器+时分秒，写后自动回读
        set_time(8'h00, 8'h00, 8'h00, 8'h01, 8'h01, 8'h26);
        poll_now();
        @(negedge clk);
        set_hour = 8'd12;
        set_min  = 8'd34;
        set_sec  = 8'd56;
        set_req  = 1'b1;
        @(negedge clk);
        set_req  = 1'b0;
        t = 0;
        while (!set_done && t < 2_000_000) begin
            @(negedge clk);
            t = t + 1;
        end
        checks = checks + 1;
        if (!set_done || set_error) begin
            errors = errors + 1;
            $display("ERROR set_time done=%b error=%b", set_done, set_error);
        end
        // 写后 10ms 自动回读
        t = 0;
        while ((sec_bcd !== 8'h56) && t < 2_000_000) begin
            @(negedge clk);
            t = t + 1;
        end
        checks = checks + 1;
        if (valid !== 1'b1 || hour_bcd !== 8'h12 ||
            min_bcd !== 8'h34 || sec_bcd !== 8'h56) begin
            errors = errors + 1;
            $display("ERROR set readback %02X:%02X:%02X valid=%b",
                     hour_bcd, min_bcd, sec_bcd, valid);
        end
        checks = checks + 1;
        if ((u_model.mem[0] !== 8'h00) || (u_model.mem[2] !== 8'h56) ||
            (u_model.mem[3] !== 8'h34) || (u_model.mem[4] !== 8'h12)) begin
            errors = errors + 1;
            $display("ERROR set regs ctrl=%02X s=%02X m=%02X h=%02X",
                     u_model.mem[0], u_model.mem[2], u_model.mem[3], u_model.mem[4]);
        end

        // 8) sample_valid：7 次合法样本各一次脉冲（含校时后回读）；
        //    非法 BCD/NACK 不产生。
        //    r17.4：VL 自愈成功后的回读会产生第 7 次合法样本（自愈前 VL 态不产生）。
        checks = checks + 1;
        if (sv_count !== 7) begin
            errors = errors + 1;
            $display("ERROR sample_valid count=%0d exp 7", sv_count);
        end
        checks = checks + 1;
        if (sv_errors !== 0) begin
            errors = errors + 1;
            $display("ERROR sample_valid violations=%0d", sv_errors);
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS checks=%0d errors=0", checks);
        end else begin
            $display("SELFCHECK: FAIL checks=%0d errors=%0d", checks, errors);
        end
        $finish;
    end

    initial begin
        #300_000_000;
        $display("SELFCHECK: FAIL timeout at tb level");
        $finish;
    end

endmodule
