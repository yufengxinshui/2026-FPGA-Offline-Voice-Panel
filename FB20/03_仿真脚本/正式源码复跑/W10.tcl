# Current official RTL; native Vivado XSim wave data.
foreach n { /tb_calendar_i2c/pcf/scl /tb_calendar_i2c/pcf/sda /tb_calendar_i2c/pcf/clock_save /tb_calendar_i2c/pcf/clock_done /tb_calendar_i2c/pcf/calendar_valid /tb_calendar_i2c/pcf/rtc_date /tb_calendar_i2c/pcf/time_bcd /tb_calendar_i2c/pcf/scheduled_devices /tb_calendar_i2c/pcf/fan } {
  set s [get_objects $n]
  if {[llength $s] != 1} {error "missing signal $n"}
  log_wave $s
  add_wave $s
}
save_wave_config W10.wcfg
open_vcd W10.vcd
foreach n { /tb_calendar_i2c/pcf/scl /tb_calendar_i2c/pcf/sda /tb_calendar_i2c/pcf/clock_save /tb_calendar_i2c/pcf/clock_done /tb_calendar_i2c/pcf/calendar_valid /tb_calendar_i2c/pcf/rtc_date /tb_calendar_i2c/pcf/time_bcd /tb_calendar_i2c/pcf/scheduled_devices /tb_calendar_i2c/pcf/fan } { log_vcd [get_objects $n] }
run all
close_vcd
quit
