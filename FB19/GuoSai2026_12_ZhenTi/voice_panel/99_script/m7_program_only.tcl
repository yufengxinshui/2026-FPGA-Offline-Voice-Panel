# 仅下载最新 Build 的 bit（不抓 ILA）：用于掉电/重启后恢复功能
set script_dir [file dirname [file normalize [info script]]]
set root [file normalize [file join $script_dir ..]]
set fh [open "$root/05_out/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$root/05_out/${build_id}_top.bit"
set ltx "$root/05_out/${build_id}_top.ltx"
if {![file exists $bit]} { puts "BIT_NOT_FOUND: $bit"; exit 1 }
puts "PROGRAM: $build_id"

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
if {[file exists $ltx]} {
    set_property PROBES.FILE $ltx $dev
    set_property FULL_PROBES.FILE $ltx $dev
}
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "PROGRAM_DONE"
close_hw_manager
