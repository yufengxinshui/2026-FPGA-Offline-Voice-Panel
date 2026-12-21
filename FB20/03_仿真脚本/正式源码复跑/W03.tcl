# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_submit_guard/key_event /tb_submit_guard/active /tb_submit_guard/badge_hidden /tb_submit_guard/dut/left_ms } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W03.wcfg
run all
quit
