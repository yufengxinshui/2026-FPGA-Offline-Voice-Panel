`timescale 1ns / 1ps
// M8 P0 自检：字模测试页 7 页轮播、整帧内容、display_busy 互锁
// 输出：frame_page0.hex ~ frame_page6.hex（每页 1024 字节，供离线转 PNG 目检）
module tb_ui_font_test;

    reg clk;
    reg rst_n;

    wire        refresh_done;
    wire        fb_we;
    wire [9:0]  fb_addr;
    wire [7:0]  fb_wdata;

    // display_busy 周期占用，验证拷贝期间不写帧缓冲
    reg [9:0] busy_cnt;
    reg       display_busy;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_cnt     <= 10'd0;
            display_busy <= 1'b0;
        end else begin
            busy_cnt <= busy_cnt + 10'd1;
            display_busy <= (busy_cnt < 10'd50);
        end
    end

    ui_font_test #(
        .CLK_HZ  (1_000_000),
        .PAGE_MS (1)
    ) u_dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .display_busy (display_busy),
        .refresh_done (refresh_done),
        .fb_we        (fb_we),
        .fb_addr      (fb_addr),
        .fb_wdata     (fb_wdata)
    );

    reg [7:0] frame_mem [0:1023];

    integer errors;
    integer pages;
    integer ink;
    integer i;
    integer fd;
    integer busy_violation;
    integer page_ink [0:6];
    reg [1023:0] fname;

    always #10 clk = ~clk;   // 50MHz

    // 收集整帧写入；检查 display_busy 期间绝不写
    always @(posedge clk) begin
        if (!rst_n) begin
            busy_violation <= 0;
        end else begin
            if (fb_we) begin
                frame_mem[fb_addr] <= fb_wdata;
                if (display_busy) begin
                    busy_violation <= busy_violation + 1;
                end
            end
        end
    end

    // 每页完成时统计墨迹并落盘
    always @(posedge clk) begin
        if (rst_n && refresh_done) begin
            ink = 0;
            for (i = 0; i < 1024; i = i + 1) begin
                ink = ink + (frame_mem[i][0] + frame_mem[i][1] + frame_mem[i][2] + frame_mem[i][3]
                           + frame_mem[i][4] + frame_mem[i][5] + frame_mem[i][6] + frame_mem[i][7]);
            end
            page_ink[pages % 7] = ink;
            $sformat(fname, "frame_page%0d.hex", pages % 7);
            fd = $fopen(fname, "w");
            if (fd == 0) begin
                $display("ERROR: cannot open %0s", fname);
                errors = errors + 1;
            end else begin
                for (i = 0; i < 1024; i = i + 1) begin
                    $fdisplay(fd, "%02x", frame_mem[i]);
                end
                $fclose(fd);
            end
            $display("INFO: page %0d done, ink=%0d", pages % 7, ink);
            pages = pages + 1;
        end
    end

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        errors = 0;
        pages = 0;
        for (i = 0; i < 7; i = i + 1) begin
            page_ink[i] = 0;
        end

        repeat (20) @(posedge clk);
        rst_n = 1'b1;

        // 7 页 + 回到第 1 页，确认轮播闭环
        wait (pages >= 8);
        repeat (10) @(posedge clk);

        if (pages < 8) begin
            $display("FAIL: only %0d pages", pages);
            errors = errors + 1;
        end
        for (i = 0; i < 7; i = i + 1) begin
            if (page_ink[i] < 100) begin
                $display("FAIL: page %0d ink=%0d (<100)", i, page_ink[i]);
                errors = errors + 1;
            end
        end
        if (busy_violation != 0) begin
            $display("FAIL: fb_we during display_busy, count=%0d", busy_violation);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("SELFCHECK: PASS");
        end else begin
            $display("SELFCHECK: FAIL errors=%0d", errors);
        end
        $finish;
    end

    // 超时保护
    initial begin
        #10_000_000;
        if (pages < 8) begin
            $display("FAIL: timeout, pages=%0d", pages);
            $display("SELFCHECK: FAIL");
            $finish;
        end
    end

endmodule
