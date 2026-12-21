# 指定 Build 下载 + 应用 VIO 工作点（A/B 对比用）
# 用法：vivado -mode batch -source 99_script/m7_program_build_vio.tcl -tclargs <build_id> <mic> <vad> <b4> <b7>
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set build_id [lindex $argv 0]
set mic [lindex $argv 1]
set vad [lindex $argv 2]
set b4  [lindex $argv 3]
set b7  [lindex $argv 4]
if {$build_id eq ""} { error "缺少 build_id" }
foreach v {mic vad b4 b7} {
    set raw [string toupper [string trim [set $v]]]
    regsub {^0X} $raw "" raw
    if {[string length $raw] == 1} { set raw "0$raw" }
    set $v $raw
}
set bit "$root/05_out/${build_id}_top.bit"
set ltx "$root/05_out/${build_id}_top.ltx"
puts "PROGRAM_BUILD=$build_id mic=$mic vad=$vad b4=$b4 b7=$b7"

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
if {$vio ne ""} {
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
    puts "VIO_APPLIED mic=[get_property OUTPUT_VALUE $p_mic] vad=[get_property OUTPUT_VALUE $p_vad] b4=[get_property OUTPUT_VALUE $p_b4] b7=[get_property OUTPUT_VALUE $p_b7]"
} else {
    puts "NO_VIO（该构建无 VIO，参数为固化值）"
}
puts "PROGRAM_BUILD_DONE"
close_hw_manager
