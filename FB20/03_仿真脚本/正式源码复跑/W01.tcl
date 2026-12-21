# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_priority/key_valid /tb_priority/key_is_web /tb_priority/voice_valid /tb_priority/key_cmd /tb_priority/voice_cmd /tb_priority/light_level /tb_priority/fan_level /tb_priority/ui_status } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W01.wcfg
run all
quit
