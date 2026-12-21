// Compatibility entry for the current OLED layout; old pixel expectations are in before_ui.zip.
`define OLED_DASHBOARD_MODULE tb_panel_oled
`define OLED_DASHBOARD_LABEL "tb_panel_oled"
`include "sim/tb_oled_dashboard.sv"
`undef OLED_DASHBOARD_MODULE
`undef OLED_DASHBOARD_LABEL
