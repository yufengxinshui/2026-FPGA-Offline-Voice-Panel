// ============================================================================
// 答辩导读：UART 文本记录发送器，把测量结果编码为便于电脑保存和制表的 CSV 行。
// 帧格式：L 表示响应记录，R 表示识别率记录；索引、命令、标志使用十六进制，三组数据使用固定宽度字段。
// 流控规则：ready && valid 时锁存整条记录，发送期间 active 保持忙，避免后续请求覆盖当前内容。
// 字符生成：column 选择当前 ASCII 字符，十六进制半字节通过 hex_char 转为 0-9/A-F。
// UART 时序：BIT_CYCLES 决定位宽，shift 包含 1 位起始、8 位数据和 1 位停止，空闲 TX 保持高电平。
// 答辩用途：串口日志可直接作为响应时间与识别率原始证据，字段固定便于脚本自动校验。
// 验证入口：通过 panel_review 导出测试检查字符顺序、波特率和记录完整性。
// ============================================================================
`timescale 1ns/1ps

// 每个请求输出一条记录，字段格式为 K,II,CC,FF,AAAAAAAA,BBBBBBBB,CCCCCCCC。
module review_csv_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD = 115200
) (
    input logic clk, rst,
    input logic valid, recognition,
    input logic [7:0] index, code, flags,
    input logic [31:0] a, b, c,
    output wire ready, tx
);
    localparam integer BIT_CYCLES = (CLK_HZ + BAUD / 2) / BAUD;
    localparam integer DIV_W = BIT_CYCLES <= 1 ? 1 : $clog2(BIT_CYCLES);
    logic active;
    logic record_kind;
    logic [7:0] record_index, record_code, record_flags;
    logic [95:0] record_values;
    logic [5:0] column;
    logic [3:0] bits_left;
    logic [DIV_W-1:0] countdown;
    logic [9:0] shift;

    function automatic [7:0] hex_char(input [3:0] value);
        hex_char = (value < 10 ? 8'h30 : 8'h37) + value;
    endfunction

    logic [7:0] character;
    always_comb begin
        character = 8'h2C;
        case (column)
            0: character = record_kind ? "R" : "L";
            2: character = hex_char(record_index[7:4]);
            3: character = hex_char(record_index[3:0]);
            5: character = hex_char(record_code[7:4]);
            6: character = hex_char(record_code[3:0]);
            8: character = hex_char(record_flags[7:4]);
            9: character = hex_char(record_flags[3:0]);
            11,12,13,14,15,16,17,18,20,21,22,23,24,25,26,27,29,30,31,32,33,34,35,36:
                character = hex_char(record_values[95:92]);
            37: character = 8'h0D;
            38: character = 8'h0A;
            default: ;
        endcase
    end

    assign ready = !active && !rst;
    assign tx = bits_left == 0 ? 1'b1 : shift[0];

    always_ff @(posedge clk) begin
        if (rst) begin
            active <= 0;
            record_kind <= 0;
            record_index <= 0;
            record_code <= 0;
            record_flags <= 0;
            record_values <= 0;
            column <= 0;
            bits_left <= 0;
            countdown <= 0;
            shift <= '1;
        end else if (ready && valid) begin
            active <= 1;
            record_kind <= recognition;
            record_index <= index;
            record_code <= code;
            record_flags <= flags;
            record_values <= {a, b, c};
            column <= 0;
        end else if (active) begin
            if (bits_left == 0) begin
                bits_left <= 10;
                countdown <= DIV_W'(BIT_CYCLES - 1);
                shift <= {1'b1, character, 1'b0};
                if ((column >= 11 && column <= 18) || (column >= 20 && column <= 27) ||
                    (column >= 29 && column <= 36)) record_values <= {record_values[91:0], 4'd0};
            end else if (countdown == 0) begin
                countdown <= DIV_W'(BIT_CYCLES - 1);
                bits_left <= bits_left - 1'b1;
                shift <= {1'b1, shift[9:1]};
                if (bits_left == 1) begin
                    if (column == 38) active <= 0;
                    else column <= column + 1'b1;
                end
            end else countdown <= countdown - 1'b1;
        end
    end
endmodule
