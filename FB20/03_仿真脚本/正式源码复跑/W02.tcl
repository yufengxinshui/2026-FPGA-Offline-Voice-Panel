# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_submit_scene/light_level /tb_submit_scene/fan_level /tb_submit_scene/socket_on /tb_submit_scene/scene_busy /tb_submit_scene/save_valid } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W02.wcfg
run all
quit
