// 自检测试台：tb_ld3320_words，负责模拟输入、等待输出并用断言检查结果。
// PASS 表示本测试覆盖的仿真条件成立；真实引脚电压、负载和识别率仍需上板测量。
// 修改时保留超时保护和错误断言，避免测试永久等待或误报通过。
`timescale 1ns/1ps

module tb_ld3320_words;
    `include "ld3320_vocab.svh"
    localparam integer HALF_CYCLES = 3;
    localparam integer MS_CYCLES = 10; // 只压缩芯片等待时间，传输协议的检查仍然保留。
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg start = 0;
    reg sdo = 0;
    wire busy, done, ok, reg_valid, reg_ready, reg_read, reg_rsp;
    wire [7:0] reg_addr, reg_data, reg_result;
    wire cs_n, sck, sdi;
    integer frames = 0;
    localparam integer WORD_COUNT = LAST_WORD;
    string expected_words [1:WORD_COUNT];

    ld3320_words #(.CLK_HZ(MS_CYCLES * 1000)) words (
        .clk(clk), .rst(rst), .start(start), .command_mode(1'b1), .busy(busy), .done(done), .ok(ok),
        .reg_valid(reg_valid), .reg_ready(reg_ready), .reg_read(reg_read),
        .reg_addr(reg_addr), .reg_data(reg_data), .reg_rsp(reg_rsp), .reg_result(reg_result)
    );
    ld3320_spi #(.HALF_CYCLES(HALF_CYCLES)) spi (
        .clk(clk), .rst(rst), .req_valid(reg_valid), .req_ready(reg_ready), .req_read(reg_read),
        .req_addr(reg_addr), .req_data(reg_data), .rsp_valid(reg_rsp), .rsp_data(reg_result),
        .stream_valid(1'b0), .stream_ready(), .stream_addr(8'd0), .stream_data(32'd0), .stream_len(3'd0), .stream_done(),
        .cs_n(cs_n), .sck(sck), .sdi(sdi), .sdo(sdo)
    );

    task automatic begin_load;
        @(negedge clk);
        start = 1;
        @(negedge clk);
        start = 0;
    endtask

    task automatic check_frame(input [23:0] expected, input [7:0] read_data,
                               input time minimum_gap = 0);
        reg [23:0] captured;
        time last_end;
        last_end = $time;
        @(negedge cs_n);
        if (sck !== 1'b1 || $time - last_end < minimum_gap)
            $fatal(1, "Missing SPI idle phase or inter-register delay on frame %0d", frames);
        sdo = 0;
        for (integer bit_id = 23; bit_id >= 0; bit_id--) begin
            @(negedge sck);
            if (cs_n !== 1'b0 || reg_ready !== 1'b0 || reg_rsp !== 1'b0)
                $fatal(1, "SPI frame ended early at bit %0d", bit_id);
            captured[bit_id] = sdi;
            @(posedge sck);
            if (bit_id <= 8 && bit_id > 0) begin
                #3;
                sdo = read_data[bit_id - 1];
            end
        end
        fork : frame_end
            begin
                @(posedge cs_n);
                #1;
                if (reg_rsp !== 1'b1)
                    $fatal(1, "No response at end of SPI frame %0d", frames);
            end
            begin
                @(negedge sck);
                $fatal(1, "More than 24 SPI clocks in frame %0d", frames);
            end
        join_any
        disable frame_end;
        if (captured !== expected)
            $fatal(1, "Frame %0d expected %h, got %h", frames, expected, captured);
        if (expected[23:16] == 8'h05 && reg_result !== read_data)
            $fatal(1, "SPI read expected %h, got %h", read_data, reg_result);
        frames++;
    endtask

    // Independent protocol oracle: table position is NOT the returned command ID.
    function automatic [7:0] expected_id(input integer index);
        if (index <= 16) expected_id = index;
        else if (index <= 29) expected_id = index + 4;
        else case (index)
            30: expected_id=2; 31: expected_id=3;
            32: expected_id=6; 33: expected_id=7;
            34: expected_id=10; 35: expected_id=11;
            36: expected_id=4; 37: expected_id=5;
            38: expected_id=8; 39: expected_id=9;
            40: expected_id=21; 41: expected_id=15;
            42: expected_id=26; 43: expected_id=27;
            44: expected_id=28; 45: expected_id=29; 46: expected_id=30;
            47: expected_id=31; 48: expected_id=32; 49: expected_id=33;
            50: expected_id=255;
            default: expected_id=0;
        endcase
    endfunction

    initial begin
        expected_words[1] = "xiao zhi";
        expected_words[2] = "kai deng";
        expected_words[3] = "guan deng";
        expected_words[4] = "deng liang yi dian";
        expected_words[5] = "deng an yi dian";
        expected_words[6] = "feng shan kai";
        expected_words[7] = "feng shan guan";
        expected_words[8] = "feng shan kuai yi dian";
        expected_words[9] = "feng shan man yi dian";
        expected_words[10] = "cha zuo kai";
        expected_words[11] = "cha zuo guan";
        expected_words[12] = "shui mian mo shi";
        expected_words[13] = "pu tong mo shi";
        expected_words[14] = "li jia mo shi";
        expected_words[15] = "quan guan";
        expected_words[16] = "qu xiao";
        expected_words[17] = "quan kai";
        expected_words[18] = "que ren";
        expected_words[19] = "yi hao";
        expected_words[20] = "er hao";
        expected_words[21] = "san hao";
        expected_words[22] = "deng dang wei";
        expected_words[23] = "feng shan dang wei";
        expected_words[24] = "deng yi dang";
        expected_words[25] = "deng er dang";
        expected_words[26] = "deng san dang";
        expected_words[27] = "feng shan yi dang";
        expected_words[28] = "feng shan er dang";
        expected_words[29] = "feng shan san dang";
        expected_words[30] = "da kai deng";
        expected_words[31] = "guan bi deng";
        expected_words[32] = "da kai feng shan";
        expected_words[33] = "guan bi feng shan";
        expected_words[34] = "da kai cha zuo";
        expected_words[35] = "guan bi cha zuo";
        expected_words[36] = "tiao liang deng";
        expected_words[37] = "tiao an deng";
        expected_words[38] = "feng shan jia su";
        expected_words[39] = "feng shan jian su";
        expected_words[40] = "quan bu da kai";
        expected_words[41] = "quan bu guan bi";
        expected_words[42] = "she zhi deng dang wei";
        expected_words[43] = "she zhi feng shan dang wei";
        expected_words[44] = "deng she wei yi dang";
        expected_words[45] = "deng she wei er dang";
        expected_words[46] = "deng she wei san dang";
        expected_words[47] = "feng shan she wei yi dang";
        expected_words[48] = "feng shan she wei er dang";
        expected_words[49] = "feng shan she wei san dang";
        expected_words[50] = "jin tian tian qi hen hao";
        if (WORD_COUNT != 50 || expected_id(30) != 8'd2 || expected_id(31) != 8'd3 || expected_id(50) != 8'hFF)
            $fatal(1, "Expected 50 entries with stable alias and reject IDs");
        repeat (3) @(negedge clk);
        rst = 0;
        fork
            begin_load();
            begin
                check_frame(24'h05_B2_00, 8'h82);
                for (integer word_id = 1; word_id <= WORD_COUNT; word_id++) begin
                    check_frame(24'h05_B2_00, 8'h21, word_id == 1 ? 20 * MS_CYCLES * 20 : 0);
                    // 词条结果 ID 必须与生成词表一致。
                    check_frame({16'h04_C1, expected_id(word_id)}, 0);
                    check_frame(24'h04_C3_00, 0);
                    check_frame(24'h04_08_04, 0);
                    check_frame(24'h04_08_00, 0, MS_CYCLES * 20);
                    for (integer i = 0; i < expected_words[word_id].len(); i++)
                        check_frame({16'h04_05, expected_words[word_id].getc(i)},
                                    0, i == 0 ? MS_CYCLES * 20 : 0);
                    check_frame({16'h04_B9, 8'(expected_words[word_id].len())}, 0);
                    check_frame(24'h04_B2_FF, 0);
                    check_frame(24'h04_37_04, 0);
                end
            end
        join
        @(posedge done);
        #1;
        if (!ok || busy) $fatal(1, "Vocabulary load did not finish");

        fork
            begin_load();
            begin
                check_frame(24'h05_B2_00, 8'h00);
                repeat (4) check_frame(24'h05_B2_00, 8'h00, 20 * MS_CYCLES * 20);
            end
        join
        @(posedge done);
        #1;
        if (ok || busy) $fatal(1, "Busy chip should fail after five polls");
        $display("PASS: tb_ld3320_words (%0d SPI frames, %0d entries including wake and ID255 reject phrase, readiness timeout)", frames, WORD_COUNT);
        $finish;
    end

    initial begin
        #6_000_000;
        $fatal(1, "Test timed out after %0d SPI frames", frames);
    end
endmodule
