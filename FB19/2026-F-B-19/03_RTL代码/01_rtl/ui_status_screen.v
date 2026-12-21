`timescale 1ns / 1ps
// M8 P3 主页面（2026-11-28 改版）：按用户要求调整底栏与状态栏
// 版式：
//   状态栏 0-11：HH:MM:SS（冒号=2 个点，左右各 2px 间距）、顶栏中央语音模态（降噪/灵敏，x=52/64）、
//                场景文字 x=102/114、手动锁 x=90
//   设备行1 12-31 / 设备行2 32-51：图标 + 12x12 文案（图标顶部已削低一层）
//   底栏 52-63：唤醒模式（麦克风 + 指令/唤醒）、最近语音回显（时钟图标 + 4 字），内容贴屏幕下缘
// 显示列表：3 条矩形（竖线 + 2 个可选标记点）+ 33 条字形，各列表最后一条 last=1
module ui_status_screen (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [1:0]  scene,          // 0 普通 / 1 睡眠 / 2 离家
    input  wire [1:0]  light_level,    // 0 关 / 1 中档 / 2 亮档
    input  wire [1:0]  fan_level,      // 0 关 / 1 低速 / 2 高速
    input  wire        socket_on,
    input  wire        mute,
    input  wire [7:0]  rtc_hour_bcd,
    input  wire [7:0]  rtc_min_bcd,
    input  wire [7:0]  rtc_sec_bcd,
    input  wire        lock_on,        // 手动模式锁图标
    input  wire        wake_mode,      // 0 直接指令 / 1 唤醒词增强
    input  wire        voice_mode,     // 1 降噪 / 0 灵敏
    input  wire        voice_off,      // 1 语音通道关闭
    input  wire [7:0]  last_voice_cmd, // 最近一条语音指令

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

    // 小字编码（与 font_rom_12x12 一致）
    localparam [6:0] C_SPACE = 7'h00;
    localparam [6:0] C_0     = 7'h01;
    localparam [6:0] C_COLON = 7'h0B;
    localparam [6:0] C_PU    = 7'h10;
    localparam [6:0] C_TONG  = 7'h11;
    localparam [6:0] C_SHUI  = 7'h12;
    localparam [6:0] C_MIAN  = 7'h13;
    localparam [6:0] C_LI    = 7'h14;
    localparam [6:0] C_JIA   = 7'h15;
    localparam [6:0] C_DENG  = 7'h16;
    localparam [6:0] C_ZHONG = 7'h17;
    localparam [6:0] C_DANG  = 7'h18;
    localparam [6:0] C_LIANG = 7'h19;
    localparam [6:0] C_GUAN  = 7'h1A;
    localparam [6:0] C_FENG  = 7'h1B;
    localparam [6:0] C_SHAN  = 7'h1C;
    localparam [6:0] C_DI    = 7'h1D;
    localparam [6:0] C_SU    = 7'h1E;
    localparam [6:0] C_GAO   = 7'h1F;
    localparam [6:0] C_DUAN  = 7'h20;
    localparam [6:0] C_LING  = 7'h21;
    localparam [6:0] C_XIANG = 7'h23;
    localparam [6:0] C_JING  = 7'h24;
    localparam [6:0] C_YIN   = 7'h25;
    localparam [6:0] C_DAI   = 7'h26;
    localparam [6:0] C_JI    = 7'h27;
    localparam [6:0] C_LIAN  = 7'h2C;
    localparam [6:0] C_ZHI    = 7'h2E;
    localparam [6:0] C_LING2 = 7'h2F;
    localparam [6:0] C_QUE   = 7'h33;
    localparam [6:0] C_REN   = 7'h34;
    localparam [6:0] C_DA    = 7'h35;
    localparam [6:0] C_KAI   = 7'h36;
    localparam [6:0] C_CUN   = 7'h3F;
    localparam [6:0] C_CHU   = 7'h40;
    localparam [6:0] C_YI_D  = 7'h41;
    localparam [6:0] C_CHANG2= 7'h42;
    localparam [6:0] C_YI    = 7'h43;
    localparam [6:0] C_QU    = 7'h44;
    localparam [6:0] C_XIAO  = 7'h45;
    localparam [6:0] C_CHA   = 7'h4C;
    localparam [6:0] C_ZUO   = 7'h4D;
    localparam [6:0] C_MO    = 7'h2A;
    localparam [6:0] C_SHI_M = 7'h2B;
    localparam [6:0] C_HUAN  = 7'h55;  // 唤（新增字模）
    localparam [6:0] C_XING_W= 7'h56;  // 醒（新增字模）
    localparam [6:0] C_LING_M= 7'h57;  // 灵（语音模态）
    localparam [6:0] C_MIN   = 7'h58;  // 敏（语音模态）
    localparam [6:0] C_JIANG = 7'h59;  // 降（语音模态）
    localparam [6:0] C_ZAO   = 7'h5A;  // 噪（语音模态）

    // 图标编码
    localparam [6:0] IC_MIC  = 7'h55;  // 10x10
    localparam [6:0] IC_LOCK = 7'h56;  // 10x10
    localparam [6:0] IC_HIST = 7'h54;  // 12x12 最近语音
    localparam [6:0] IC_BULB = 7'h00;  // 20x20
    localparam [6:0] IC_PLUG = 7'h01;
    localparam [6:0] IC_BELL = 7'h02;
    localparam [6:0] IC_FAN  = 7'h07;

    localparam [2:0] ST_IDLE = 3'd0;
    localparam [2:0] ST_RECT = 3'd1;
    localparam [2:0] ST_GLY  = 3'd2;
    localparam [2:0] ST_REQ  = 3'd3;
    localparam [2:0] ST_WAIT = 3'd4;

    reg [2:0]  state;
    reg [5:0]  gidx;
    reg [1:0]  ridx;
    reg        first_update;
    reg [43:0] field_shadow;
    reg [43:0] field_pending;

    // 字段快照
    reg [1:0]  s_scene, s_light, s_fan;
    reg        s_socket, s_mute, s_lock, s_wake, s_voice, s_voff;
    reg [7:0]  s_hour, s_min, s_sec, s_cmd;

    wire [43:0] field_vec = {scene, light_level, fan_level, socket_on, mute,
                             lock_on, wake_mode, voice_mode, voice_off, last_voice_cmd,
                             rtc_hour_bcd, rtc_min_bcd, rtc_sec_bcd};

    // 文案转码
    reg [6:0] scene_c0, scene_c1;
    reg [6:0] light_c0, light_c1;
    reg [6:0] fan_c0, fan_c1;
    reg [6:0] sock_c0, sock_c1;
    reg [6:0] bell_c0, bell_c1;
    reg [6:0] wake_c0, wake_c1;
    reg [6:0] voice_c0, voice_c1;
    reg [6:0] echo0, echo1, echo2, echo3;

    always @(*) begin
        case (s_scene)
            2'd1:    begin scene_c0 = C_SHUI; scene_c1 = C_MIAN; end
            2'd2:    begin scene_c0 = C_LI;   scene_c1 = C_JIA;  end
            default: begin scene_c0 = C_PU;   scene_c1 = C_TONG; end
        endcase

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

        // 唤醒模式：1=增强（唤醒词），0=直接指令
        if (s_wake)   begin wake_c0 = C_HUAN; wake_c1 = C_XING_W; end
        else          begin wake_c0 = C_ZHI;  wake_c1 = C_LING2;  end

        // 语音模态（顶栏中央）：1=降噪，0=灵敏
        if (s_voice)  begin voice_c0 = C_JIANG; voice_c1 = C_ZAO;  end
        else          begin voice_c0 = C_LING_M; voice_c1 = C_MIN; end

        // 最近一条语音指令回显（4 字，优先显示指令原文；缺字词用执行后状态）
        echo0 = C_SPACE; echo1 = C_SPACE; echo2 = C_SPACE; echo3 = C_SPACE;
        case (s_cmd)
            8'h01: begin echo0 = C_DA;   echo1 = C_KAI;  echo2 = C_DENG; end
            8'h02: begin echo0 = C_GUAN; echo1 = C_DENG; end
            8'h03, 8'h04: begin
                echo0 = C_DENG; echo1 = light_c0; echo2 = light_c1;
            end
            8'h05: begin echo0 = C_DA;   echo1 = C_KAI;  echo2 = C_FENG; echo3 = C_SHAN; end
            8'h06: begin echo0 = C_GUAN; echo1 = C_FENG; echo2 = C_SHAN; end
            8'h07, 8'h08: begin
                echo0 = C_FENG; echo1 = C_SHAN; echo2 = fan_c0; echo3 = fan_c1;
            end
            8'h09: begin echo0 = C_DA;   echo1 = C_KAI;  echo2 = C_CHA; echo3 = C_ZUO; end
            8'h0A: begin echo0 = C_GUAN; echo1 = C_CHA;  echo2 = C_ZUO; end
            8'h0B: begin echo0 = C_PU;   echo1 = C_TONG; echo2 = C_MO; echo3 = C_SHI_M; end
            8'h0C: begin echo0 = C_SHUI; echo1 = C_MIAN; echo2 = C_MO; echo3 = C_SHI_M; end
            8'h0D: begin echo0 = C_LI;   echo1 = C_JIA;  echo2 = C_MO; echo3 = C_SHI_M; end
            8'h0E: begin echo0 = C_JING; echo1 = C_YIN; end
            8'h0F: begin echo0 = C_QU; echo1 = C_XIAO; echo2 = C_JING; echo3 = C_YIN; end
            8'h10: begin echo0 = C_GUAN; end
            8'h11: begin echo0 = C_DA; echo1 = C_KAI; end
            8'h12: begin echo0 = C_QUE; echo1 = C_REN; end
            8'h13: begin echo0 = C_QU; echo1 = C_XIAO; end
            default: ;
        endcase
    end

    // 字形槽位：{last, x[6:0], y[5:0], size[2:0], code[6:0]}
    function [23:0] glyph_item;
        input [5:0] it;
        reg [23:0] v;
        begin
            case (it)
                5'd0:  v = {1'b0, 7'd3,   6'd2,  3'd0, C_0 + {3'd0, s_hour[7:4]}};
                5'd1:  v = {1'b0, 7'd9,   6'd2,  3'd0, C_0 + {3'd0, s_hour[3:0]}};
                5'd2:  v = {1'b0, 7'd15,  6'd2,  3'd0, C_COLON};
                5'd3:  v = {1'b0, 7'd17,  6'd2,  3'd0, C_0 + {3'd0, s_min[7:4]}};
                5'd4:  v = {1'b0, 7'd23,  6'd2,  3'd0, C_0 + {3'd0, s_min[3:0]}};
                5'd5:  v = {1'b0, 7'd29,  6'd2,  3'd0, C_COLON};
                5'd6:  v = {1'b0, 7'd31,  6'd2,  3'd0, C_0 + {3'd0, s_sec[7:4]}};
                5'd7:  v = {1'b0, 7'd37,  6'd2,  3'd0, C_0 + {3'd0, s_sec[3:0]}};
                5'd8:  v = {1'b0, 7'd102, 6'd0,  3'd2, scene_c0};
                5'd9:  v = {1'b0, 7'd114, 6'd0,  3'd2, scene_c1};
                5'd10: v = {1'b0, 7'd8,   6'd12, 3'd4, IC_BULB};
                5'd11: v = {1'b0, 7'd30,  6'd16, 3'd2, light_c0};
                5'd12: v = {1'b0, 7'd42,  6'd16, 3'd2, light_c1};
                5'd13: v = {1'b0, 7'd76,  6'd12, 3'd4, IC_FAN};
                5'd14: v = {1'b0, 7'd98,  6'd16, 3'd2, fan_c0};
                5'd15: v = {1'b0, 7'd110, 6'd16, 3'd2, fan_c1};
                5'd16: v = {1'b0, 7'd8,   6'd32, 3'd4, IC_PLUG};
                5'd17: v = {1'b0, 7'd30,  6'd36, 3'd2, sock_c0};
                5'd18: v = {1'b0, 7'd42,  6'd36, 3'd2, sock_c1};
                5'd19: v = {1'b0, 7'd76,  6'd32, 3'd4, IC_BELL};
                5'd20: v = {1'b0, 7'd98,  6'd36, 3'd2, bell_c0};
                5'd21: v = {1'b0, 7'd110, 6'd36, 3'd2, bell_c1};
                5'd22: v = {1'b0, 7'd90,  6'd1,  3'd1, s_lock ? IC_LOCK : C_SPACE};
                5'd23: v = {1'b0, 7'd5,   6'd53, 3'd1, IC_MIC};
                5'd24: v = {1'b0, 7'd17,  6'd52, 3'd2, wake_c0};
                5'd25: v = {1'b0, 7'd29,  6'd52, 3'd2, wake_c1};
                5'd26: v = {1'b0, 7'd64,  6'd52, 3'd2, IC_HIST};
                5'd27: v = {1'b0, 7'd78,  6'd52, 3'd2, echo0};
                5'd28: v = {1'b0, 7'd90,  6'd52, 3'd2, echo1};
                5'd29: v = {1'b0, 7'd102, 6'd52, 3'd2, echo2};
                5'd30: v = {1'b0, 7'd114, 6'd52, 3'd2, echo3};
                6'd31: v = {1'b0, 7'd52,  6'd0,  3'd2, voice_c0};
                6'd32: v = {1'b1, 7'd64,  6'd0,  3'd2, voice_c1};
                default: v = 24'd0;
            endcase
            glyph_item = v;
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            gidx          <= 5'd0;
            ridx          <= 2'd0;
            first_update  <= 1'b1;
            field_shadow  <= 44'd0;
            field_pending <= 44'd0;
            glyph_we      <= 1'b0;
            glyph_waddr   <= 7'd0;
            glyph_wdata   <= 24'd0;
            rect_we       <= 1'b0;
            rect_waddr    <= 5'd0;
            rect_wdata    <= 27'd0;
            refresh_req   <= 1'b0;
            s_scene <= 2'd0; s_light <= 2'd0; s_fan <= 2'd0;
            s_socket <= 1'b0; s_mute <= 1'b0; s_lock <= 1'b0; s_wake <= 1'b0; s_voice <= 1'b1;
            s_voff <= 1'b0;
            s_hour <= 8'd0; s_min <= 8'd0; s_sec <= 8'd0; s_cmd <= 8'd0;
        end else begin
            glyph_we    <= 1'b0;
            rect_we     <= 1'b0;
            refresh_req <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if ((first_update || field_vec != field_shadow) && !render_busy && !display_busy) begin
                        s_scene  <= scene;
                        s_light  <= light_level;
                        s_fan    <= fan_level;
                        s_socket <= socket_on;
                        s_mute   <= mute;
                        s_lock   <= lock_on;
                        s_wake   <= wake_mode;
                        s_voice  <= voice_mode;
                        s_voff   <= voice_off;
                        s_cmd    <= last_voice_cmd;
                        s_hour   <= rtc_hour_bcd;
                        s_min    <= rtc_min_bcd;
                        s_sec    <= rtc_sec_bcd;
                        field_pending <= field_vec;
                        gidx     <= 5'd0;
                        ridx     <= 2'd0;
                        state    <= ST_RECT;
                    end
                end

                ST_RECT: begin
                    // 0：竖分割线；1：底栏「指令/待机」右下角单像素点（s_voff=1 时显示）
                    rect_we    <= 1'b1;
                    rect_waddr <= {3'd0, ridx};
                    case (ridx)
                        2'd0:    rect_wdata <= {1'b0, 7'd64, 6'd14, 7'd1, 6'd36};
                        2'd1:    rect_wdata <= s_voff ? {1'b1, 7'd43, 6'd62, 7'd1, 6'd1}
                                                       : {1'b1, 7'd43, 6'd62, 7'd0, 6'd0};
                        default: rect_wdata <= {1'b1, 7'd43, 6'd62, 7'd0, 6'd0};
                    endcase
                    if (ridx >= 2'd2) begin
                        ridx  <= 2'd0;
                        state <= ST_GLY;
                    end else begin
                        ridx  <= ridx + 2'd1;
                    end
                end

                ST_GLY: begin
                    glyph_we    <= 1'b1;
                    glyph_waddr <= {1'b0, gidx};
                    glyph_wdata <= glyph_item(gidx);
                    if (gidx >= 6'd32) begin
                        state <= ST_REQ;
                    end else begin
                        gidx  <= gidx + 6'd1;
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
