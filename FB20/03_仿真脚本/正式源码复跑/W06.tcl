# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_submit_compound/voice_valid /tb_submit_compound/voice_cmd /tb_submit_compound/dut/parameter_ms /tb_submit_compound/fan_level /tb_submit_compound/ui_status } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W06.wcfg
run all
quit
