# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_metric_debounce/contact /tb_metric_debounce/key_valid /tb_metric_debounce/accepted } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W09.wcfg
open_vcd W09.vcd
foreach n { /tb_metric_debounce/contact /tb_metric_debounce/key_valid /tb_metric_debounce/accepted } { log_vcd [get_objects $n] }
run all
close_vcd
quit
