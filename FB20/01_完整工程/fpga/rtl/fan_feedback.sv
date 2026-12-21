// ============================================================================
// 答辩导读：风扇测速与故障保护模块，根据转速反馈决定 PWM 是否允许送到执行器。
// 测量链路：tach_in 双触发同步 -> 数字滤波 -> 最小沿间隔限制 -> 固定窗口脉冲计数 -> RPM 查表换算。
// 状态定义：OFF 表示未请求运行，STARTING 等待起转，RUNNING 持续测速，FAULT 锁存故障并禁止驱动。
// 起转判据：连续两个有效反馈沿才确认 RUNNING，避免单个干扰脉冲被误认为风扇已经转动。
// 故障安全：启动超时或运行中反馈丢失立即撤销 drive_permitted；必须先撤销运行请求才能清除故障。
// 实现取舍：综合时生成 RPM ROM，除法不进入实时保护路径，兼顾显示精度与故障切断速度。
// 验证入口：tb_fan_feedback 覆盖正常起转、转速换算、启动失败、堵转和故障恢复。
// ============================================================================
`timescale 1ns/1ps
`include "device_feedback.svh"

// 用于 PWM 为零时停止驱动的电机测速反馈。
// 连续两个有效测速沿才确认起转；故障后禁止驱动，需先发停机命令解除故障。
module fan_feedback #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer PULSES_PER_REV = 2,
    parameter integer FILTER_US = 100,
    parameter integer MIN_PERIOD_US = 1_000,
    parameter integer START_TIMEOUT_MS = 1_500,
    parameter integer STALL_TIMEOUT_MS = 750,
    parameter integer SAMPLE_MS = 500
) (
    input  wire clk, rst,
    input  wire run_requested, tach_in,
    output wire drive_permitted,
    output reg [2:0] status,
    output reg [3:0] reason,
    output reg value_valid,
    output wire [15:0] value, // 每分钟转数，单位为 RPM。
    (* MARK_DEBUG = "TRUE" *) output reg fault_event
);
    localparam integer MS_CYCLES = (CLK_HZ + 999) / 1_000;
    localparam integer FILTER_CYCLES = int'((64'(CLK_HZ) * FILTER_US + 999_999) / 1_000_000);
    localparam integer MIN_PERIOD_CYCLES = int'((64'(CLK_HZ) * MIN_PERIOD_US + 999_999) / 1_000_000);
    localparam integer MS_W = $clog2(MS_CYCLES + 1);
    localparam integer FILTER_W = $clog2(FILTER_CYCLES + 1);
    localparam integer SPACING_W = $clog2(MIN_PERIOD_CYCLES + 1);
    localparam integer MAX_TIMEOUT = START_TIMEOUT_MS > STALL_TIMEOUT_MS ? START_TIMEOUT_MS : STALL_TIMEOUT_MS;
    localparam integer TIMEOUT_W = $clog2(MAX_TIMEOUT + 1);
    localparam integer SAMPLE_W = $clog2(SAMPLE_MS + 1);
    localparam integer RPM_DENOMINATOR = SAMPLE_MS * PULSES_PER_REV;
    localparam integer PULSE_MAX = (SAMPLE_MS * 1000 + MIN_PERIOD_US - 1) / MIN_PERIOD_US + 1;
    localparam integer PULSE_W = $clog2(PULSE_MAX + 1);

    (* ASYNC_REG = "TRUE" *) reg [1:0] tach_sync;
    reg tach_filtered, saw_first_edge;
    reg [FILTER_W-1:0] filter_count;
    reg [SPACING_W-1:0] edge_holdoff;
    reg [MS_W-1:0] ms_div;
    reg [TIMEOUT_W-1:0] elapsed_ms;
    reg [SAMPLE_W-1:0] sample_ms;
    reg [PULSE_W-1:0] pulse_count;
    wire ms_tick = ms_div == MS_W'(MS_CYCLES - 1);
    wire filter_commit = tach_sync[1] != tach_filtered &&
                         filter_count == FILTER_W'(FILTER_CYCLES - 1);
    wire edge_accepted = filter_commit && !tach_sync[1] && edge_holdoff == 0;
    wire continuing = status == `FB_STARTING || status == `FB_RUNNING;
    wire [PULSE_W-1:0] counted = edge_accepted && pulse_count != PULSE_W'(PULSE_MAX) ?
                                 pulse_count + 1'b1 : pulse_count;
    wire sample_done = continuing && ms_tick && sample_ms == SAMPLE_W'(SAMPLE_MS - 1);
    // 综合时生成测速换算 ROM，处理每个脉冲对应转速并非整数的情况。
    // 除法和显示换算不进入驱动保护路径，避免增加故障切断延时。
    (* rom_style = "block" *) reg [15:0] rpm_table [0:PULSE_MAX];
    reg [15:0] sampled_rpm;
    initial begin
        for (integer i = 0; i <= PULSE_MAX; i = i + 1) begin
            integer rpm_entry;
            rpm_entry = (i * 60_000 + RPM_DENOMINATOR / 2) / RPM_DENOMINATOR;
            rpm_table[i] = rpm_entry > 65_535 ? 16'hFFFF : 16'(rpm_entry);
        end
    end

    assign drive_permitted = !rst && run_requested && status != `FB_FAULT;
    assign value = value_valid ? sampled_rpm : 16'd0;

    always @(posedge clk)
        if (sample_done) sampled_rpm <= rpm_table[counted];

    always @(posedge clk) begin
        if (rst) begin
            tach_sync <= 2'b11;
            tach_filtered <= 1;
            filter_count <= 0;
            edge_holdoff <= 0;
        end else begin
            tach_sync <= {tach_sync[0], tach_in};
            if (tach_sync[1] == tach_filtered) filter_count <= 0;
            else if (filter_commit) begin
                tach_filtered <= tach_sync[1];
                filter_count <= 0;
            end else filter_count <= filter_count + 1'b1;

            if (edge_accepted) edge_holdoff <= SPACING_W'(MIN_PERIOD_CYCLES - 1);
            else if (edge_holdoff != 0) edge_holdoff <= edge_holdoff - 1'b1;
        end
    end

    // 保护与测速状态独立于此处的滤波过程：只有 edge_accepted 才能刷新运行计时。
    // run_requested 撤销后所有状态回到 OFF，这既是正常停机路径，也是故障人工复位条件。
    always @(posedge clk) begin
        if (rst || !run_requested) begin
            status <= `FB_OFF;
            reason <= `FB_REASON_NONE;
            fault_event <= 0;
            ms_div <= 0;
            elapsed_ms <= 0;
            sample_ms <= 0;
            pulse_count <= 0;
            saw_first_edge <= 0;
            value_valid <= 0;
        end else begin
            fault_event <= 0;
            if (status == `FB_OFF) status <= `FB_STARTING;
            if (continuing) begin
                ms_div <= ms_tick ? '0 : ms_div + 1'b1;
                pulse_count <= counted;
                if (ms_tick) begin
                    if (sample_done) begin
                        sample_ms <= 0;
                        pulse_count <= 0;
                        value_valid <= status == `FB_RUNNING && counted != 0;
                    end else sample_ms <= sample_ms + 1'b1;
                end

                if (edge_accepted && (status == `FB_RUNNING || saw_first_edge)) begin
                    status <= `FB_RUNNING;
                    elapsed_ms <= 0;
                end else if (ms_tick) begin
                    if ((status == `FB_STARTING && elapsed_ms == TIMEOUT_W'(START_TIMEOUT_MS - 1)) ||
                        (status == `FB_RUNNING && elapsed_ms == TIMEOUT_W'(STALL_TIMEOUT_MS - 1))) begin
                        status <= `FB_FAULT;
                        reason <= status == `FB_STARTING ? `FB_NO_START : `FB_LOST_MOTION;
                        value_valid <= 0;
                        fault_event <= 1;
                    end else elapsed_ms <= elapsed_ms + 1'b1;
                end
                if (edge_accepted) saw_first_edge <= 1;
            end
        end
    end
endmodule
