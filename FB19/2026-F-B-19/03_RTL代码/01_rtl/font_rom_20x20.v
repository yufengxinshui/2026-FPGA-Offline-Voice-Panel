`timescale 1ns / 1ps
// 20x20 实心图标 ROM：8 字 x 20 行 x 20 bit（bit0=最左像素）
// 编码：0 灯泡 1 插头 2 铃铛 3 麦克风 4 锁 5 对勾 6 箭头 7 风扇
// 来源：00_doc/m8_ui_plan.md §4.6 点阵逐像素照抄（禁止重绘）
module font_rom_20x20 (
    input  wire        clk,
    input  wire [2:0]  char_code,
    input  wire [4:0]  row,
    output reg  [19:0]  row_bits
);

    (* rom_style = "block" *) reg [19:0] rom [0:159];

    initial begin
        rom[8'h0] = 20'h0;
        rom[8'h1] = 20'h0;
        rom[8'h2] = 20'h0;
        rom[8'h3] = 20'hF00;
        rom[8'h4] = 20'h1F80;
        rom[8'h5] = 20'h1F80;
        rom[8'h6] = 20'h1F80;
        rom[8'h7] = 20'h1F80;
        rom[8'h8] = 20'hF00;
        rom[8'h9] = 20'hF00;
        rom[8'hA] = 20'h600;
        rom[8'hB] = 20'h600;
        rom[8'hC] = 20'hF00;
        rom[8'hD] = 20'h600;
        rom[8'hE] = 20'h600;
        rom[8'hF] = 20'h0;
        rom[8'h10] = 20'h0;
        rom[8'h11] = 20'h0;
        rom[8'h12] = 20'h0;
        rom[8'h13] = 20'h0;
        rom[8'h14] = 20'h0;
        rom[8'h15] = 20'h0;
        rom[8'h16] = 20'h0;
        rom[8'h17] = 20'h900;
        rom[8'h18] = 20'h900;
        rom[8'h19] = 20'h900;
        rom[8'h1A] = 20'h900;
        rom[8'h1B] = 20'h1F80;
        rom[8'h1C] = 20'h3FC0;
        rom[8'h1D] = 20'h3FC0;
        rom[8'h1E] = 20'h3FC0;
        rom[8'h1F] = 20'h3FC0;
        rom[8'h20] = 20'h3FC0;
        rom[8'h21] = 20'h1F80;
        rom[8'h22] = 20'h600;
        rom[8'h23] = 20'h600;
        rom[8'h24] = 20'h600;
        rom[8'h25] = 20'h0;
        rom[8'h26] = 20'h0;
        rom[8'h27] = 20'h0;
        rom[8'h28] = 20'h0;
        rom[8'h29] = 20'h0;
        rom[8'h2A] = 20'h600;
        rom[8'h2B] = 20'h600;
        rom[8'h2C] = 20'h600;
        rom[8'h2D] = 20'hF00;
        rom[8'h2E] = 20'hF00;
        rom[8'h2F] = 20'h1F80;
        rom[8'h30] = 20'h1F80;
        rom[8'h31] = 20'h3FC0;
        rom[8'h32] = 20'h3FC0;
        rom[8'h33] = 20'h7FE0;
        rom[8'h34] = 20'hFFF0;
        rom[8'h35] = 20'h0;
        rom[8'h36] = 20'h600;
        rom[8'h37] = 20'h0;
        rom[8'h38] = 20'h0;
        rom[8'h39] = 20'h0;
        rom[8'h3A] = 20'h0;
        rom[8'h3B] = 20'h0;
        rom[8'h3C] = 20'h0;
        rom[8'h3D] = 20'h0;
        rom[8'h3E] = 20'h0;
        rom[8'h3F] = 20'hF00;
        rom[8'h40] = 20'hF00;
        rom[8'h41] = 20'h1F80;
        rom[8'h42] = 20'h1F80;
        rom[8'h43] = 20'h1F80;
        rom[8'h44] = 20'hF00;
        rom[8'h45] = 20'hF00;
        rom[8'h46] = 20'h2040;
        rom[8'h47] = 20'h2040;
        rom[8'h48] = 20'h1080;
        rom[8'h49] = 20'hF00;
        rom[8'h4A] = 20'h600;
        rom[8'h4B] = 20'h600;
        rom[8'h4C] = 20'h1F80;
        rom[8'h4D] = 20'h0;
        rom[8'h4E] = 20'h0;
        rom[8'h4F] = 20'h0;
        rom[8'h50] = 20'h0;
        rom[8'h51] = 20'h0;
        rom[8'h52] = 20'h0;
        rom[8'h53] = 20'h600;
        rom[8'h54] = 20'h900;
        rom[8'h55] = 20'h1080;
        rom[8'h56] = 20'h1080;
        rom[8'h57] = 20'h1080;
        rom[8'h58] = 20'h1080;
        rom[8'h59] = 20'h7FE0;
        rom[8'h5A] = 20'h7FE0;
        rom[8'h5B] = 20'h7FE0;
        rom[8'h5C] = 20'h7FE0;
        rom[8'h5D] = 20'h7FE0;
        rom[8'h5E] = 20'h7FE0;
        rom[8'h5F] = 20'h7FE0;
        rom[8'h60] = 20'h7FC0;
        rom[8'h61] = 20'h0;
        rom[8'h62] = 20'h0;
        rom[8'h63] = 20'h0;
        rom[8'h64] = 20'h0;
        rom[8'h65] = 20'h0;
        rom[8'h66] = 20'h0;
        rom[8'h67] = 20'h0;
        rom[8'h68] = 20'h0;
        rom[8'h69] = 20'h0;
        rom[8'h6A] = 20'h6000;
        rom[8'h6B] = 20'h3000;
        rom[8'h6C] = 20'h1800;
        rom[8'h6D] = 20'hC00;
        rom[8'h6E] = 20'h630;
        rom[8'h6F] = 20'h360;
        rom[8'h70] = 20'h1C0;
        rom[8'h71] = 20'h0;
        rom[8'h72] = 20'h0;
        rom[8'h73] = 20'h0;
        rom[8'h74] = 20'h0;
        rom[8'h75] = 20'h0;
        rom[8'h76] = 20'h0;
        rom[8'h77] = 20'h0;
        rom[8'h78] = 20'h0;
        rom[8'h79] = 20'h0;
        rom[8'h7A] = 20'h0;
        rom[8'h7B] = 20'h0;
        rom[8'h7C] = 20'h0;
        rom[8'h7D] = 20'h0;
        rom[8'h7E] = 20'h0;
        rom[8'h7F] = 20'h3000;
        rom[8'h80] = 20'h6000;
        rom[8'h81] = 20'hF400;
        rom[8'h82] = 20'hFFE0;
        rom[8'h83] = 20'h6000;
        rom[8'h84] = 20'h3000;
        rom[8'h85] = 20'h0;
        rom[8'h86] = 20'h0;
        rom[8'h87] = 20'h0;
        rom[8'h88] = 20'h0;
        rom[8'h89] = 20'h0;
        rom[8'h8A] = 20'h0;
        rom[8'h8B] = 20'h0;
        rom[8'h8C] = 20'h1C00;
        rom[8'h8D] = 20'h3E00;
        rom[8'h8E] = 20'h3F00;
        rom[8'h8F] = 20'h3F00;
        rom[8'h90] = 20'h1F00;
        rom[8'h91] = 20'h1F0E;
        rom[8'h92] = 20'hF3F;
        rom[8'h93] = 20'h77F;
        rom[8'h94] = 20'h1F8FF;
        rom[8'h95] = 20'h3F8FE;
        rom[8'h96] = 20'h7F8FC;
        rom[8'h97] = 20'h7F700;
        rom[8'h98] = 20'h7E780;
        rom[8'h99] = 20'h387C0;
        rom[8'h9A] = 20'h7C0;
        rom[8'h9B] = 20'h7E0;
        rom[8'h9C] = 20'h7E0;
        rom[8'h9D] = 20'h3E0;
        rom[8'h9E] = 20'h1C0;
        rom[8'h9F] = 20'h0;
    end

    always @(posedge clk) begin
        row_bits <= rom[char_code * 20 + row];
    end

endmodule
