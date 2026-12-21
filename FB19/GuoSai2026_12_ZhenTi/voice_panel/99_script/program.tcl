# Release 一键烧录：使用脚本同目录的 top.bit / top.ltx
# 用法：vivado -mode batch -notrace -source program.tcl
# 说明：可在任意目录执行；若同目录存在 vio.tcl，烧录后自动应用 VIO 设置

set script_dir [file dirname [file normalize [info script]]]
set bit_file   [file join $script_dir top.bit]
set ltx_file   [file join $script_dir top.ltx]
set vio_file   [file join $script_dir vio.tcl]

if {![file exists $bit_file]} {
    error "缺少 top.bit: $bit_file"
}
if {![file exists $ltx_file]} {
    error "缺少 top.ltx: $ltx_file"
}

open_hw_manager
connect_hw_server -allow_non_jtag

set targets [get_hw_targets]
if {[llength $targets] == 0} {
    error "未找到 JTAG target"
}
open_hw_target [lindex $targets 0]

set devices [get_hw_devices]
if {[llength $devices] == 0} {
    error "未找到 JTAG 器件"
}
set dev [lindex $devices 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

puts "PROGRAM_FILE: $bit_file"
puts "PROBES_FILE: $ltx_file"
set_property PROGRAM.FILE $bit_file $dev
set_property PROBES.FILE $ltx_file $dev
set_property FULL_PROBES.FILE $ltx_file $dev
program_hw_devices $dev
refresh_hw_device -update_hw_probes true $dev

if {[file exists $vio_file]} {
    puts "VIO_FILE: $vio_file"
    source $vio_file
}

puts "PROGRAM_RESULT: PASS"
close_hw_manager
