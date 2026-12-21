# 运行时设置 LD3320 调参参数（VIO）
# 用法：vivado -mode batch -notrace -source 99_script/m7_vio_set.tcl -tclargs <mic> <vad> <b4> <b7>
# 例：  ... -tclargs 0x3C 0x38 0x28 0x05
# 数值均为 0x 开头的 8bit 十六进制；脚本会自动打 apply 脉冲，约 0.2s 后新参数生效
set script_dir [file dirname [file normalize [info script]]]
set root [file normalize [file join $script_dir ..]]
set fh [open "$root/05_out/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set ltx "$root/05_out/${build_id}_top.ltx"
set bit "$root/05_out/${build_id}_top.bit"

if {[llength $argv] < 4} { error "用法: -tclargs <mic> <vad> <b4> <b7>" }
set mic [lindex $argv 0]
set vad [lindex $argv 1]
set b4  [lindex $argv 2]
set b7  [lindex $argv 3]
# VIO 属性要求纯十六进制字符串（2 字符，无 0x 前缀）
foreach v {mic vad b4 b7} {
    set raw [string toupper [string trim [set $v]]]
    regsub {^0X} $raw "" raw
    if {[string length $raw] == 1} { set raw "0$raw" }
    if {[string length $raw] != 2} { error "参数 $v=$raw 不是 8bit 十六进制" }
    set $v $raw
}
puts "VIO_SET build=$build_id mic=$mic vad=$vad b4=$b4 b7=$b7"

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
refresh_hw_device -update_hw_probes true $dev
set vio [lindex [get_hw_vios] 0]
if {$vio eq ""} { error "未找到 VIO，请确认已下载含 VIO 的构建" }
foreach p [get_hw_probes -of_objects $vio] { puts "VIO_PROBE: $p WIDTH=[get_property WIDTH $p]" }

set p_mic   [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*mic*"}] 0]
set p_b4    [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*vad_start*"}] 0]
set p_vad   [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*vad*" && NAME !~ "*start*"}] 0]
set p_b7    [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*pass*"}] 0]
set p_apply [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*apply*"}] 0]
puts "MAP mic=$p_mic vad=$p_vad b4=$p_b4 b7=$p_b7 apply=$p_apply"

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
puts "VIO_APPLIED mic=[get_property OUTPUT_VALUE $p_mic] vad=[get_property OUTPUT_VALUE $p_vad] b4=[get_property OUTPUT_VALUE $p_b4] b7=[get_property OUTPUT_VALUE $p_b7]"
puts "VIO_DONE"
close_hw_manager
