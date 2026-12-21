# M7：关联 ltx 并列出 ILA 探针（不下载、不修改设计）
# 用法：$env:LTX_FILE="...top.ltx"; vivado -mode batch -source 99_script/hw_probes.tcl
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "未找到 JTAG target" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
if {![info exists ::env(LTX_FILE)]} { error "未设置 LTX_FILE" }
set ltx [file normalize $::env(LTX_FILE)]
if {![file exists $ltx]} { error "ltx 不存在: $ltx" }
set_property PROBES.FILE $ltx $dev
refresh_hw_device -update_hw_probes true $dev
puts "PROBES_FILE: $ltx"
set ilas [get_hw_ilas -of_objects $dev]
puts "HW_ILAS: $ilas"
foreach ila $ilas {
    puts "HW_ILA: $ila"
    foreach p [get_hw_probes -of_objects $ila] {
        puts "  HW_PROBE: $p"
    }
}
puts "PROBES_RESULT: PASS"
close_hw_manager
