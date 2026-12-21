`timescale 1ns / 1ps
// EEPROM 场景参数存储：AT24C64，A/B 双副本 + CRC16 + 写后回读
// 记录布局（32 字节，见 interface.md §7）：
//   0x00 magic 'V','P'；0x02 version=0x01/0x02/0x03；0x03 sequence；0x04 current_scene；0x05 mute
//   0x08/0x0C/0x10 起各场景 4B：灯/风扇/插座/保留
//   0x14 CRC16-CCITT（v1 覆盖 0x00~0x13；v2 覆盖 0x00~0x13 + 0x16~0x19，高字节在前）
//   0x16 定时使能；0x17 小时；0x18 分钟；0x19 目标场景；0x1A 秒；0x1B~0x1F 保留
// 启动：上电 10ms 后自动读 A/B，选 CRC 正确且 sequence 较新的一份；两份都坏则用默认参数并写首份记录
// v1 记录加载后定时配置取默认值（使能=1、22:00、睡眠）；下一次保存升级为 v2
// 保存：写非当前副本 -> 等 10ms -> 回读校验；失败保留旧副本并置 save_error
module eeprom_store #(
    parameter integer CLK_HZ   = 50_000_000,
    parameter [6:0]   DEV_ADDR = 7'h50,
    parameter [15:0]  ADDR_A   = 16'h0000,
    parameter [15:0]  ADDR_B   = 16'h0020
)(
    input  wire        clk,
    input  wire        rst_n,

    output reg         load_done,
    output reg         load_error,      // 两份都无效（已使用默认参数）
    output reg  [1:0]  current_scene,
    output reg         mute_out,
    output reg         wake_out,        // 唤醒增强模式（全局设置，掉电保存）
    output reg         voice_mode_out,  // 1=降噪 0=灵敏（全局设置，掉电保存）
    output reg         rtc_enable_out,  // 定时任务使能（M9-RTC）
    output reg  [7:0]  rtc_hour_out,    // 定时小时，二进制 0~23
    output reg  [7:0]  rtc_min_out,     // 定时分钟，二进制 0~59
    output reg  [7:0]  rtc_sec_out,     // 定时秒，二进制 0~59（v3）
    output reg  [1:0]  rtc_scene_out,   // 定时目标场景 0~2
    output reg  [1:0]  scene0_light,
    output reg  [1:0]  scene0_fan,
    output reg  [1:0]  scene1_light,
    output reg  [1:0]  scene1_fan,
    output reg  [1:0]  scene2_light,
    output reg  [1:0]  scene2_fan,

    input  wire        save_req,
    input  wire [1:0]  save_scene,
    input  wire        save_mute,
    input  wire        save_wake,
    input  wire        save_voice_mode,
    input  wire        save_rtc_valid,  // 定时字段有效；未连接/0 时写默认值
    input  wire        save_rtc_enable,
    input  wire [7:0]  save_rtc_hour,
    input  wire [7:0]  save_rtc_min,
    input  wire [7:0]  save_rtc_sec,
    input  wire [1:0]  save_rtc_scene,
    input  wire [1:0]  save_s0_light,
    input  wire [1:0]  save_s0_fan,
    input  wire [1:0]  save_s1_light,
    input  wire [1:0]  save_s1_fan,
    input  wire [1:0]  save_s2_light,
    input  wire [1:0]  save_s2_fan,
    output reg         save_busy,
    output reg         save_done,
    output reg         save_error,

    // I2C 主机客户端接口
    output reg         i2c_req,
    output reg  [6:0]  i2c_dev,
    output reg         i2c_rd,
    output reg  [15:0] i2c_addr,
    output reg  [1:0]  i2c_addr_bytes,
    output reg  [5:0]  i2c_len,
    output reg         i2c_wr_en,
    output reg  [4:0]  i2c_wr_addr,
    output reg  [7:0]  i2c_wr_data,
    output reg  [4:0]  i2c_rd_addr,
    input  wire [7:0]  i2c_rd_data,
    input  wire        i2c_done,
    input  wire        i2c_ack_error
);

    localparam S_PWR        = 5'd0;
    localparam S_IDLE       = 5'd1;
    localparam S_RD_A_REQ   = 5'd2;
    localparam S_RD_A_WAIT  = 5'd3;
    localparam S_RD_A_COPY  = 5'd4;
    localparam S_RD_B_REQ   = 5'd5;
    localparam S_RD_B_WAIT  = 5'd6;
    localparam S_RD_B_COPY  = 5'd7;
    localparam S_CHOOSE     = 5'd8;
    localparam S_BLANK_BUILD= 5'd9;
    localparam S_BLANK_CRC  = 5'd10;
    localparam S_BLANK_LOAD = 5'd11;
    localparam S_BLANK_WREQ = 5'd12;
    localparam S_BLANK_WAIT = 5'd13;
    localparam S_BLANK_10MS = 5'd14;
    localparam S_BLANK_RREQ = 5'd15;
    localparam S_BLANK_RWAIT= 5'd16;
    localparam S_BLANK_COPY = 5'd17;
    localparam S_BLANK_VER  = 5'd18;
    localparam S_BLANK_DONE = 5'd19;
    localparam S_SAVE_BUILD = 5'd20;
    localparam S_SAVE_CRC   = 5'd21;
    localparam S_SAVE_LOAD  = 5'd22;
    localparam S_SAVE_WREQ  = 5'd23;
    localparam S_SAVE_WAIT  = 5'd24;
    localparam S_SAVE_10MS  = 5'd25;
    localparam S_SAVE_RREQ  = 5'd26;
    localparam S_SAVE_RWAIT = 5'd27;
    localparam S_SAVE_COPY  = 5'd28;
    localparam S_SAVE_VER   = 5'd29;
    localparam S_SAVE_DONE  = 5'd30;

    reg [4:0]  state;
    reg [7:0]  buf_a [0:31];
    reg [7:0]  buf_b [0:31];
    reg [7:0]  buf_v [0:31];
    reg [7:0]  rec   [0:31];
    reg [4:0]  copy_idx;
    reg [7:0]  seq_cur;
    reg        active_sel;      // 0=A, 1=B
    reg [31:0] wait_cnt;
    reg [15:0] crc_tmp;
    reg [15:0] ca;
    reg [15:0] cb;
    reg [15:0] cv;
    reg [15:0] ca2;
    reg [15:0] cb2;
    reg [15:0] cv2;
    reg [15:0] ca3;
    reg [15:0] cb3;
    reg [15:0] cv3;
    reg [15:0] crc_out;
    reg        blank_mode;
    reg [15:0] target_addr;

    integer n;

    localparam integer MS10_CYC = CLK_HZ / 100;   // 10ms 对应的时钟数

    // M9-RTC v2 定时配置默认值（使能=1、22:00、睡眠）
    localparam [7:0] VER_V1        = 8'h01;
    localparam [7:0] VER_V2        = 8'h02;
    localparam [7:0] VER_V3        = 8'h03;
    localparam [7:0] DEF_RTC_EN    = 8'd1;
    localparam [7:0] DEF_RTC_HOUR  = 8'd22;
    localparam [7:0] DEF_RTC_MIN   = 8'd0;
    localparam [1:0] DEF_RTC_SCENE = 2'd1;

    // 保存输入为未连接（Z）时使用默认定时配置，避免 X 进入记录
    wire       save_rtc_use = (save_rtc_valid === 1'b1);
    wire [7:0] save_rtc_en_s = save_rtc_use ? ((save_rtc_enable === 1'b1) ? 8'd1 : 8'd0)
                                            : DEF_RTC_EN;
    wire [7:0] save_rtc_h_s  = (save_rtc_use && (save_rtc_hour <= 8'd23))
                                            ? save_rtc_hour : DEF_RTC_HOUR;
    wire [7:0] save_rtc_m_s  = (save_rtc_use && (save_rtc_min  <= 8'd59))
                                            ? save_rtc_min  : DEF_RTC_MIN;
    wire [7:0] save_rtc_sec_s = (save_rtc_use && (save_rtc_sec  <= 8'd59))
                                            ? save_rtc_sec  : 8'd0;
    wire [1:0] save_rtc_s_s  = (save_rtc_use && (save_rtc_scene <= 2'd2))
                                            ? save_rtc_scene : DEF_RTC_SCENE;

    function [15:0] crc16_byte;
        input [15:0] c;
        input [7:0]  d;
        integer b;
        reg [15:0] x;
        begin
            x = c ^ {d, 8'h00};
            for (b = 0; b < 8; b = b + 1) begin
                if (x[15]) begin
                    x = (x << 1) ^ 16'h1021;
                end else begin
                    x = x << 1;
                end
            end
            crc16_byte = x;
        end
    endfunction

    // 组合 CRC：v1 覆盖 0x00~0x13；v2 追加 0x16~0x19；v3 再追加 0x1A（秒）
    always @(*) begin
        ca = 16'hFFFF;
        for (n = 0; n < 20; n = n + 1) begin
            ca = crc16_byte(ca, buf_a[n]);
        end
        ca2 = ca;
        for (n = 22; n < 26; n = n + 1) begin
            ca2 = crc16_byte(ca2, buf_a[n]);
        end
        ca3 = ca2;
        ca3 = crc16_byte(ca3, buf_a[26]);

        cb = 16'hFFFF;
        for (n = 0; n < 20; n = n + 1) begin
            cb = crc16_byte(cb, buf_b[n]);
        end
        cb2 = cb;
        for (n = 22; n < 26; n = n + 1) begin
            cb2 = crc16_byte(cb2, buf_b[n]);
        end
        cb3 = cb2;
        cb3 = crc16_byte(cb3, buf_b[26]);

        cv = 16'hFFFF;
        for (n = 0; n < 20; n = n + 1) begin
            cv = crc16_byte(cv, buf_v[n]);
        end
        cv2 = cv;
        for (n = 22; n < 26; n = n + 1) begin
            cv2 = crc16_byte(cv2, buf_v[n]);
        end
        cv3 = cv2;
        cv3 = crc16_byte(cv3, buf_v[26]);
    end

    wire [7:0] a_ver = buf_a[2];
    wire [7:0] b_ver = buf_b[2];
    wire a_v1 = (a_ver == VER_V1);
    wire a_v2 = (a_ver == VER_V2);
    wire a_v3 = (a_ver == VER_V3);
    wire b_v1 = (b_ver == VER_V1);
    wire b_v2 = (b_ver == VER_V2);
    wire b_v3 = (b_ver == VER_V3);

    wire a_crc_ok = (a_v1 && (ca  == {buf_a[20], buf_a[21]})) ||
                    (a_v2 && (ca2 == {buf_a[20], buf_a[21]})) ||
                    (a_v3 && (ca3 == {buf_a[20], buf_a[21]}));
    wire b_crc_ok = (b_v1 && (cb  == {buf_b[20], buf_b[21]})) ||
                    (b_v2 && (cb2 == {buf_b[20], buf_b[21]})) ||
                    (b_v3 && (cb3 == {buf_b[20], buf_b[21]}));

    // v2/v3 定时字段非法时整份副本无效；v1 无定时字段，加载时取默认值
    wire a_rtc_ok = !(a_v2 || a_v3) ||
                    ((buf_a[22] <= 8'd1) && (buf_a[23] <= 8'd23) &&
                     (buf_a[24] <= 8'd59) && (buf_a[25] <= 8'd2) &&
                     (!a_v3 || (buf_a[26] <= 8'd59)));
    wire b_rtc_ok = !(b_v2 || b_v3) ||
                    ((buf_b[22] <= 8'd1) && (buf_b[23] <= 8'd23) &&
                     (buf_b[24] <= 8'd59) && (buf_b[25] <= 8'd2) &&
                     (!b_v3 || (buf_b[26] <= 8'd59)));

    wire a_ok = (buf_a[0] == 8'h56) && (buf_a[1] == 8'h50) &&
                (a_v1 || a_v2 || a_v3) && a_crc_ok && a_rtc_ok &&
                (buf_a[4] <= 2'd2) && (buf_a[8] <= 2'd2) && (buf_a[9] <= 2'd2) &&
                (buf_a[12] <= 2'd2) && (buf_a[13] <= 2'd2) &&
                (buf_a[16] <= 2'd2) && (buf_a[17] <= 2'd2);
    wire b_ok = (buf_b[0] == 8'h56) && (buf_b[1] == 8'h50) &&
                (b_v1 || b_v2 || b_v3) && b_crc_ok && b_rtc_ok &&
                (buf_b[4] <= 2'd2) && (buf_b[8] <= 2'd2) && (buf_b[9] <= 2'd2) &&
                (buf_b[12] <= 2'd2) && (buf_b[13] <= 2'd2) &&
                (buf_b[16] <= 2'd2) && (buf_b[17] <= 2'd2);

    // 选中副本的定时配置：v1 用默认值，v2 秒取 0，v3 用记录字段
    wire [7:0] a_rtc_en = (a_v2 || a_v3) ? buf_a[22] : DEF_RTC_EN;
    wire [7:0] a_rtc_hr = (a_v2 || a_v3) ? buf_a[23] : DEF_RTC_HOUR;
    wire [7:0] a_rtc_mi = (a_v2 || a_v3) ? buf_a[24] : DEF_RTC_MIN;
    wire [7:0] a_rtc_se = a_v3 ? buf_a[26] : 8'd0;
    wire [1:0] a_rtc_sc = (a_v2 || a_v3) ? buf_a[25][1:0] : DEF_RTC_SCENE;
    wire [7:0] b_rtc_en = (b_v2 || b_v3) ? buf_b[22] : DEF_RTC_EN;
    wire [7:0] b_rtc_hr = (b_v2 || b_v3) ? buf_b[23] : DEF_RTC_HOUR;
    wire [7:0] b_rtc_mi = (b_v2 || b_v3) ? buf_b[24] : DEF_RTC_MIN;
    wire [7:0] b_rtc_se = b_v3 ? buf_b[26] : 8'd0;
    wire [1:0] b_rtc_sc = (b_v2 || b_v3) ? buf_b[25][1:0] : DEF_RTC_SCENE;

    wire [7:0] seq_diff = buf_a[3] - buf_b[3];
    wire a_newer = (seq_diff != 8'd0) && !seq_diff[7];

    // 记录字段填充（save/blank 共用）
    always @(posedge clk) begin
        if ((state == S_SAVE_BUILD) || (state == S_BLANK_BUILD)) begin
            rec[0]  <= 8'h56;
            rec[1]  <= 8'h50;
            rec[2]  <= VER_V3;
            rec[3]  <= seq_cur + 8'd1;
            rec[4]  <= (blank_mode ? 2'd0 : save_scene);
            rec[5]  <= (blank_mode ? 1'b0 : save_mute);
            rec[6]  <= (blank_mode ? 1'b0 : save_wake);
            // rec[7] 用标记值保存 voice_mode：0xA5=降噪(1)，0x5A=灵敏(0)；
            // 旧记录该字节为 0x00，按默认降噪处理，避免升级后误切灵敏模态
            rec[7]  <= (save_voice_mode ? 8'hA5 : 8'h5A);
            rec[8]  <= (blank_mode ? 2'd1 : save_s0_light);
            rec[9]  <= (blank_mode ? 2'd1 : save_s0_fan);
            rec[10] <= 8'h00;
            rec[11] <= 8'h00;
            rec[12] <= (blank_mode ? 2'd0 : save_s1_light);
            rec[13] <= (blank_mode ? 2'd1 : save_s1_fan);
            rec[14] <= 8'h00;
            rec[15] <= 8'h00;
            rec[16] <= (blank_mode ? 2'd0 : save_s2_light);
            rec[17] <= (blank_mode ? 2'd0 : save_s2_fan);
            rec[18] <= 8'h00;
            rec[19] <= 8'h00;
            // rec[20]/rec[21] 为 CRC，只由后续 CRC 状态写入，避免多驱动
            rec[22] <= blank_mode ? DEF_RTC_EN : save_rtc_en_s;
            rec[23] <= blank_mode ? DEF_RTC_HOUR : save_rtc_h_s;
            rec[24] <= blank_mode ? DEF_RTC_MIN : save_rtc_m_s;
            rec[25] <= blank_mode ? {6'd0, DEF_RTC_SCENE} : {6'd0, save_rtc_s_s};
            rec[26] <= blank_mode ? 8'd0 : save_rtc_sec_s;
            rec[27] <= 8'h00;
            rec[28] <= 8'h00;
            rec[29] <= 8'h00;
            rec[30] <= 8'h00;
            rec[31] <= 8'h00;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_PWR;
            wait_cnt     <= 16'd0;
            load_done    <= 1'b0;
            load_error   <= 1'b0;
            current_scene<= 2'd0;
            mute_out     <= 1'b0;
            wake_out     <= 1'b0;
            voice_mode_out <= 1'b1;   // 默认降噪
            rtc_enable_out <= 1'b1;   // 默认定时使能
            rtc_hour_out   <= 8'd22;
            rtc_min_out    <= 8'd0;
            rtc_sec_out    <= 8'd0;
            rtc_scene_out  <= 2'd1;   // 默认睡眠
            scene0_light <= 2'd1;
            scene0_fan   <= 2'd1;
            scene1_light <= 2'd0;
            scene1_fan   <= 2'd1;
            scene2_light <= 2'd0;
            scene2_fan   <= 2'd0;
            save_busy    <= 1'b0;
            save_done    <= 1'b0;
            save_error   <= 1'b0;
            i2c_req      <= 1'b0;
            i2c_dev      <= DEV_ADDR;
            i2c_rd       <= 1'b0;
            i2c_addr     <= 16'd0;
            i2c_addr_bytes<= 2'd2;
            i2c_len      <= 6'd32;
            i2c_wr_en    <= 1'b0;
            i2c_wr_addr  <= 5'd0;
            i2c_wr_data  <= 8'd0;
            i2c_rd_addr  <= 5'd0;
            copy_idx     <= 5'd0;
            seq_cur      <= 8'd0;
            active_sel   <= 1'b0;
            crc_tmp      <= 16'hFFFF;
            blank_mode   <= 1'b0;
            target_addr  <= ADDR_A;
        end else begin
            i2c_req   <= 1'b0;
            i2c_wr_en <= 1'b0;

            case (state)
                S_PWR: begin
                    // 10ms 上电等待
                    if (wait_cnt >= (CLK_HZ / 100)) begin
                        wait_cnt <= 32'd0;
                        state    <= S_RD_A_REQ;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                S_IDLE: begin
                    save_busy <= 1'b0;
                    if (save_req) begin
                        save_busy <= 1'b1;
                        save_error<= 1'b0;
                        save_done <= 1'b0;
                        blank_mode<= 1'b0;
                        state     <= S_SAVE_BUILD;
                    end
                end

                S_RD_A_REQ: begin
                    i2c_dev       <= DEV_ADDR;
                    i2c_rd        <= 1'b1;
                    i2c_addr      <= ADDR_A;
                    i2c_addr_bytes<= 2'd2;    // 2 字节地址
                    i2c_len       <= 6'd32;
                    i2c_rd_addr   <= 5'd0;
                    i2c_req       <= 1'b1;
                    state         <= S_RD_A_WAIT;
                end

                S_RD_A_WAIT: begin
                    if (i2c_done) begin
                        copy_idx <= 5'd0;
                        state    <= S_RD_A_COPY;
                    end
                end

                S_RD_A_COPY: begin
                    i2c_rd_addr <= (copy_idx >= 5'd31) ? 5'd0 : (copy_idx + 5'd1);
                    buf_a[copy_idx] <= i2c_rd_data;
                    if (copy_idx >= 5'd31) begin
                        state <= S_RD_B_REQ;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_RD_B_REQ: begin
                    i2c_dev       <= DEV_ADDR;
                    i2c_rd        <= 1'b1;
                    i2c_addr      <= ADDR_B;
                    i2c_addr_bytes<= 2'd2;
                    i2c_len       <= 6'd32;
                    i2c_rd_addr   <= 5'd0;
                    i2c_req       <= 1'b1;
                    state         <= S_RD_B_WAIT;
                end

                S_RD_B_WAIT: begin
                    if (i2c_done) begin
                        copy_idx <= 5'd0;
                        state    <= S_RD_B_COPY;
                    end
                end

                S_RD_B_COPY: begin
                    i2c_rd_addr <= (copy_idx >= 5'd31) ? 5'd0 : (copy_idx + 5'd1);
                    buf_b[copy_idx] <= i2c_rd_data;
                    if (copy_idx >= 5'd31) begin
                        state <= S_CHOOSE;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_CHOOSE: begin
                    if (a_ok && b_ok) begin
                        if (a_newer) begin
                            current_scene <= buf_a[4];
                            mute_out      <= buf_a[5];
                            wake_out      <= buf_a[6];
                            voice_mode_out<= (buf_a[7] == 8'h5A) ? 1'b0 : 1'b1;
                            rtc_enable_out<= a_rtc_en[0];
                            rtc_hour_out  <= a_rtc_hr;
                            rtc_min_out   <= a_rtc_mi;
                            rtc_sec_out   <= a_rtc_se;
                            rtc_scene_out <= a_rtc_sc;
                            scene0_light  <= buf_a[8];
                            scene0_fan    <= buf_a[9];
                            scene1_light  <= buf_a[12];
                            scene1_fan    <= buf_a[13];
                            scene2_light  <= buf_a[16];
                            scene2_fan    <= buf_a[17];
                            active_sel    <= 1'b0;
                            seq_cur       <= buf_a[3];
                        end else begin
                            current_scene <= buf_b[4];
                            mute_out      <= buf_b[5];
                            wake_out      <= buf_b[6];
                            voice_mode_out<= (buf_b[7] == 8'h5A) ? 1'b0 : 1'b1;
                            rtc_enable_out<= b_rtc_en[0];
                            rtc_hour_out  <= b_rtc_hr;
                            rtc_min_out   <= b_rtc_mi;
                            rtc_sec_out   <= b_rtc_se;
                            rtc_scene_out <= b_rtc_sc;
                            scene0_light  <= buf_b[8];
                            scene0_fan    <= buf_b[9];
                            scene1_light  <= buf_b[12];
                            scene1_fan    <= buf_b[13];
                            scene2_light  <= buf_b[16];
                            scene2_fan    <= buf_b[17];
                            active_sel    <= 1'b1;
                            seq_cur       <= buf_b[3];
                        end
                        load_error <= 1'b0;
                        load_done  <= 1'b1;
                        state      <= S_IDLE;
                    end else if (a_ok) begin
                        current_scene <= buf_a[4];
                        mute_out      <= buf_a[5];
                        wake_out      <= buf_a[6];
                        voice_mode_out<= (buf_a[7] == 8'h5A) ? 1'b0 : 1'b1;
                        rtc_enable_out<= a_rtc_en[0];
                        rtc_hour_out  <= a_rtc_hr;
                        rtc_min_out   <= a_rtc_mi;
                        rtc_sec_out   <= a_rtc_se;
                        rtc_scene_out <= a_rtc_sc;
                        scene0_light  <= buf_a[8];
                        scene0_fan    <= buf_a[9];
                        scene1_light  <= buf_a[12];
                        scene1_fan    <= buf_a[13];
                        scene2_light  <= buf_a[16];
                        scene2_fan    <= buf_a[17];
                        active_sel    <= 1'b0;
                        seq_cur       <= buf_a[3];
                        load_error    <= 1'b0;
                        load_done     <= 1'b1;
                        state         <= S_IDLE;
                    end else if (b_ok) begin
                        current_scene <= buf_b[4];
                        mute_out      <= buf_b[5];
                        wake_out      <= buf_b[6];
                        voice_mode_out<= (buf_b[7] == 8'h5A) ? 1'b0 : 1'b1;
                        rtc_enable_out<= b_rtc_en[0];
                        rtc_hour_out  <= b_rtc_hr;
                        rtc_min_out   <= b_rtc_mi;
                        rtc_sec_out   <= b_rtc_se;
                        rtc_scene_out <= b_rtc_sc;
                        scene0_light  <= buf_b[8];
                        scene0_fan    <= buf_b[9];
                        scene1_light  <= buf_b[12];
                        scene1_fan    <= buf_b[13];
                        scene2_light  <= buf_b[16];
                        scene2_fan    <= buf_b[17];
                        active_sel    <= 1'b1;
                        seq_cur       <= buf_b[3];
                        load_error    <= 1'b0;
                        load_done     <= 1'b1;
                        state         <= S_IDLE;
                    end else begin
                        // 空白/双副本损坏：默认参数 + 生成首份记录
                        current_scene <= 2'd0;
                        mute_out      <= 1'b0;
                        wake_out      <= 1'b0;
                        voice_mode_out<= 1'b1;
                        rtc_enable_out<= 1'b1;
                        rtc_hour_out  <= 8'd22;
                        rtc_min_out   <= 8'd0;
                        rtc_sec_out   <= 8'd0;
                        rtc_scene_out <= 2'd1;
                        scene0_light  <= 2'd1;
                        scene0_fan    <= 2'd1;
                        scene1_light  <= 2'd0;
                        scene1_fan    <= 2'd1;
                        scene2_light  <= 2'd0;
                        scene2_fan    <= 2'd0;
                        load_error    <= 1'b1;
                        blank_mode    <= 1'b1;
                        seq_cur       <= 8'd0;
                        active_sel    <= 1'b0;
                        state         <= S_BLANK_BUILD;
                    end
                end

                S_BLANK_BUILD: begin
                    // rec 在独立 always 中填充（用 blank_mode 选择默认值）
                    state <= S_BLANK_CRC;
                end

                S_BLANK_CRC: begin
                    crc_tmp = 16'hFFFF;
                    for (n = 0; n < 20; n = n + 1) begin
                        crc_tmp = crc16_byte(crc_tmp, rec[n]);
                    end
                    // v3 CRC 追加定时字段 0x16~0x1A
                    for (n = 22; n < 27; n = n + 1) begin
                        crc_tmp = crc16_byte(crc_tmp, rec[n]);
                    end
                    rec[20] <= crc_tmp[15:8];
                    rec[21] <= crc_tmp[7:0];
                    copy_idx <= 5'd0;
                    state    <= S_BLANK_LOAD;
                end

                S_BLANK_LOAD: begin
                    i2c_wr_en   <= 1'b1;
                    i2c_wr_addr <= copy_idx;
                    i2c_wr_data <= rec[copy_idx];
                    if (copy_idx >= 5'd31) begin
                        state <= S_BLANK_WREQ;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_BLANK_WREQ: begin
                    i2c_dev       <= DEV_ADDR;
                    i2c_rd        <= 1'b0;
                    i2c_addr      <= ADDR_A;
                    i2c_addr_bytes<= 2'd2;
                    i2c_len       <= 6'd32;
                    i2c_req       <= 1'b1;
                    state         <= S_BLANK_WAIT;
                end

                S_BLANK_WAIT: begin
                    if (i2c_done) begin
                        if (i2c_ack_error) begin
                            load_done <= 1'b1;
                            state     <= S_IDLE;
                        end else begin
                            wait_cnt <= 32'd0;
                            state    <= S_BLANK_10MS;
                        end
                    end
                end

                S_BLANK_10MS: begin
                    if (wait_cnt >= MS10_CYC) begin   // 10ms
                        wait_cnt <= 32'd0;
                        state    <= S_BLANK_RREQ;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                S_BLANK_RREQ: begin
                    i2c_dev       <= DEV_ADDR;
                    i2c_rd        <= 1'b1;
                    i2c_addr      <= ADDR_A;
                    i2c_addr_bytes<= 2'd2;
                    i2c_len       <= 6'd32;
                    i2c_rd_addr   <= 5'd0;
                    i2c_req       <= 1'b1;
                    state         <= S_BLANK_RWAIT;
                end

                S_BLANK_RWAIT: begin
                    if (i2c_done) begin
                        copy_idx <= 5'd0;
                        state    <= S_BLANK_COPY;
                    end
                end

                S_BLANK_COPY: begin
                    i2c_rd_addr <= (copy_idx >= 5'd31) ? 5'd0 : (copy_idx + 5'd1);
                    buf_v[copy_idx] <= i2c_rd_data;
                    if (copy_idx >= 5'd31) begin
                        state <= S_BLANK_VER;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_BLANK_VER: begin
                    load_done <= 1'b1;
                    active_sel<= 1'b0;
                    seq_cur   <= 8'd1;
                    state     <= S_IDLE;
                end

                S_SAVE_BUILD: begin
                    state <= S_SAVE_CRC;
                end

                S_SAVE_CRC: begin
                    crc_tmp = 16'hFFFF;
                    for (n = 0; n < 20; n = n + 1) begin
                        crc_tmp = crc16_byte(crc_tmp, rec[n]);
                    end
                    // v3 CRC 追加定时字段 0x16~0x1A
                    for (n = 22; n < 27; n = n + 1) begin
                        crc_tmp = crc16_byte(crc_tmp, rec[n]);
                    end
                    rec[20] <= crc_tmp[15:8];
                    rec[21] <= crc_tmp[7:0];
                    copy_idx <= 5'd0;
                    state    <= S_SAVE_LOAD;
                end

                S_SAVE_LOAD: begin
                    i2c_wr_en   <= 1'b1;
                    i2c_wr_addr <= copy_idx;
                    i2c_wr_data <= rec[copy_idx];
                    if (copy_idx >= 5'd31) begin
                        target_addr <= active_sel ? ADDR_A : ADDR_B;
                        state       <= S_SAVE_WREQ;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_SAVE_WREQ: begin
                    i2c_dev       <= DEV_ADDR;
                    i2c_rd        <= 1'b0;
                    i2c_addr      <= target_addr;
                    i2c_addr_bytes<= 2'd2;
                    i2c_len       <= 6'd32;
                    i2c_req       <= 1'b1;
                    state         <= S_SAVE_WAIT;
                end

                S_SAVE_WAIT: begin
                    if (i2c_done) begin
                        if (i2c_ack_error) begin
                            save_error <= 1'b1;
                            save_busy  <= 1'b0;
                            state      <= S_IDLE;
                        end else begin
                            wait_cnt <= 32'd0;
                            state    <= S_SAVE_10MS;
                        end
                    end
                end

                S_SAVE_10MS: begin
                    if (wait_cnt >= MS10_CYC) begin   // 10ms
                        wait_cnt <= 32'd0;
                        state    <= S_SAVE_RREQ;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                S_SAVE_RREQ: begin
                    i2c_dev       <= DEV_ADDR;
                    i2c_rd        <= 1'b1;
                    i2c_addr      <= target_addr;
                    i2c_addr_bytes<= 2'd2;
                    i2c_len       <= 6'd32;
                    i2c_rd_addr   <= 5'd0;
                    i2c_req       <= 1'b1;
                    state         <= S_SAVE_RWAIT;
                end

                S_SAVE_RWAIT: begin
                    if (i2c_done) begin
                        copy_idx <= 5'd0;
                        state    <= S_SAVE_COPY;
                    end
                end

                S_SAVE_COPY: begin
                    i2c_rd_addr <= (copy_idx >= 5'd31) ? 5'd0 : (copy_idx + 5'd1);
                    buf_v[copy_idx] <= i2c_rd_data;
                    if (copy_idx >= 5'd31) begin
                        state <= S_SAVE_VER;
                    end else begin
                        copy_idx <= copy_idx + 5'd1;
                    end
                end

                S_SAVE_VER: begin
                    if ((buf_v[0] == 8'h56) && (buf_v[1] == 8'h50) &&
                        (((buf_v[2] == VER_V2) && (cv2 == {buf_v[20], buf_v[21]})) ||
                         ((buf_v[2] == VER_V3) && (cv3 == {buf_v[20], buf_v[21]})))) begin
                        current_scene <= rec[4];
                        mute_out      <= rec[5];
                        wake_out      <= rec[6];
                        voice_mode_out<= (rec[7] == 8'h5A) ? 1'b0 : 1'b1;
                        rtc_enable_out<= rec[22][0];
                        rtc_hour_out  <= rec[23];
                        rtc_min_out   <= rec[24];
                        rtc_sec_out   <= (rec[2] == VER_V3) ? rec[26] : 8'd0;
                        rtc_scene_out <= rec[25][1:0];
                        scene0_light  <= rec[8];
                        scene0_fan    <= rec[9];
                        scene1_light  <= rec[12];
                        scene1_fan    <= rec[13];
                        scene2_light  <= rec[16];
                        scene2_fan    <= rec[17];
                        seq_cur       <= rec[3];
                        active_sel    <= ~active_sel;
                        save_error    <= 1'b0;
                    end else begin
                        save_error <= 1'b1;
                    end
                    save_done <= 1'b1;
                    save_busy <= 1'b0;
                    state     <= S_IDLE;
                end

                S_SAVE_DONE: begin
                    save_busy <= 1'b0;
                    state     <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
