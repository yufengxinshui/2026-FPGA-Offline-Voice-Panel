`timescale 1ns / 1ps
// 有源蜂鸣器控制：一短鸣/两短鸣/三短鸣（100ms 鸣 + 100ms 停）
// 依据：command_dictionary.md §6（高电平鸣叫、静音全屏蔽、不阻塞执行器）
// 请求为单周期脉冲；忙时新请求丢弃（由上层保证不重叠）
module beep_ctrl #(
    parameter integer CLK_HZ  = 50_000_000,
    parameter integer BEEP_MS = 100
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        beep_valid,
    input  wire [1:0]  beep_mode,   // 1/2/3 短鸣
    input  wire        mute,
    output reg         beep,
    output reg         busy
);

    localparam ST_IDLE = 2'd0;
    localparam ST_ON   = 2'd1;
    localparam ST_OFF  = 2'd2;

    wire tick_1ms;

    reg [1:0]  state;
    reg [1:0]  pulses_left;
    reg [7:0]  ms_cnt;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= ST_IDLE;
            pulses_left <= 2'd0;
            ms_cnt      <= 8'd0;
            beep        <= 1'b0;
            busy        <= 1'b0;
        end else begin
            // 静音优先：立即终止当前鸣叫
            if (mute) begin
                state       <= ST_IDLE;
                pulses_left <= 2'd0;
                ms_cnt      <= 8'd0;
                beep        <= 1'b0;
                busy        <= 1'b0;
            end else begin
                case (state)
                    ST_IDLE: begin
                        beep <= 1'b0;
                        busy <= 1'b0;
                        if (beep_valid && (beep_mode != 2'd0)) begin
                            pulses_left <= beep_mode;
                            ms_cnt      <= BEEP_MS;
                            beep        <= 1'b1;
                            busy        <= 1'b1;
                            state       <= ST_ON;
                        end
                    end

                    ST_ON: begin
                        beep <= 1'b1;
                        if (tick_1ms) begin
                            if (ms_cnt <= 8'd1) begin
                                beep <= 1'b0;
                                if (pulses_left <= 2'd1) begin
                                    busy  <= 1'b0;
                                    state <= ST_IDLE;
                                end else begin
                                    ms_cnt      <= BEEP_MS;
                                    pulses_left <= pulses_left - 2'd1;
                                    state       <= ST_OFF;
                                end
                            end else begin
                                ms_cnt <= ms_cnt - 8'd1;
                            end
                        end
                    end

                    ST_OFF: begin
                        beep <= 1'b0;
                        if (tick_1ms) begin
                            if (ms_cnt <= 8'd1) begin
                                ms_cnt <= BEEP_MS;
                                beep   <= 1'b1;
                                state  <= ST_ON;
                            end else begin
                                ms_cnt <= ms_cnt - 8'd1;
                            end
                        end
                    end

                    default: state <= ST_IDLE;
                endcase
            end
        end
    end

endmodule
