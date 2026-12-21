`timescale 1ns / 1ps
// M8 P3 消息/状态页（显示列表版）：按 m8_ui_plan.md §2.3 实现 P1~P9
// 版式要点：
//   P1 手动模式（v15）：64x64 单设备图标 + 右下 12x12 状态字，四页（灯/风扇/继电器/铃声）；
//   P2 结果卡（对勾+已执行+指令/状态）；P3 四栏确认+选中下划线；P4 32x32 倒计时+6 进度点；
//   P5 场景图标+场景名+进度条；P6 警告+正在复位；P7~P9 统一模板。
//   P10 唤醒待命页（SCR_WAKE）：32x32 鸽子 + 16x16「请吩咐」，由唤醒窗口电平驱动。
//   P11 保存提示页（SCR_SNAP，r17.17）：20x20 对勾 + 12x12「已存储 / 低置信度数据 / 已保存」。
//   r17.18：SCR_SETTINGS/SCR_CALTIME 改版（标题「定时任务」「系统时间」、16x16 时间三组两位、1px 分隔线）。
// 说明：12x12 ROM 仅 68 字，缺「语/默/倒/计/再/说/次」，
//       故 P2 标题用「已识别」、P4 标题用「静默」、P7~P9 主文案用 16x16 现成字模。
module ui_message_screen (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [4:0]  screen_id,
    input  wire [1:0]  manual_kind,
    input  wire [7:0]  last_voice_cmd,
    input  wire [1:0]  light_level,
    input  wire [1:0]  fan_level,
    input  wire        socket_on,
    input  wire        mute,
    input  wire [3:0]  silent_sec,
    input  wire [2:0]  confirm_sel,
    input  wire        confirm_kind,
    input  wire [1:0]  scene,
    input  wire [4:0]  scene_step,   // 场景进度 0..20（由 ui_ctrl 场景计时给出）

    // RTC 定时设置/倒计时页（M9-RTC）
    input  wire        rtc_settings_active,
    input  wire        rtc_edit_enable,
    input  wire [7:0]  rtc_edit_hour,
    input  wire [7:0]  rtc_edit_min,
    input  wire [7:0]  rtc_edit_sec,
    input  wire [1:0]  rtc_edit_scene,
    input  wire        rtc_cal_active,
    input  wire [7:0]  rtc_cal_hour,
    input  wire [7:0]  rtc_cal_min,
    input  wire [7:0]  rtc_cal_sec,
    input  wire        rtc_countdown_active,
    input  wire [3:0]  rtc_countdown_sec,
    input  wire [1:0]  rtc_countdown_scene,

    // 显示列表写口
    output reg         glyph_we,
    output reg  [6:0]  glyph_waddr,
    output reg  [23:0] glyph_wdata,
    output reg         rect_we,
    output reg  [4:0]  rect_waddr,
    output reg  [26:0] rect_wdata,
    output reg         refresh_req,

    // 引擎/显示握手
    input  wire        render_busy,
    input  wire        render_done,
    input  wire        display_busy
);

    localparam [4:0] SCR_VOICE    = 5'd1;
    localparam [4:0] SCR_MANUAL   = 5'd2;
    localparam [4:0] SCR_UNRECOG  = 5'd3;
    localparam [4:0] SCR_ABNORMAL = 5'd4;
    localparam [4:0] SCR_SILENT   = 5'd5;
    localparam [4:0] SCR_CONFIRM  = 5'd6;
    localparam [4:0] SCR_SCENE    = 5'd7;
    localparam [4:0] SCR_STORAGE  = 5'd8;
    localparam [4:0] SCR_CANCEL   = 5'd9;
    localparam [4:0] SCR_RTCERR   = 5'd10;
    localparam [4:0] SCR_SETTINGS = 5'd11;   // M9-RTC 定时设置
    localparam [4:0] SCR_COUNTDOWN= 5'd12;   // M9-RTC 倒计时
    localparam [4:0] SCR_CALTIME  = 5'd13;   // M9-RTC 校时
    localparam [4:0] SCR_MANUAL_LOCK = 5'd14; // 手动锁拒绝页（锁图标＋手动模式）
    localparam [4:0] SCR_WAKE     = 5'd15;   // 唤醒待命页（鸽子＋请吩咐，随唤醒窗口开合）
    localparam [4:0] SCR_SNAP     = 5'd16;   // r17.17 保存提示页（0 键，方案 B 左图右文）

    // ---------------- 12x12 小字编码（font_rom_12x12） ----------------
    localparam [6:0] C_SPACE   = 7'h00;
    localparam [6:0] C_0       = 7'h01;
    localparam [6:0] C_1       = 7'h02;
    localparam [6:0] C_2       = 7'h03;
    localparam [6:0] C_3       = 7'h04;
    localparam [6:0] C_4       = 7'h05;
    localparam [6:0] C_5       = 7'h06;
    localparam [6:0] C_6       = 7'h07;
    localparam [6:0] C_7       = 7'h08;
    localparam [6:0] C_8       = 7'h09;
    localparam [6:0] C_9       = 7'h0A;
    localparam [6:0] C_COLON   = 7'h0B;
    localparam [6:0] C_HASH    = 7'h0C;
    localparam [6:0] C_STAR    = 7'h0D;
    localparam [6:0] C_MINUS   = 7'h0E;
    localparam [6:0] C_A       = 7'h5B;
    localparam [6:0] C_B       = 7'h5C;

    localparam [6:0] C_PU      = 7'h10; // 普
    localparam [6:0] C_TONG    = 7'h11; // 通
    localparam [6:0] C_SHUI    = 7'h12; // 睡
    localparam [6:0] C_MIAN    = 7'h13; // 眠
    localparam [6:0] C_LI      = 7'h14; // 离
    localparam [6:0] C_JIA     = 7'h15; // 家
    localparam [6:0] C_DENG    = 7'h16; // 灯
    localparam [6:0] C_ZHONG   = 7'h17; // 中
    localparam [6:0] C_DANG    = 7'h18; // 档
    localparam [6:0] C_LIANG   = 7'h19; // 亮
    localparam [6:0] C_GUAN    = 7'h1A; // 关
    localparam [6:0] C_FENG    = 7'h1B; // 风
    localparam [6:0] C_SHAN    = 7'h1C; // 扇
    localparam [6:0] C_DI      = 7'h1D; // 低
    localparam [6:0] C_SU      = 7'h1E; // 速
    localparam [6:0] C_GAO     = 7'h1F; // 高
    localparam [6:0] C_DUAN    = 7'h20; // 断
    localparam [6:0] C_LING    = 7'h21; // 铃
    localparam [6:0] C_XIANG   = 7'h23; // 响
    localparam [6:0] C_JING    = 7'h24; // 静
    localparam [6:0] C_YIN     = 7'h25; // 音
    localparam [6:0] C_SHOU    = 7'h28; // 手
    localparam [6:0] C_DONG    = 7'h29; // 动
    localparam [6:0] C_MO      = 7'h2A; // 模
    localparam [6:0] C_SHI_M   = 7'h2B; // 式
    localparam [6:0] C_MO2     = 7'h5D; // 默（12x12 追加字模）
    localparam [6:0] C_LIAN    = 7'h2C; // 连
    localparam [6:0] C_ZHI     = 7'h2E; // 指
    localparam [6:0] C_LING2   = 7'h2F; // 令
    localparam [6:0] C_ZHUANG  = 7'h30; // 状
    localparam [6:0] C_TAI     = 7'h31; // 态
    localparam [6:0] C_QING    = 7'h32; // 请
    localparam [6:0] C_QUE     = 7'h33; // 确
    localparam [6:0] C_REN     = 7'h34; // 认
    localparam [6:0] C_DA      = 7'h35; // 打
    localparam [6:0] C_KAI     = 7'h36; // 开
    localparam [6:0] C_CHANG   = 7'h37; // 场
    localparam [6:0] C_JING2   = 7'h38; // 景
    localparam [6:0] C_ZHI2    = 7'h39; // 执
    localparam [6:0] C_XING    = 7'h3A; // 行
    localparam [6:0] C_WU      = 7'h3B; // 无
    localparam [6:0] C_FA      = 7'h3C; // 法
    localparam [6:0] C_SHI_R   = 7'h3D; // 识
    localparam [6:0] C_BIE     = 7'h3E; // 别
    localparam [6:0] C_CUN     = 7'h3F; // 存
    localparam [6:0] C_CHU     = 7'h40; // 储
    localparam [6:0] C_YI_D    = 7'h41; // 异
    localparam [6:0] C_CHANG2  = 7'h42; // 常
    localparam [6:0] C_YI      = 7'h43; // 已
    localparam [6:0] C_QU      = 7'h44; // 取
    localparam [6:0] C_XIAO    = 7'h45; // 消
    localparam [6:0] C_MIAO    = 7'h46; // 秒
    localparam [6:0] C_WAI     = 7'h47; // 外
    localparam [6:0] C_SHE     = 7'h48; // 设
    localparam [6:0] C_CHAO    = 7'h49; // 超
    localparam [6:0] C_SHI_T   = 7'h4A; // 时
    localparam [6:0] C_JIAN    = 7'h4B; // 间
    localparam [6:0] C_CHA     = 7'h4C; // 插
    localparam [6:0] C_ZUO     = 7'h4D; // 座
    localparam [6:0] C_QUAN    = 7'h4E; // 全
    localparam [6:0] C_BU      = 7'h4F; // 部
    localparam [6:0] C_ZHENG   = 7'h50; // 正
    localparam [6:0] C_ZAI     = 7'h51; // 在
    localparam [6:0] C_FU      = 7'h52; // 复
    localparam [6:0] C_WEI     = 7'h53; // 位
    // r17.17 保存提示页新增 12x12 字模（0x5E~0x63，SimSun 12px 栅格化）
    localparam [6:0] C_ZHI3    = 7'h5E; // 置
    localparam [6:0] C_XIN     = 7'h5F; // 信
    localparam [6:0] C_DU      = 7'h60; // 度
    localparam [6:0] C_SHU2    = 7'h61; // 数
    localparam [6:0] C_JU      = 7'h62; // 据
    localparam [6:0] C_BAO     = 7'h63; // 保
    // r17.18 RTC 页面改版新增 12x12 字模（0x64~0x68，SimSun 12px 行1..12）
    localparam [6:0] C_DING    = 7'h64; // 定
    localparam [6:0] C_REN2    = 7'h65; // 任
    localparam [6:0] C_WU2     = 7'h66; // 务
    localparam [6:0] C_XI      = 7'h67; // 系
    localparam [6:0] C_TONG2   = 7'h68; // 统

    // ---------------- 16x16 主字编码（font_rom_16x16） ----------------
    localparam [6:0] H_YI      = 7'h5A; // 已
    localparam [6:0] H_ZHI     = 7'h50; // 执
    localparam [6:0] H_XING    = 7'h51; // 行
    localparam [6:0] H_QING    = 7'h40; // 请
    localparam [6:0] H_ZAI2    = 7'h41; // 再
    localparam [6:0] H_SHUO    = 7'h42; // 说
    localparam [6:0] H_ONE     = 7'h2C; // 一
    localparam [6:0] H_CI      = 7'h43; // 次
    localparam [6:0] H_SHI_U   = 7'h56; // 使
    localparam [6:0] H_YONG    = 7'h57; // 用
    localparam [6:0] H_MO      = 7'h4A; // 默
    localparam [6:0] H_REN     = 7'h4D; // 认
    localparam [6:0] H_CAN     = 7'h58; // 参
    localparam [6:0] H_SHU     = 7'h59; // 数
    localparam [6:0] H_SHAO    = 7'h52; // 稍
    localparam [6:0] H_HOU     = 7'h53; // 候
    // r17.16 唤醒待命页新增（16x16 宋体点阵，与「请」同源栅格化）
    localparam [6:0] H_FEN     = 7'h64; // 吩
    localparam [6:0] H_FU      = 7'h65; // 咐

    // ---------------- 图标编码 ----------------
    localparam [6:0] I_BULB  = 7'd0;   // 20x20
    localparam [6:0] I_PLUG  = 7'd1;
    localparam [6:0] I_BELL  = 7'd2;
    localparam [6:0] I_MIC   = 7'd3;
    localparam [6:0] I_LOCK  = 7'd4;
    localparam [6:0] I_CHECK = 7'd5;
    localparam [6:0] I_ARROW = 7'd6;
    localparam [6:0] I_FAN   = 7'd7;

    localparam [6:0] L_WARN  = 7'd10;  // 32x32
    localparam [6:0] L_SCENE0= 7'd11;  // 32x32 普通/睡眠/离家
    localparam [6:0] L_DOVE  = 7'h38;  // 32x32 鸽子（唤醒待命页）

    // ---------------- 手动页 64x64 图标（32x32 字模，每图标 4 码） ----------------
    localparam [6:0] M_LOFF  = 7'h10;  // 灯 关/中/亮
    localparam [6:0] M_LMID  = 7'h14;
    localparam [6:0] M_LBRT  = 7'h18;
    localparam [6:0] M_FSTOP = 7'h1C;  // 风扇 停/低速/高速
    localparam [6:0] M_FLOW  = 7'h20;
    localparam [6:0] M_FHIGH = 7'h24;
    localparam [6:0] M_ROPEN = 7'h28;  // 继电器 断开/连通
    localparam [6:0] M_RCLOS = 7'h2C;
    localparam [6:0] M_BMUTE = 7'h30;  // 铃声 静音/响铃
    localparam [6:0] M_BRING = 7'h34;

    // 状态机
    localparam [3:0] ST_IDLE = 4'd0;
    localparam [3:0] ST_RECT = 4'd1;
    localparam [3:0] ST_GLY  = 4'd2;
    localparam [3:0] ST_REQ  = 4'd3;
    localparam [3:0] ST_WAIT = 4'd4;

    reg [3:0]  state;
    reg [4:0]  ridx;
    reg [4:0]  gidx;
    reg        first_update;

    // 字段快照（影子宽度必须与 field_vec 完全一致）
    reg [127:0] field_shadow;
    reg [127:0] field_pending;

    reg [4:0]  s_screen;
    reg [1:0]  s_mkind;
    reg [7:0]  s_cmd;
    reg [1:0]  s_light, s_fan, s_scene;
    reg        s_socket, s_mute, s_kind;
    reg [3:0]  s_silent, s_sel;
    reg        s_edit_en;
    reg [7:0]  s_edit_h, s_edit_m, s_edit_s;
    reg [1:0]  s_edit_sc;
    reg [3:0]  s_cnt_sec;
    reg [1:0]  s_cnt_sc;
    reg [7:0]  s_cal_h, s_cal_m, s_cal_s;

    // P5 进度：场景时序固定 400ms，20ms 一档共 21 档；进度由 ui_ctrl 统一计时，
    // 页面晚出现时也能显示真实进度，scene_done 后由 ui_ctrl 强制满格并保持。

    // 进度条像素宽：360ms 满格（18 档 × 20ms），最后 40ms 保持满格
    function [6:0] prog_px;
        input [4:0] s;
        begin
            case (s)
                5'd0:  prog_px = 7'd0;
                5'd1:  prog_px = 7'd6;
                5'd2:  prog_px = 7'd12;
                5'd3:  prog_px = 7'd18;
                5'd4:  prog_px = 7'd24;
                5'd5:  prog_px = 7'd29;
                5'd6:  prog_px = 7'd35;
                5'd7:  prog_px = 7'd41;
                5'd8:  prog_px = 7'd47;
                5'd9:  prog_px = 7'd53;
                5'd10: prog_px = 7'd59;
                5'd11: prog_px = 7'd65;
                5'd12: prog_px = 7'd71;
                5'd13: prog_px = 7'd77;
                5'd14: prog_px = 7'd82;
                5'd15: prog_px = 7'd88;
                5'd16: prog_px = 7'd94;
                5'd17: prog_px = 7'd100;
                default: prog_px = 7'd106;
            endcase
        end
    endfunction

    // 十进制拆位：用于设置页 Hour:Minute（0~59）
    function [3:0] dec_tens;
        input [7:0] v;
        begin
            if (v >= 8'd50)      dec_tens = 4'd5;
            else if (v >= 8'd40) dec_tens = 4'd4;
            else if (v >= 8'd30) dec_tens = 4'd3;
            else if (v >= 8'd20) dec_tens = 4'd2;
            else if (v >= 8'd10) dec_tens = 4'd1;
            else                 dec_tens = 4'd0;
        end
    endfunction

    function [3:0] dec_ones;
        input [7:0] v;
        begin
            case (dec_tens(v))
                4'd0:    dec_ones = v[3:0];
                4'd1:    dec_ones = v - 8'd10;
                4'd2:    dec_ones = v - 8'd20;
                4'd3:    dec_ones = v - 8'd30;
                4'd4:    dec_ones = v - 8'd40;
                default: dec_ones = v - 8'd50;
            endcase
        end
    endfunction

    wire [6:0] prog_now = prog_px(scene_step);

    // 未接入/未激活时按 0 处理，避免 Z 进入字段快照
    wire        rtc_settings_active_s = (rtc_settings_active === 1'b1);
    wire        rtc_countdown_active_s= (rtc_countdown_active === 1'b1);
    wire        rtc_edit_enable_s     = rtc_settings_active_s ? (rtc_edit_enable === 1'b1) : 1'b0;
    wire [7:0]  rtc_edit_hour_s       = rtc_settings_active_s ? rtc_edit_hour : 8'd0;
    wire [7:0]  rtc_edit_min_s        = rtc_settings_active_s ? rtc_edit_min  : 8'd0;
    wire [7:0]  rtc_edit_sec_s        = rtc_settings_active_s ? rtc_edit_sec  : 8'd0;
    wire [1:0]  rtc_edit_scene_s      = rtc_settings_active_s ? rtc_edit_scene : 2'd0;
    wire        rtc_cal_active_s      = (rtc_cal_active === 1'b1);
    wire [7:0]  rtc_cal_hour_s        = rtc_cal_active_s ? rtc_cal_hour : 8'd0;
    wire [7:0]  rtc_cal_min_s         = rtc_cal_active_s ? rtc_cal_min  : 8'd0;
    wire [7:0]  rtc_cal_sec_s         = rtc_cal_active_s ? rtc_cal_sec  : 8'd0;
    wire [3:0]  rtc_countdown_sec_s   = rtc_countdown_active_s ? rtc_countdown_sec : 4'd0;
    wire [1:0]  rtc_countdown_scene_s = rtc_countdown_active_s ? rtc_countdown_scene : 2'd0;

    wire [127:0] field_vec = {33'd0,
                             rtc_cal_active_s, rtc_cal_hour_s, rtc_cal_min_s, rtc_cal_sec_s,
                             rtc_edit_enable_s, rtc_edit_hour_s, rtc_edit_min_s,
                             rtc_edit_sec_s, rtc_edit_scene_s,
                             rtc_countdown_sec_s, rtc_countdown_scene_s,
                             manual_kind, scene, screen_id, last_voice_cmd, light_level, fan_level,
                             socket_on, mute, silent_sec, confirm_sel, confirm_kind, prog_now};

    // ---------------- 文案转码 ----------------
    reg [6:0] light_c0, light_c1;
    reg [6:0] fan_c0, fan_c1;
    reg [6:0] sock_c0, sock_c1;
    reg [6:0] bell_c0, bell_c1;
    reg [6:0] cmd0, cmd1, cmd2, cmd3;
    reg [6:0] scene_c0, scene_c1;
    reg [6:0] edit_scene_c0, edit_scene_c1;
    reg [6:0] cnt_scene_c0, cnt_scene_c1;

    always @(*) begin
        case (s_light)
            2'd1:    begin light_c0 = C_ZHONG; light_c1 = C_DANG; end
            2'd2:    begin light_c0 = C_LIANG; light_c1 = C_DANG; end
            default: begin light_c0 = C_GUAN;  light_c1 = C_SPACE; end
        endcase

        case (s_fan)
            2'd1:    begin fan_c0 = C_DI;  fan_c1 = C_SU; end
            2'd2:    begin fan_c0 = C_GAO; fan_c1 = C_SU; end
            default: begin fan_c0 = C_GUAN; fan_c1 = C_SPACE; end
        endcase

        if (s_socket) begin sock_c0 = C_LIAN; sock_c1 = C_TONG; end
        else          begin sock_c0 = C_DUAN; sock_c1 = C_KAI;  end

        if (s_mute)   begin bell_c0 = C_JING; bell_c1 = C_YIN;  end
        else          begin bell_c0 = C_XIANG; bell_c1 = C_LING; end

        case (s_scene)
            2'd1:    begin scene_c0 = C_SHUI; scene_c1 = C_MIAN; end
            2'd2:    begin scene_c0 = C_LI;   scene_c1 = C_JIA;  end
            default: begin scene_c0 = C_PU;   scene_c1 = C_TONG; end
        endcase

        case (s_edit_sc)
            2'd1:    begin edit_scene_c0 = C_SHUI; edit_scene_c1 = C_MIAN; end
            2'd2:    begin edit_scene_c0 = C_LI;   edit_scene_c1 = C_JIA;  end
            default: begin edit_scene_c0 = C_PU;   edit_scene_c1 = C_TONG; end
        endcase

        case (s_cnt_sc)
            2'd1:    begin cnt_scene_c0 = C_SHUI; cnt_scene_c1 = C_MIAN; end
            2'd2:    begin cnt_scene_c0 = C_LI;   cnt_scene_c1 = C_JIA;  end
            default: begin cnt_scene_c0 = C_PU;   cnt_scene_c1 = C_TONG; end
        endcase

        // 最近语音指令（用执行后的设备状态表述，规避字库缺失的“关闭/调/点/加/减”）
        cmd0 = C_SPACE; cmd1 = C_SPACE; cmd2 = C_SPACE; cmd3 = C_SPACE;
        case (s_cmd)
            8'h01, 8'h02, 8'h03, 8'h04, 8'h16: begin
                cmd0 = C_DENG; cmd1 = light_c0; cmd2 = light_c1;
            end
            8'h05, 8'h06, 8'h07, 8'h08, 8'h15: begin
                cmd0 = C_FENG; cmd1 = C_SHAN; cmd2 = fan_c0; cmd3 = fan_c1;
            end
            8'h09, 8'h0A: begin
                cmd0 = C_CHA; cmd1 = C_ZUO; cmd2 = sock_c0; cmd3 = sock_c1;
            end
            8'h0B: begin cmd0 = C_PU;   cmd1 = C_TONG; cmd2 = C_MO; cmd3 = C_SHI_M; end
            8'h0C: begin cmd0 = C_SHUI; cmd1 = C_MIAN; cmd2 = C_MO; cmd3 = C_SHI_M; end
            8'h0D: begin cmd0 = C_LI;   cmd1 = C_JIA;  cmd2 = C_MO; cmd3 = C_SHI_M; end
            8'h0E: begin cmd0 = C_JING; cmd1 = C_YIN; end
            8'h0F: begin cmd0 = C_QU; cmd1 = C_XIAO; cmd2 = C_JING; cmd3 = C_YIN; end
            8'h10: begin cmd0 = C_GUAN; end
            8'h11: begin cmd0 = C_DA; cmd1 = C_KAI; end
            8'h12: begin cmd0 = C_QUE; cmd1 = C_REN; end
            8'h13: begin cmd0 = C_QU; cmd1 = C_XIAO; end
            default: ;
        endcase
    end

    // ---------------- 手动页（v15）设备图标/状态字 ----------------
    reg [6:0] m_icon;      // 当前状态图标 TL 码
    reg [6:0] m_c0, m_c1;  // 状态字（12x12）
    reg       m_single;    // 单字：居中放在 x=106

    always @(*) begin
        m_icon   = M_LOFF;
        m_c0     = C_GUAN;
        m_c1     = C_SPACE;
        m_single = 1'b1;
        case (s_mkind)
            2'd0: begin   // 灯
                case (s_light)
                    2'd1:    begin m_icon = M_LMID; m_c0 = C_ZHONG; m_c1 = C_DANG; m_single = 1'b0; end
                    2'd2:    begin m_icon = M_LBRT; m_c0 = C_LIANG; m_c1 = C_DANG; m_single = 1'b0; end
                    default: begin m_icon = M_LOFF; m_c0 = C_GUAN;  m_c1 = C_SPACE; end
                endcase
            end
            2'd1: begin   // 风扇
                case (s_fan)
                    2'd1:    begin m_icon = M_FLOW;  m_c0 = C_DI;  m_c1 = C_SU; m_single = 1'b0; end
                    2'd2:    begin m_icon = M_FHIGH; m_c0 = C_GAO; m_c1 = C_SU; m_single = 1'b0; end
                    default: begin m_icon = M_FSTOP; m_c0 = C_GUAN; m_c1 = C_SPACE; end
                endcase
            end
            2'd2: begin   // 继电器
                if (s_socket) begin m_icon = M_RCLOS; m_c0 = C_LIAN; m_c1 = C_TONG; m_single = 1'b0; end
                else          begin m_icon = M_ROPEN; m_c0 = C_DUAN; m_c1 = C_KAI;  m_single = 1'b0; end
            end
            default: begin // 铃声
                if (s_mute) begin m_icon = M_BMUTE; m_c0 = C_JING;  m_c1 = C_YIN;  m_single = 1'b0; end
                else        begin m_icon = M_BRING; m_c0 = C_XIANG; m_c1 = C_LING; m_single = 1'b0; end
            end
        endcase
    end

    // ---------------- 条目构造函数 ----------------
    function [23:0] gl;
        input [6:0] x;
        input [5:0] y;
        input [2:0] s;
        input [6:0] c;
        input       l;
        begin
            gl = {l, x, y, s, c};
        end
    endfunction

    function [26:0] rc;
        input [6:0] x;
        input [5:0] y;
        input [6:0] w;
        input [5:0] h;
        input       l;
        begin
            rc = {l, x, y, w, h};
        end
    endfunction

    reg [4:0] glyph_cnt;
    reg [2:0] rect_cnt;

    always @(*) begin
        case (s_screen)
            SCR_MANUAL:   glyph_cnt = 5'd6;
            SCR_VOICE:    glyph_cnt = 5'd17;
            SCR_CONFIRM:  glyph_cnt = 5'd26;
            SCR_SILENT:   glyph_cnt = 5'd4;
            SCR_SCENE:    glyph_cnt = 5'd10;
            SCR_ABNORMAL: glyph_cnt = 5'd9;
            SCR_UNRECOG:  glyph_cnt = 5'd10;
            SCR_STORAGE:  glyph_cnt = 5'd11;
            SCR_CANCEL:   glyph_cnt = 5'd9;
            SCR_RTCERR:   glyph_cnt = 5'd8;
            SCR_SETTINGS: glyph_cnt = 5'd22;
            SCR_COUNTDOWN:glyph_cnt = 5'd10;
            SCR_CALTIME:  glyph_cnt = 5'd19;
            SCR_MANUAL_LOCK: glyph_cnt = 5'd5;
            SCR_WAKE:     glyph_cnt = 5'd4;
            SCR_SNAP:     glyph_cnt = 5'd13;
            default:      glyph_cnt = 5'd1;
        endcase
    end

    always @(*) begin
        case (s_screen)
            SCR_VOICE:   rect_cnt = 3'd2;
            SCR_CONFIRM: rect_cnt = 3'd1;
            SCR_SILENT:  rect_cnt = (s_silent >= 3'd5) ? 3'd6 : (s_silent + 3'd1);
            SCR_SCENE:   rect_cnt = 3'd1;
            SCR_SETTINGS: rect_cnt = 3'd2;  // r17.18：分隔线 + 哨兵
            SCR_CALTIME:  rect_cnt = 3'd2;  // r17.18：分隔线 + 哨兵
            default:     rect_cnt = 3'd1;
        endcase
    end

    // 四栏中轴 18/48/78/108 对应的选中下划线 x；0=未选中，不画下划线
    reg [6:0] sel_x;
    always @(*) begin
        case (s_sel)
            3'd1:    sel_x = 7'd11;
            3'd2:    sel_x = 7'd41;
            3'd3:    sel_x = 7'd71;
            3'd4:    sel_x = 7'd101;
            default: sel_x = 7'd0;
        endcase
    end

    function [26:0] rect_item;
        input [4:0] it;
        reg [26:0] v;
        begin
            v = 27'd0;
            case (s_screen)
                SCR_VOICE: begin
                    case (it)
                        5'd0: v = rc(7'd8,  6'd28, 7'd113, 6'd1,  1'b0);
                        default: v = rc(7'd64, 6'd30, 7'd1,   6'd29, 1'b0);
                    endcase
                end
                SCR_CONFIRM: begin
                    if (s_sel == 3'd0) v = 27'd0;   // 未选中：空哨兵
                    else               v = rc(sel_x, 6'd51, 7'd14, 6'd2, 1'b0);
                end
                SCR_SILENT: begin
                    case (it)
                        5'd0: v = rc(7'd42, 6'd56, 7'd3, 6'd3, 1'b0);
                        5'd1: v = rc(7'd50, 6'd56, 7'd3, 6'd3, 1'b0);
                        5'd2: v = rc(7'd58, 6'd56, 7'd3, 6'd3, 1'b0);
                        5'd3: v = rc(7'd66, 6'd56, 7'd3, 6'd3, 1'b0);
                        5'd4: v = rc(7'd74, 6'd56, 7'd3, 6'd3, 1'b0);
                        default: v = rc(7'd82, 6'd56, 7'd3, 6'd3, 1'b0);
                    endcase
                end
                SCR_SCENE: begin
                    v = rc(7'd11, 6'd58, prog_now, 6'd2, 1'b0);
                end
                SCR_SETTINGS, SCR_CALTIME: begin
                    // r17.18：底栏上方 1px 分隔线（it=1 由末尾逻辑置 last 哨兵）
                    if (it == 5'd0) v = rc(7'd8, 6'd48, 7'd112, 6'd1, 1'b0);
                    else            v = 27'd0;
                end
                default: begin
                    v = 27'd0;   // 空哨兵：w=0
                end
            endcase
            if (it == ({2'd0, rect_cnt} - 5'd1)) v[26] = 1'b1;
            rect_item = v;
        end
    endfunction

    function [23:0] glyph_item;
        input [4:0] it;
        reg [23:0] v;
        begin
            v = 24'd0;
            case (s_screen)
                // ---------------- P1 手动模式（v15，64x64 单设备页） ----------------
                SCR_MANUAL: begin
                    case (it)
                        5'd0:  v = gl(7'd32, 6'd0,  3'd5, m_icon + 7'd0, 1'b0); // TL
                        5'd1:  v = gl(7'd64, 6'd0,  3'd5, m_icon + 7'd1, 1'b0); // TR
                        5'd2:  v = gl(7'd32, 6'd32, 3'd5, m_icon + 7'd2, 1'b0); // BL
                        5'd3:  v = gl(7'd64, 6'd32, 3'd5, m_icon + 7'd3, 1'b0); // BR
                        5'd4:  v = gl(m_single ? 7'd106 : 7'd100, 6'd50, 3'd2, m_c0, 1'b0);
                        default:v = gl(7'd112, 6'd50, 3'd2, m_c1, 1'b0);
                    endcase
                end
                // ---------------- P2 语音执行成功 ----------------
                SCR_VOICE: begin
                    case (it)
                        5'd0:  v = gl(7'd3,   6'd0,  3'd2, C_YI,      1'b0);
                        5'd1:  v = gl(7'd15,  6'd0,  3'd2, C_SHI_R,   1'b0);
                        5'd2:  v = gl(7'd27,  6'd0,  3'd2, C_BIE,     1'b0);
                        5'd3:  v = gl(7'd34,  6'd6,  3'd4, I_CHECK,   1'b0);
                        5'd4:  v = gl(7'd58,  6'd8,  3'd3, H_YI,      1'b0);
                        5'd5:  v = gl(7'd74,  6'd8,  3'd3, H_ZHI,     1'b0);
                        5'd6:  v = gl(7'd90,  6'd8,  3'd3, H_XING,    1'b0);
                        5'd7:  v = gl(7'd10,  6'd30, 3'd2, C_ZHI,     1'b0);
                        5'd8:  v = gl(7'd22,  6'd30, 3'd2, C_LING2,   1'b0);
                        5'd9:  v = gl(7'd10,  6'd42, 3'd2, cmd0,      1'b0);
                        5'd10: v = gl(7'd22,  6'd42, 3'd2, cmd1,      1'b0);
                        5'd11: v = gl(7'd34,  6'd42, 3'd2, cmd2,      1'b0);
                        5'd12: v = gl(7'd46,  6'd42, 3'd2, cmd3,      1'b0);
                        5'd13: v = gl(7'd72,  6'd30, 3'd2, C_ZHUANG,  1'b0);
                        5'd14: v = gl(7'd84,  6'd30, 3'd2, C_TAI,     1'b0);
                        5'd15: v = gl(7'd72,  6'd42, 3'd2, C_ZHENG,   1'b0);
                        default:v = gl(7'd84,  6'd42, 3'd2, C_CHANG2,  1'b0);
                    endcase
                end
                // ---------------- P3 歧义确认 ----------------
                SCR_CONFIRM: begin
                    case (it)
                        5'd0:  v = gl(7'd3,   6'd0,  3'd2, C_QING,  1'b0);
                        5'd1:  v = gl(7'd15,  6'd0,  3'd2, C_QUE,   1'b0);
                        5'd2:  v = gl(7'd27,  6'd0,  3'd2, C_REN,   1'b0);
                        5'd3:  v = gl(7'd104, 6'd0,  3'd2, s_kind ? C_DA : C_SPACE, 1'b0);
                        5'd4:  v = gl(7'd116, 6'd0,  3'd2, s_kind ? C_KAI : C_GUAN, 1'b0);
                        5'd5:  v = gl(7'd16,  6'd12, 3'd0, C_1,     1'b0);
                        5'd6:  v = gl(7'd46,  6'd12, 3'd0, C_2,     1'b0);
                        5'd7:  v = gl(7'd76,  6'd12, 3'd0, C_3,     1'b0);
                        5'd8:  v = gl(7'd106, 6'd12, 3'd0, C_4,     1'b0);
                        5'd9:  v = gl(7'd8,   6'd19, 3'd4, I_BULB,  1'b0);
                        5'd10: v = gl(7'd38,  6'd19, 3'd4, I_FAN,   1'b0);
                        5'd11: v = gl(7'd68,  6'd19, 3'd4, I_PLUG,  1'b0);
                        5'd12: v = gl(7'd98,  6'd19, 3'd4, I_CHECK, 1'b0);
                        5'd13: v = gl(7'd12,  6'd39, 3'd2, C_DENG,  1'b0);
                        5'd14: v = gl(7'd36,  6'd39, 3'd2, C_FENG,  1'b0);
                        5'd15: v = gl(7'd48,  6'd39, 3'd2, C_SHAN,  1'b0);
                        5'd16: v = gl(7'd66,  6'd39, 3'd2, C_CHA,   1'b0);
                        5'd17: v = gl(7'd78,  6'd39, 3'd2, C_ZUO,   1'b0);
                        5'd18: v = gl(7'd96,  6'd39, 3'd2, C_QUAN,  1'b0);
                        5'd19: v = gl(7'd108, 6'd39, 3'd2, C_BU,    1'b0);
                        5'd20: v = gl(7'd38,  6'd52, 3'd2, C_QUE,   1'b0);
                        5'd21: v = gl(7'd50,  6'd52, 3'd2, C_REN,   1'b0);
                        5'd22: v = gl(7'd84,  6'd52, 3'd2, C_QU,    1'b0);
                        5'd23: v = gl(7'd96,  6'd52, 3'd2, C_XIAO,  1'b0);
                        5'd24: v = gl(7'd30,  6'd55, 3'd0, C_STAR,  1'b0);
                        default:v = gl(7'd76,  6'd55, 3'd0, C_HASH,  1'b0);
                    endcase
                end
                // ---------------- P4 静默倒计时 ----------------
                SCR_SILENT: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_JING, 1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_MO2,  1'b0);
                        5'd2:  v = gl(7'd44, 6'd16, 3'd5, {4'd0, s_silent}, 1'b0);
                        default:v = gl(7'd78, 6'd34, 3'd2, C_MIAO, 1'b0);
                    endcase
                end
                // ---------------- P5 场景执行中 ----------------
                SCR_SCENE: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_CHANG, 1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_JING2, 1'b0);
                        5'd2:  v = gl(7'd27, 6'd0,  3'd2, C_ZHI2,  1'b0);
                        5'd3:  v = gl(7'd39, 6'd0,  3'd2, C_XING,  1'b0);
                        5'd4:  v = gl(7'd51, 6'd0,  3'd2, C_ZHONG, 1'b0);
                        5'd5:  v = gl(7'd48, 6'd12, 3'd5, L_SCENE0 + {5'd0, s_scene}, 1'b0);
                        5'd6:  v = gl(7'd40, 6'd44, 3'd2, scene_c0, 1'b0);
                        5'd7:  v = gl(7'd52, 6'd44, 3'd2, scene_c1, 1'b0);
                        5'd8:  v = gl(7'd64, 6'd44, 3'd2, C_MO,     1'b0);
                        default:v = gl(7'd76, 6'd44, 3'd2, C_SHI_M,  1'b0);
                    endcase
                end
                // ---------------- P6 识别异常 ----------------
                SCR_ABNORMAL: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_SHI_R, 1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_BIE,   1'b0);
                        5'd2:  v = gl(7'd27, 6'd0,  3'd2, C_YI_D,  1'b0);
                        5'd3:  v = gl(7'd39, 6'd0,  3'd2, C_CHANG2,1'b0);
                        5'd4:  v = gl(7'd48, 6'd12, 3'd5, L_WARN,  1'b0);
                        5'd5:  v = gl(7'd40, 6'd48, 3'd2, C_ZHENG, 1'b0);
                        5'd6:  v = gl(7'd52, 6'd48, 3'd2, C_ZAI,   1'b0);
                        5'd7:  v = gl(7'd64, 6'd48, 3'd2, C_FU,    1'b0);
                        default:v = gl(7'd76, 6'd48, 3'd2, C_WEI,   1'b0);
                    endcase
                end
                // ---------------- P7 无法识别 ----------------
                SCR_UNRECOG: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_WU,    1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_FA,    1'b0);
                        5'd2:  v = gl(7'd27, 6'd0,  3'd2, C_SHI_R, 1'b0);
                        5'd3:  v = gl(7'd39, 6'd0,  3'd2, C_BIE,   1'b0);
                        5'd4:  v = gl(7'd54, 6'd16, 3'd4, I_MIC,   1'b0);
                        5'd5:  v = gl(7'd24, 6'd38, 3'd3, H_QING,  1'b0);
                        5'd6:  v = gl(7'd40, 6'd38, 3'd3, H_ZAI2,  1'b0);
                        5'd7:  v = gl(7'd56, 6'd38, 3'd3, H_SHUO,  1'b0);
                        5'd8:  v = gl(7'd72, 6'd38, 3'd3, H_ONE,   1'b0);
                        default:v = gl(7'd88, 6'd38, 3'd3, H_CI,    1'b0);
                    endcase
                end
                // ---------------- P8 存储异常 ----------------
                SCR_STORAGE: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_CUN,   1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_CHU,   1'b0);
                        5'd2:  v = gl(7'd27, 6'd0,  3'd2, C_YI_D,  1'b0);
                        5'd3:  v = gl(7'd39, 6'd0,  3'd2, C_CHANG2,1'b0);
                        5'd4:  v = gl(7'd54, 6'd16, 3'd4, I_LOCK,  1'b0);
                        5'd5:  v = gl(7'd16, 6'd38, 3'd3, H_SHI_U, 1'b0);
                        5'd6:  v = gl(7'd32, 6'd38, 3'd3, H_YONG,  1'b0);
                        5'd7:  v = gl(7'd48, 6'd38, 3'd3, H_MO,    1'b0);
                        5'd8:  v = gl(7'd64, 6'd38, 3'd3, H_REN,   1'b0);
                        5'd9:  v = gl(7'd80, 6'd38, 3'd3, H_CAN,   1'b0);
                        default:v = gl(7'd96, 6'd38, 3'd3, H_SHU,   1'b0);
                    endcase
                end
                // ---------------- P9 已取消 ----------------
                SCR_CANCEL: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_YI,    1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_QU,    1'b0);
                        5'd2:  v = gl(7'd27, 6'd0,  3'd2, C_XIAO,  1'b0);
                        5'd3:  v = gl(7'd54, 6'd16, 3'd4, I_ARROW, 1'b0);
                        5'd4:  v = gl(7'd24, 6'd38, 3'd3, H_QING,  1'b0);
                        5'd5:  v = gl(7'd40, 6'd38, 3'd3, H_ZAI2,  1'b0);
                        5'd6:  v = gl(7'd56, 6'd38, 3'd3, H_SHUO,  1'b0);
                        5'd7:  v = gl(7'd72, 6'd38, 3'd3, H_ONE,   1'b0);
                        default:v = gl(7'd88, 6'd38, 3'd3, H_CI,    1'b0);
                    endcase
                end
                // ---------------- P9 外设超时 ----------------
                SCR_RTCERR: begin
                    case (it)
                        5'd0:  v = gl(7'd3,  6'd0,  3'd2, C_WAI,   1'b0);
                        5'd1:  v = gl(7'd15, 6'd0,  3'd2, C_SHE,   1'b0);
                        5'd2:  v = gl(7'd27, 6'd0,  3'd2, C_CHAO,  1'b0);
                        5'd3:  v = gl(7'd39, 6'd0,  3'd2, C_SHI_T, 1'b0);
                        5'd4:  v = gl(7'd54, 6'd16, 3'd4, I_ARROW, 1'b0);
                        5'd5:  v = gl(7'd32, 6'd38, 3'd3, H_QING,  1'b0);
                        5'd6:  v = gl(7'd48, 6'd38, 3'd3, H_SHAO,  1'b0);
                        default:v = gl(7'd64, 6'd38, 3'd3, H_HOU,   1'b0);
                    endcase
                end
                // ---------------- RTC 定时任务页（r17.18 改版，方案A V1） ----------------
                // 顶栏 12x12：标题「定时任务」+ 右侧场景/开关；时间 16x16 三组两位（组内距 11，冒号距 10）；底栏不变
                SCR_SETTINGS: begin
                    case (it)
                        5'd0:  v = gl(7'd3,   6'd0,  3'd2, C_DING,  1'b0); // 定
                        5'd1:  v = gl(7'd15,  6'd0,  3'd2, C_SHI_T, 1'b0); // 时
                        5'd2:  v = gl(7'd27,  6'd0,  3'd2, C_REN2,  1'b0); // 任
                        5'd3:  v = gl(7'd39,  6'd0,  3'd2, C_WU2,   1'b0); // 务
                        5'd4:  v = gl(7'd72,  6'd0,  3'd2, edit_scene_c0, 1'b0);
                        5'd5:  v = gl(7'd84,  6'd0,  3'd2, edit_scene_c1, 1'b0);
                        5'd6:  v = gl(7'd102, 6'd0,  3'd2, s_edit_en ? C_KAI : C_GUAN, 1'b0);
                        5'd7:  v = gl(7'd11,  6'd23, 3'd3, C_0 + {3'd0, dec_tens(s_edit_h)}, 1'b0);
                        5'd8:  v = gl(7'd22,  6'd23, 3'd3, C_0 + {3'd0, dec_ones(s_edit_h)}, 1'b0);
                        5'd9:  v = gl(7'd36,  6'd23, 3'd3, C_COLON, 1'b0);
                        5'd10: v = gl(7'd50,  6'd23, 3'd3, C_0 + {3'd0, dec_tens(s_edit_m)}, 1'b0);
                        5'd11: v = gl(7'd61,  6'd23, 3'd3, C_0 + {3'd0, dec_ones(s_edit_m)}, 1'b0);
                        5'd12: v = gl(7'd75,  6'd23, 3'd3, C_COLON, 1'b0);
                        5'd13: v = gl(7'd89,  6'd23, 3'd3, C_0 + {3'd0, dec_tens(s_edit_s)}, 1'b0);
                        5'd14: v = gl(7'd100, 6'd23, 3'd3, C_0 + {3'd0, dec_ones(s_edit_s)}, 1'b0);
                        5'd15: v = gl(7'd8,   6'd52, 3'd2, C_STAR, 1'b0);
                        5'd16: v = gl(7'd20,  6'd52, 3'd2, C_CUN, 1'b0);
                        5'd17: v = gl(7'd44,  6'd52, 3'd2, C_0, 1'b0);
                        5'd18: v = gl(7'd56,  6'd52, 3'd2, C_SHI_T, 1'b0);
                        5'd19: v = gl(7'd78,  6'd52, 3'd2, C_HASH, 1'b0);
                        5'd20: v = gl(7'd90,  6'd52, 3'd2, C_QU, 1'b0);
                        default:v = gl(7'd102, 6'd52, 3'd2, C_XIAO, 1'b0);
                    endcase
                end
                // ---------------- RTC 系统时间页（r17.18 改版，方案A V1） ----------------
                SCR_CALTIME: begin
                    case (it)
                        5'd0:  v = gl(7'd3,   6'd0,  3'd2, C_XI,    1'b0); // 系
                        5'd1:  v = gl(7'd15,  6'd0,  3'd2, C_TONG2, 1'b0); // 统
                        5'd2:  v = gl(7'd27,  6'd0,  3'd2, C_SHI_T, 1'b0); // 时
                        5'd3:  v = gl(7'd39,  6'd0,  3'd2, C_JIAN,  1'b0); // 间
                        5'd4:  v = gl(7'd11,  6'd23, 3'd3, C_0 + {3'd0, dec_tens(s_cal_h)}, 1'b0);
                        5'd5:  v = gl(7'd22,  6'd23, 3'd3, C_0 + {3'd0, dec_ones(s_cal_h)}, 1'b0);
                        5'd6:  v = gl(7'd36,  6'd23, 3'd3, C_COLON, 1'b0);
                        5'd7:  v = gl(7'd50,  6'd23, 3'd3, C_0 + {3'd0, dec_tens(s_cal_m)}, 1'b0);
                        5'd8:  v = gl(7'd61,  6'd23, 3'd3, C_0 + {3'd0, dec_ones(s_cal_m)}, 1'b0);
                        5'd9:  v = gl(7'd75,  6'd23, 3'd3, C_COLON, 1'b0);
                        5'd10: v = gl(7'd89,  6'd23, 3'd3, C_0 + {3'd0, dec_tens(s_cal_s)}, 1'b0);
                        5'd11: v = gl(7'd100, 6'd23, 3'd3, C_0 + {3'd0, dec_ones(s_cal_s)}, 1'b0);
                        5'd12: v = gl(7'd8,   6'd52, 3'd2, C_STAR, 1'b0);
                        5'd13: v = gl(7'd20,  6'd52, 3'd2, C_CUN, 1'b0);
                        5'd14: v = gl(7'd44,  6'd52, 3'd2, C_0, 1'b0);
                        5'd15: v = gl(7'd56,  6'd52, 3'd2, C_SHE, 1'b0);
                        5'd16: v = gl(7'd78,  6'd52, 3'd2, C_HASH, 1'b0);
                        5'd17: v = gl(7'd90,  6'd52, 3'd2, C_QU, 1'b0);
                        default:v = gl(7'd102, 6'd52, 3'd2, C_XIAO, 1'b0);
                    endcase
                end
                // ---------------- M9-RTC 倒计时 ----------------
                SCR_COUNTDOWN: begin
                    case (it)
                        5'd0:  v = gl(7'd3,   6'd0,  3'd2, C_CHANG, 1'b0);
                        5'd1:  v = gl(7'd15,  6'd0,  3'd2, C_JING2, 1'b0);
                        5'd2:  v = gl(7'd27,  6'd0,  3'd2, cnt_scene_c0, 1'b0);
                        5'd3:  v = gl(7'd39,  6'd0,  3'd2, cnt_scene_c1, 1'b0);
                        5'd4:  v = (s_cnt_sec >= 4'd10)
                                   ? gl(7'd32, 6'd14, 3'd5, 7'd1, 1'b0)
                                   : gl(7'd48, 6'd14, 3'd5, {3'd0, s_cnt_sec}, 1'b0);
                        5'd5:  v = (s_cnt_sec >= 4'd10)
                                   ? gl(7'd64, 6'd14, 3'd5, {3'd0, (s_cnt_sec - 4'd10)}, 1'b0)
                                   : gl(7'd0,  6'd0,  3'd0, C_SPACE, 1'b0);
                        5'd6:  v = gl(7'd100, 6'd40, 3'd2, C_MIAO, 1'b0);
                        5'd7:  v = gl(7'd30,  6'd52, 3'd2, C_HASH, 1'b0);
                        5'd8:  v = gl(7'd42,  6'd52, 3'd2, C_QU,   1'b0);
                        default:v = gl(7'd54, 6'd52, 3'd2, C_XIAO, 1'b0);
                    endcase
                end
                // ---------------- P1L 手动锁拒绝（锁图标＋手动模式） ----------------
                SCR_MANUAL_LOCK: begin
                    case (it)
                        5'd0:  v = gl(7'd40, 6'd4,  3'd2, C_SHOU,  1'b0); // 手
                        5'd1:  v = gl(7'd52, 6'd4,  3'd2, C_DONG,  1'b0); // 动
                        5'd2:  v = gl(7'd64, 6'd4,  3'd2, C_MO,    1'b0); // 模
                        5'd3:  v = gl(7'd76, 6'd4,  3'd2, C_SHI_M, 1'b0); // 式
                        default:v = gl(7'd54, 6'd28, 3'd4, I_LOCK,  1'b0); // 锁
                    endcase
                end
                // ---------------- 唤醒待命页（鸽子＋请吩咐） ----------------
                SCR_WAKE: begin
                    case (it)
                        5'd0:  v = gl(7'd18, 6'd16, 3'd5, L_DOVE, 1'b0); // 鸽子 32x32
                        5'd1:  v = gl(7'd62, 6'd23, 3'd3, H_QING, 1'b0); // 请
                        5'd2:  v = gl(7'd78, 6'd23, 3'd3, H_FEN,  1'b0); // 吩
                        default:v = gl(7'd94, 6'd23, 3'd3, H_FU,   1'b0); // 咐
                    endcase
                end
                // ---------------- 保存提示页（左图右文，方案 B） ----------------
                SCR_SNAP: begin
                    case (it)
                        5'd0:  v = gl(7'd3,   6'd0,  3'd2, C_YI,    1'b0); // 已
                        5'd1:  v = gl(7'd15,  6'd0,  3'd2, C_CUN,   1'b0); // 存
                        5'd2:  v = gl(7'd27,  6'd0,  3'd2, C_CHU,   1'b0); // 储
                        5'd3:  v = gl(7'd17,  6'd20, 3'd4, I_CHECK, 1'b0); // 对勾 20x20
                        5'd4:  v = gl(7'd45,  6'd20, 3'd2, C_DI,    1'b0); // 低
                        5'd5:  v = gl(7'd57,  6'd20, 3'd2, C_ZHI3,  1'b0); // 置
                        5'd6:  v = gl(7'd69,  6'd20, 3'd2, C_XIN,   1'b0); // 信
                        5'd7:  v = gl(7'd81,  6'd20, 3'd2, C_DU,    1'b0); // 度
                        5'd8:  v = gl(7'd93,  6'd20, 3'd2, C_SHU2,  1'b0); // 数
                        5'd9:  v = gl(7'd105, 6'd20, 3'd2, C_JU,    1'b0); // 据
                        5'd10: v = gl(7'd45,  6'd37, 3'd2, C_YI,    1'b0); // 已
                        5'd11: v = gl(7'd57,  6'd37, 3'd2, C_BAO,   1'b0); // 保
                        default:v = gl(7'd69, 6'd37, 3'd2, C_CUN,   1'b0); // 存
                    endcase
                end
                // ---------------- 兜底空条目 ----------------
                default: begin
                    v = 24'h000380;   // size=7 空哨兵
                end
            endcase
            if (it == (glyph_cnt - 5'd1)) v[23] = 1'b1;
            glyph_item = v;
        end
    endfunction

    // ---------------- 主状态机 ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            ridx          <= 5'd0;
            gidx          <= 5'd0;
            first_update  <= 1'b1;
            field_shadow  <= 64'd0;
            field_pending <= 64'd0;
            glyph_we      <= 1'b0;
            glyph_waddr   <= 7'd0;
            glyph_wdata   <= 24'd0;
            rect_we       <= 1'b0;
            rect_waddr    <= 5'd0;
            rect_wdata    <= 27'd0;
            refresh_req   <= 1'b0;
            s_screen <= 4'd0;
            s_mkind  <= 2'd0;
            s_cmd    <= 8'd0;
            s_light  <= 2'd0;
            s_fan    <= 2'd0;
            s_scene  <= 2'd0;
            s_socket <= 1'b0;
            s_mute   <= 1'b0;
            s_kind   <= 1'b0;
            s_silent <= 3'd0;
            s_sel    <= 3'd0;
            s_edit_en <= 1'b0;
            s_edit_h  <= 8'd0;
            s_edit_m  <= 8'd0;
            s_edit_s  <= 8'd0;
            s_edit_sc <= 2'd0;
            s_cnt_sec <= 4'd0;
            s_cnt_sc  <= 2'd0;
            s_cal_h   <= 8'd0;
            s_cal_m   <= 8'd0;
            s_cal_s   <= 8'd0;
        end else begin
            glyph_we    <= 1'b0;
            rect_we     <= 1'b0;
            refresh_req <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if ((first_update || field_vec != field_shadow) &&
                        !render_busy && !display_busy) begin
                        s_screen <= screen_id;
                        s_mkind  <= manual_kind;
                        s_cmd    <= last_voice_cmd;
                        s_light  <= light_level;
                        s_fan    <= fan_level;
                        s_socket <= socket_on;
                        s_mute   <= mute;
                        s_kind   <= confirm_kind;
                        s_silent <= silent_sec;
                        s_sel    <= confirm_sel;
                        s_scene  <= scene;
                        s_edit_en <= rtc_edit_enable_s;
                        s_edit_h  <= rtc_edit_hour_s;
                        s_edit_m  <= rtc_edit_min_s;
                        s_edit_s  <= rtc_edit_sec_s;
                        s_edit_sc <= rtc_edit_scene_s;
                        s_cnt_sec <= rtc_countdown_sec_s;
                        s_cnt_sc  <= rtc_countdown_scene_s;
                        s_cal_h   <= rtc_cal_hour_s;
                        s_cal_m   <= rtc_cal_min_s;
                        s_cal_s   <= rtc_cal_sec_s;
                        field_pending <= field_vec;
                        ridx     <= 5'd0;
                        state    <= ST_RECT;
                    end
                end

                ST_RECT: begin
                    rect_we    <= 1'b1;
                    rect_waddr <= ridx;
                    rect_wdata <= rect_item(ridx);
                    if (ridx >= ({2'd0, rect_cnt} - 5'd1)) begin
                        gidx  <= 5'd0;
                        state <= ST_GLY;
                    end else begin
                        ridx  <= ridx + 5'd1;
                    end
                end

                ST_GLY: begin
                    glyph_we    <= 1'b1;
                    glyph_waddr <= {2'd0, gidx};
                    glyph_wdata <= glyph_item(gidx);
                    if (gidx >= (glyph_cnt - 5'd1)) begin
                        state <= ST_REQ;
                    end else begin
                        gidx  <= gidx + 5'd1;
                    end
                end

                ST_REQ: begin
                    refresh_req <= 1'b1;
                    state       <= ST_WAIT;
                end

                ST_WAIT: begin
                    if (render_done) begin
                        field_shadow <= field_pending;
                        first_update <= 1'b0;
                        state        <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
