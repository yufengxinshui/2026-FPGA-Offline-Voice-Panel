# 一键：下载最新 bit + 应用 VIO 工作点（掉电重启后用）
# 用法：vivado -mode batch -notrace -source 99_script/m7_program_and_vio.tcl -tclargs <mic> <vad> <b4> <b7>
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set fh [open "$root/05_out/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$root/05_out/${build_id}_top.bit"
set ltx "$root/05_out/${build_id}_top.ltx"

if {[llength $argv] < 4} { error "用法: -tclargs <mic> <vad> <b4> <b7>" }
set mic [lindex $argv 0]
set vad [lindex $argv 1]
set b4  [lindex $argv 2]
set b7  [lindex $argv 3]
foreach v {mic vad b4 b7} {
    set raw [string toupper [string trim [set $v]]]
    regsub {^0X} $raw "" raw
    if {[string length $raw] == 1} { set raw "0$raw" }
    set $v $raw
}
puts "PROGRAM_VIO build=$build_id mic=$mic vad=$vad b4=$b4 b7=$b7"

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
refresh_hw_device -update_hw_probes true $dev

set vio [lindex [get_hw_vios] 0]
if {$vio eq ""} { error "未找到 VIO" }
set p_mic   [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*mic*"}] 0]
set p_b4    [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*vad_start*"}] 0]
set p_vad   [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*vad*" && NAME !~ "*start*"}] 0]
set p_b7    [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*pass*"}] 0]
set p_apply [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*apply*"}] 0]

set_property OUTPUT_VALUE $mic $p_mic
set_property OUTPUT_VALUE $vad $p_vad
set_property OUTPUT_VALUE $b4  $p_b4
set_property OUTPUT_VALUE $b7  $p_b7
commit_hw_vio $vio
after 100
set_property OUTPUT_VALUE 1 $p_apply
commit_hw_vio $vio
after 200
set_property OUTPUT_VALUE 0 $p_apply
commit_hw_vio $vio
after 200
puts "PROGRAM_VIO_APPLIED mic=[get_property OUTPUT_VALUE $p_mic] vad=[get_property OUTPUT_VALUE $p_vad] b4=[get_property OUTPUT_VALUE $p_b4] b7=[get_property OUTPUT_VALUE $p_b7]"
puts "PROGRAM_VIO_DONE"
close_hw_manager
