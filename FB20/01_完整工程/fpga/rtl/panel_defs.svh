`ifndef PANEL_DEFS_SVH
`define PANEL_DEFS_SVH
`define CMD_WAKE         6'd1
`define CMD_LIGHT_ON     6'd2
`define CMD_LIGHT_OFF    6'd3
`define CMD_LIGHT_UP     6'd4
`define CMD_LIGHT_DOWN   6'd5
`define CMD_FAN_ON       6'd6
`define CMD_FAN_OFF      6'd7
`define CMD_FAN_UP       6'd8
`define CMD_FAN_DOWN     6'd9
`define CMD_SOCKET_ON    6'd10
`define CMD_SOCKET_OFF   6'd11
`define CMD_SLEEP        6'd12
`define CMD_NORMAL       6'd13
`define CMD_AWAY         6'd14
`define CMD_CLOSE        6'd15
`define CMD_CANCEL       6'd16
`define CMD_MUTE_TOGGLE  6'd17
`define CMD_UNRECOGNIZED 6'd18
`define CMD_VOICE_FAULT  6'd19
`define CMD_SOCKET_TOGGLE 6'd20

`define CMD_OPEN         6'd21
`define CMD_CONFIRM      6'd22
`define CMD_ONE          6'd23
`define CMD_TWO          6'd24
`define CMD_THREE        6'd25

`define CMD_LIGHT_SET    6'd26
`define CMD_FAN_SET      6'd27
`define CMD_LIGHT_1      6'd28
`define CMD_LIGHT_2      6'd29
`define CMD_LIGHT_3      6'd30
`define CMD_FAN_1        6'd31
`define CMD_FAN_2        6'd32
`define CMD_FAN_3        6'd33

// 网页/键盘配置命令：切换“常驻（免唤醒）”与“需要唤醒”两种语音状态。
`define CMD_WAKE_MODE    6'd57
`define CMD_ALWAYS_ON    6'd58
`define CMD_WAKE_NEEDED  6'd59
`define CMD_SPEECH_TOGGLE 6'd60
`define CMD_SPEECH_OFF   6'd61
`define CMD_SPEECH_ON    6'd62
`define CMD_BRIGHTNESS   6'd63
`define CMD_UNSUPPORTED  7'd73

// 唤醒词只进入唤醒控制，不允许直接执行设备动作。
`define VALID_VOICE_CODE(code) (((code) >= `CMD_WAKE && (code) <= `CMD_MUTE_TOGGLE) || \
                                ((code) >= `CMD_OPEN && (code) <= 7'd73))

`define SCENE_NORMAL 2'd0
`define SCENE_SLEEP  2'd1
`define SCENE_AWAY   2'd2
// 场景打包由低到高依次为普通、睡眠、离家；每组依次为静音、插座、两位风扇档、两位灯档。
`define PANEL_FACTORY_PROFILES 88'h5115044a19c192002080c5

`define UI_HOME        4'd0
`define UI_OK          4'd1
`define UI_CONFIRM     4'd2
`define UI_MANUAL      4'd3
`define UI_UNKNOWN     4'd4
`define UI_QUIET       4'd5
`define UI_VOICE_FAULT 4'd6
`define UI_BUSY        4'd7
`define UI_CANCELLED   4'd8
`define UI_NO_ACTION   4'd9
`define UI_SCHEDULED   4'd10
`define UI_WAIT_NUMBER  4'd11
`define UI_BAD_LEVEL    4'd12
`define UI_PARAM_TIMEOUT 4'd13
`define UI_UNSUPPORTED 4'd14
`endif
