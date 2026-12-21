// LD3320 原生 SPI 语音识别寄存器初始化序列。
// ld3320_vocab.svh 由 tools/voice_vocab.csv 自动生成。
localparam [7:0] LD_REG_IRQ = 8'h2B, LD_REG_READY = 8'hB2,
                 LD_REG_STATUS = 8'hBF, LD_REG_COUNT = 8'hBA, LD_REG_RESULT = 8'hC5;

    // 寄存器顺序和延时遵循模块参考 ASR 初始化步骤。
    // 查表结果包含每次传输后的等待时间，单位为毫秒。
    always @* begin
        {sequence_read, sequence_addr, sequence_data, delay_ms} = 0;
        case (state)
            INIT_ASR: case (step)
                5'd0: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, 16'h0600, 4'd0};
                5'd1: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h1735, 4'd5};
                5'd2: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, 16'h0600, 4'd0};
                5'd3: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h8903, 4'd5};
                5'd4: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hCF43, 4'd5};
                5'd5: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hCB02, 4'd0};
                5'd6: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 8'h11, pll[31:24], 4'd0};
                5'd7: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h1E00, 4'd0};
                5'd8: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 8'h19, pll[23:16], 4'd0};
                5'd9: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 8'h1B, pll[15:8], 4'd0};
                5'd10: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 8'h1D, pll[7:0], 4'd5};
                5'd11: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hCD04, 4'd0};
                5'd12: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h174C, 4'd5};
                5'd13: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hB900, 4'd0};
                5'd14: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hCF4F, 4'd0};
                5'd15: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h6FFF, 4'd0};
                5'd16: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hBD00, 4'd0};
                5'd17: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h1748, 4'd5};
                5'd18: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h3C80, 4'd0};
                5'd19: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h3E07, 4'd0};
                5'd20: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h38FF, 4'd0};
                5'd21: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h3A07, 4'd0};
                5'd22: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h4000, 4'd0};
                5'd23: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h4208, 4'd0};
                5'd24: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h4400, 4'd0};
                5'd25: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h4608, 4'd10};
                default: ;
            endcase
            START_ASR: case (step)
                5'd0: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 8'h35, (USE_RUNTIME_TUNING ? gain : `PANEL_LD_GAIN), 4'd0}; 
                5'd1: {sequence_read, sequence_addr, sequence_data, delay_ms} =
                    {1'b0, 8'hB3, (USE_RUNTIME_TUNING ? sensitivity : `PANEL_LD_SENSITIVITY), 4'd0};
                5'd2: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h1C09, 4'd0};
                5'd3: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hBD20, 4'd0};
                5'd4: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h0801, 4'd5};
                5'd5: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h0800, 4'd5};
                5'd6: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_READY, 8'h00, 4'd0};
                5'd7: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, LD_REG_READY, 8'hFF, 4'd0};
                5'd8: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h3706, 4'd5};
                5'd9: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h3706, 4'd5};
                5'd10: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h1C0B, 4'd0};
                5'd11: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h2910, 4'd0};
                5'd12: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hBD00, 4'd0};
                default: ;
            endcase
            POLL_IRQ: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_IRQ, 8'h00, 4'd0};
            READ_RESULT: case (step)
                5'd0: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_IRQ, 8'h00, 4'd0};
                5'd1: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_READY, 8'h00, 4'd0};
                5'd2: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_STATUS, 8'h00, 4'd0};
                5'd3: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_COUNT, 8'h00, 4'd0};
                5'd4: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b1, LD_REG_RESULT, 8'h00, 4'd0};
                default: ;
            endcase
            CLEAR_RESULT: case (step)
                5'd0: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h2900, 4'd0};
                5'd1: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h0200, 4'd0};
                5'd2: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, LD_REG_IRQ, 8'h00, 4'd0};
                5'd3: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'h1C00, 4'd0};
                5'd4: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, LD_REG_COUNT, 8'h00, 4'd0};
                5'd5: {sequence_read, sequence_addr, sequence_data, delay_ms} = {1'b0, 16'hBC00, 4'd0};
                default: ;
            endcase
            default: ;
        endcase
    end

