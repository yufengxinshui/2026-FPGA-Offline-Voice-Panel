# 临时诊断：读取 VIO probe_in（Vivado 2020.2 用 PROBE_INn 属性）
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "未找到 JTAG target" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

foreach v [get_hw_vios -of_objects $dev] {
    refresh_hw_vio -verbose $v
    puts "VIO: $v"
    foreach i {0 1 2} {
        if {[catch {set val [get_property PROBE_IN$i $v]} e]} {
            puts "  PROBE_IN$i = ERR: $e"
        } else {
            puts "  PROBE_IN$i = $val"
        }
    }
}
puts "RTC_DBG_DONE"
close_hw_manager
