`timescale 1ns / 1ps
// SSD1309 4 线 SPI 行为模型（只写）
// 依据：SSD1309 Rev1.1 §8.1.3（SDIN 上升沿移入、MSB first）、§9.3~9.5 命令表
// 维护 128x64 GDDRAM 影子缓冲、页/列指针、寻址模式与命令日志，供自检 testbench 比对
// 不作为可综合代码使用
module model_ssd1309 (
    input  wire cs_n,
    input  wire sclk,
    input  wire sdin,
    input  wire dc,
    input  wire res_n,

    output reg  display_on
);

    reg [7:0]  mem [0:1023];
    reg [7:0]  cmd_log [0:127];
    integer    cmd_count;
    integer    data_count;

    reg [7:0]  sh;
    reg [3:0]  bitcnt;
    reg [7:0]  cmd;
    reg [1:0]  addr_mode;
    reg [6:0]  col_ptr;
    reg [6:0]  col_start;
    reg [6:0]  col_end;
    reg [2:0]  page_ptr;
    reg [2:0]  page_start;
    reg [2:0]  page_end;
    reg [2:0]  arg_left;
    reg [1:0]  arg_kind;    // 1=列窗口, 2=页窗口, 3=其他单参数
    reg [7:0]  arg1;
    reg [7:0]  arg_cmd;

    integer i;

    initial begin
        for (i = 0; i < 1024; i = i + 1) begin
            mem[i] = 8'h00;
        end
        for (i = 0; i < 128; i = i + 1) begin
            cmd_log[i] = 8'h00;
        end
        cmd_count   = 0;
        data_count  = 0;
        display_on  = 1'b0;
        sh          = 8'h00;
        bitcnt      = 4'd0;
        addr_mode   = 2'b00;
        col_ptr     = 7'd0;
        col_start   = 7'd0;
        col_end     = 7'd127;
        page_ptr    = 3'd0;
        page_start  = 3'd0;
        page_end    = 3'd7;
        arg_left    = 3'd0;
        arg_kind    = 2'd0;
        arg1        = 8'h00;
    end

    always @(negedge res_n) begin
        display_on <= 1'b0;
        addr_mode  <= 2'b00;
        col_ptr    <= 7'd0;
        col_start  <= 7'd0;
        col_end    <= 7'd127;
        page_ptr   <= 3'd0;
        page_start <= 3'd0;
        page_end   <= 3'd7;
        bitcnt     <= 4'd0;
        sh         <= 8'h00;
        arg_left   <= 3'd0;
    end

    // CS 上升沿丢弃半字节
    always @(posedge cs_n) begin
        bitcnt <= 4'd0;
    end

    always @(posedge sclk) begin
        if (!cs_n) begin
            sh     <= {sh[6:0], sdin};
            bitcnt <= bitcnt + 4'd1;

            if (bitcnt == 4'd7) begin
                cmd    <= {sh[6:0], sdin};
                bitcnt <= 4'd0;

                if (dc) begin
                    // 数据字节写入 GDDRAM
                    mem[{page_ptr, col_ptr}] <= {sh[6:0], sdin};
                    data_count <= data_count + 1;

                    if (addr_mode == 2'b00) begin
                        if (col_ptr >= col_end) begin
                            col_ptr <= col_start;
                            if (page_ptr >= page_end) begin
                                page_ptr <= page_start;
                            end else begin
                                page_ptr <= page_ptr + 3'd1;
                            end
                        end else begin
                            col_ptr <= col_ptr + 7'd1;
                        end
                    end else if (addr_mode == 2'b01) begin
                        if (page_ptr >= page_end) begin
                            page_ptr <= page_start;
                            if (col_ptr >= col_end) begin
                                col_ptr <= col_start;
                            end else begin
                                col_ptr <= col_ptr + 7'd1;
                            end
                        end else begin
                            page_ptr <= page_ptr + 3'd1;
                        end
                    end else begin
                        if (col_ptr >= 7'd127) begin
                            col_ptr <= 7'd0;
                        end else begin
                            col_ptr <= col_ptr + 7'd1;
                        end
                    end
                end else begin
                    if (cmd_count < 128) begin
                        cmd_log[cmd_count] <= {sh[6:0], sdin};
                        cmd_count <= cmd_count + 1;
                    end

                    if (arg_left != 3'd0) begin
                        // 多字节命令参数
                        if (arg_kind == 2'd1) begin
                            if (arg_left == 3'd2) begin
                                col_start <= {sh[6:0], sdin};
                                arg1      <= {sh[6:0], sdin};
                            end else begin
                                col_end <= {sh[6:0], sdin};
                                col_ptr <= arg1[6:0];
                            end
                        end else if (arg_kind == 2'd2) begin
                            if (arg_left == 3'd2) begin
                                page_start <= {sh[4:0], sdin};
                                arg1       <= {sh[6:0], sdin};
                            end else begin
                                page_end <= {sh[4:0], sdin};
                                page_ptr <= arg1[2:0];
                            end
                        end else if (arg_cmd == 8'h20) begin
                            addr_mode <= {sh[0], sdin};
                        end
                        arg_left <= arg_left - 3'd1;
                    end else begin
                        case ({sh[6:0], sdin})
                            8'h21: begin arg_left <= 3'd2; arg_kind <= 2'd1; arg_cmd <= 8'h21; end
                            8'h22: begin arg_left <= 3'd2; arg_kind <= 2'd2; arg_cmd <= 8'h22; end
                            8'h20: begin arg_left <= 3'd1; arg_kind <= 2'd3; arg_cmd <= 8'h20; end
                            8'h81, 8'hD3, 8'hD5, 8'hD9, 8'hDA, 8'hDB: begin
                                arg_left <= 3'd1; arg_kind <= 2'd3; arg_cmd <= {sh[6:0], sdin};
                            end
                            8'hAE: display_on <= 1'b0;
                            8'hAF: display_on <= 1'b1;
                            default: begin
                                if (({sh[6:0], sdin} >= 8'h00) && ({sh[6:0], sdin} <= 8'h0F)) begin
                                    col_ptr <= {col_ptr[6:4], sh[2:0], sdin};
                                end else if (({sh[6:0], sdin} >= 8'h10) && ({sh[6:0], sdin} <= 8'h1F)) begin
                                    col_ptr <= {sh[2:0], sdin, col_ptr[3:0]};
                                end else if (({sh[6:0], sdin} >= 8'hB0) && ({sh[6:0], sdin} <= 8'hB7)) begin
                                    page_ptr <= {sh[1:0], sdin};
                                end
                            end
                        endcase
                    end
                end
            end
        end
    end

endmodule
