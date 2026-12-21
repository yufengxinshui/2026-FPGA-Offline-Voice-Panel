`timescale 1ns / 1ps
// 三场景时序发生器：T0+0ms 灯、T0+200ms 风扇、T0+400ms 插座
// 依据：command_dictionary.md §3（Q02/Q03 场景参数、200ms 栅格、锁定跳过但栅格不压缩）
// 说明：
//   1. 场景参数固定：0 普通=灯中/风扇低/插座断/可鸣；1 睡眠=灯关/风扇低/插座断/静音；2 离家=全关/静音
//   2. 启动时锁存 lock_status，被锁对象跳过步骤，但时间栅格不变
//   3. preempt 立即取消剩余步骤，已执行步骤不回滚；start 同时到来时按新场景重开
//   4. 静音目标由 mute_target 输出，是否应用及何时应用由 cmd_arbiter 决定（提示音后置静音）
module scene_sequencer #(
    parameter integer FAN_DELAY_MS    = 200,
    parameter integer SOCKET_DELAY_MS = 400
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        tick_1ms,

    input  wire        start,
    input  wire        start_force_all, // 键盘场景=1：忽略既有手动锁（手动优先）
    input  wire [1:0]  scene_id,
    input  wire        preempt,
    input  wire [3:0]  lock_status,     // bit0 灯 / bit1 风扇 / bit2 插座 / bit3 静音

    output reg         busy,
    output reg         done,
    output reg         step_valid,
    output reg  [1:0]  step_obj,        // 0 灯 / 1 风扇 / 2 插座
    output reg  [1:0]  step_val,
    output wire [1:0]  mute_target      // 1=场景目标静音
);

    reg [1:0]  scene_r;
    reg [3:0]  locked_r;
    reg [15:0] ms_cnt;
    reg [1:0]  light_val;
    reg [1:0]  fan_val;
    reg        socket_val;

    // 场景参数表（Q02/Q03 冻结值）
    always @(*) begin
        case (scene_id)
            2'd0: begin light_val = 2'd1; fan_val = 2'd1; socket_val = 1'b0; end
            2'd1: begin light_val = 2'd0; fan_val = 2'd1; socket_val = 1'b0; end
            default: begin light_val = 2'd0; fan_val = 2'd0; socket_val = 1'b0; end
        endcase
    end

    assign mute_target = (scene_r == 2'd0) ? 1'b0 : 1'b1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy       <= 1'b0;
            done       <= 1'b0;
            step_valid <= 1'b0;
            step_obj   <= 2'd0;
            step_val   <= 2'd0;
            scene_r    <= 2'd0;
            locked_r   <= 4'd0;
            ms_cnt     <= 16'd0;
        end else begin
            done       <= 1'b0;
            step_valid <= 1'b0;

            if (start) begin
                // 新场景优先于抢占：装载参数并立即执行灯步骤（若未锁定）
                busy     <= 1'b1;
                scene_r  <= scene_id;
                locked_r <= start_force_all ? 4'b0000 : lock_status;
                ms_cnt   <= 16'd0;
                if (start_force_all || !lock_status[0]) begin
                    step_valid <= 1'b1;
                    step_obj   <= 2'd0;
                    step_val   <= light_val;
                end
            end else if (preempt) begin
                busy <= 1'b0;
                ms_cnt <= 16'd0;
            end else if (busy) begin
                if (tick_1ms) begin
                    ms_cnt <= ms_cnt + 16'd1;

                    // T0+200ms：风扇
                    if (ms_cnt == (FAN_DELAY_MS - 1)) begin
                        if (!locked_r[1]) begin
                            step_valid <= 1'b1;
                            step_obj   <= 2'd1;
                            step_val   <= fan_val;
                        end
                    end

                    // T0+400ms：插座并结束
                    if (ms_cnt == (SOCKET_DELAY_MS - 1)) begin
                        if (!locked_r[2]) begin
                            step_valid <= 1'b1;
                            step_obj   <= 2'd2;
                            step_val   <= {1'b0, socket_val};
                        end
                        busy <= 1'b0;
                        done <= 1'b1;
                    end
                end
            end
        end
    end

endmodule
