# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_panel_storage/rst /tb_panel_storage/boot_done /tb_panel_storage/restore_valid /tb_panel_storage/restore_scene /tb_panel_storage/store_error } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W04.wcfg
run all
quit
