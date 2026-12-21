`ifndef DEVICE_FEEDBACK_SVH
`define DEVICE_FEEDBACK_SVH

// 设备反馈适配器共用的状态和故障原因编码。
`define FB_UNAVAILABLE 3'd0
`define FB_OFF         3'd1
`define FB_STARTING    3'd2
`define FB_RUNNING     3'd3
`define FB_FAULT       3'd4

`define FB_REASON_NONE  4'd0
`define FB_NO_START     4'd1
`define FB_LOST_MOTION  4'd2

`endif
