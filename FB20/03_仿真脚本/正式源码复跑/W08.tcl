# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_metric_pwm_voice/fan_pwm } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W08.wcfg
open_vcd W08.vcd
foreach n { /tb_metric_pwm_voice/fan_pwm } { log_vcd [get_objects $n] }
run all
close_vcd
quit
