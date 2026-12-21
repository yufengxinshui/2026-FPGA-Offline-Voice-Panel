`timescale 1ns/1ps
// ============================================================================
// 答辩导读：达芬奇 Lite V1.0 专用 LD3320 四模式诊断顶层，与正式功能 bitstream 分开使用。
// 输入处理：sys_rst_n 和 ld_sdo 分别经过同步链，再交给诊断状态机，降低异步输入引起的亚稳态风险。
// 输出观察：selftest_done 对应 J5-18，selftest_pass[0..3] 对应 J5-19..22，均为 3.3 V 逻辑输出。
// 参数配置：50 MHz 主时钟、250 个时钟的 SPI 半周期、10 ms 复位和 20 ms 响应窗口。
// 结果边界：某位为 1 仅表示对应 SPI 模式通过固定寄存器与写入回读测试，不代表识别功能已经验收。
// 验证入口：仿真使用 tb_ld3320_mode_selftest；实板需结合示波器/逻辑分析仪和 LD3320 接线检查。
// ============================================================================
module ld3320_selftest_davinci_top (
    input wire clk, sys_rst_n, ld_sdo,
    output wire ld_rst_n, ld_cs_n, ld_sck, ld_sdi,
    output wire selftest_done,
    output wire [3:0] selftest_pass
);
    (* ASYNC_REG = "TRUE" *) reg [2:0] reset_sync = 3'b0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] sdo_sync = 2'b0;
    always @(posedge clk) begin
        reset_sync <= {reset_sync[1:0], sys_rst_n};
        sdo_sync <= {sdo_sync[0], ld_sdo};
    end
    wire rst = !reset_sync[2];
    wire [1:0] mode;
    wire [7:0] last_read;
    ld3320_mode_selftest #(
        .CLK_HZ(50_000_000), .HALF_CYCLES(250), .RESET_MS(10), .SETTLE_MS(20)
    ) diagnostic (
        .clk(clk), .rst(rst), .ld_sdo(sdo_sync[1]),
        .ld_cs_n(ld_cs_n), .ld_sck(ld_sck), .ld_sdi(ld_sdi), .ld_rst_n(ld_rst_n),
        .done(selftest_done), .pass_mask(selftest_pass),
        .mode(mode), .last_read(last_read)
    );
endmodule
