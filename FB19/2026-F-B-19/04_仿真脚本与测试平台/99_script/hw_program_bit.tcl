# M7：下载指定 bit 到当前 JTAG 器件（BIT_FILE 由环境变量传入）
# 用法：$env:BIT_FILE="...top.bit"; vivado -mode batch -source 99_script/hw_program_bit.tcl
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "未找到 JTAG target" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

if {![info exists ::env(BIT_FILE)]} { error "未设置 BIT_FILE" }
set bit [file normalize $::env(BIT_FILE)]
if {![file exists $bit]} { error "bit 不存在: $bit" }
puts "PROGRAM_FILE: $bit"
set_property PROGRAM.FILE $bit $dev
if {[info exists ::env(LTX_FILE)]} {
    set ltx [file normalize $::env(LTX_FILE)]
    if {[file exists $ltx]} {
        set_property PROBES.FILE $ltx $dev
        puts "PROBES_FILE: $ltx"
    } else {
        puts "WARN: LTX_FILE 不存在: $ltx"
    }
}
program_hw_devices $dev
refresh_hw_device -update_hw_probes true $dev
puts "PROGRAM_DONE: $bit"
set ilas [get_hw_ilas -of_objects $dev]
puts "HW_ILAS: $ilas"
foreach ila $ilas {
    puts "HW_ILA: $ila"
    foreach p [get_hw_probes -of_objects $ila] {
        puts "  HW_PROBE: $p"
    }
}
puts "PROGRAM_RESULT: PASS"
close_hw_manager
