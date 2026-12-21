# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_panel_schedule/rtc_sample /tb_panel_schedule/time_bcd /tb_panel_schedule/seconds_left /tb_panel_schedule/warning_beep /tb_panel_schedule/scheduled_valid /tb_panel_schedule/scheduled_scene } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W05.wcfg
run all
quit
