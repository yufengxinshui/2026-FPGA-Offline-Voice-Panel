# 立即抓取一段 ILA 波形（不依赖触发条件，适用于验证当前档位/占空比）
# 用法：
#   只抓取（保持按键调好的档位）：$env:CAP_NAME="hw_level1"; vivado -mode batch -notrace -source 99_script/ila_capture_now.tcl
#   先下载再抓取（板子断电/未下载）：$env:DO_PROGRAM="1"; $env:CAP_NAME="hw_level0"; vivado ...
# 说明：默认使用 05_out/LATEST_BUILD.txt 指向的 Build ID，保证 bit/ltx 同批次

set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M1_r01/board"
set bid_file   "$out_dir/LATEST_BUILD.txt"

if {![file exists $bid_file]} {
    error "缺少 $bid_file，请先运行 build.tcl"
}
set fh [open $bid_file r]
set build_id [string trim [read $fh]]
close $fh

set bit "$out_dir/${build_id}_top.bit"
set ltx "$out_dir/${build_id}_top.ltx"
if {![file exists $ltx]} {
    error "缺少 $ltx"
}

set cap_name "cap_now"
if {[info exists ::env(CAP_NAME)] && $::env(CAP_NAME) ne ""} {
    set cap_name $::env(CAP_NAME)
}
# 默认只抓取、不重新下载，避免把按键调好的档位复位掉；
# 若板子断电或未下载，设置 DO_PROGRAM=1 先下载同批次 bit/ltx
set do_program 0
if {[info exists ::env(DO_PROGRAM)] && $::env(DO_PROGRAM) eq "1"} {
    set do_program 1
}
file mkdir $ev_dir

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev

set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
if {$do_program} {
    set_property PROGRAM.FILE $bit $dev
    refresh_hw_device -update_hw_probes false $dev
    program_hw_devices $dev
}
refresh_hw_device $dev
puts "DO_PROGRAM=$do_program"

set ila [lindex [get_hw_ilas] 0]
puts "ILA=$ila"
reset_hw_ila $ila
run_hw_ila $ila -trigger_now
wait_on_hw_ila $ila
set data [upload_hw_ila_data $ila]
write_hw_ila_data -force -csv_file "$ev_dir/${cap_name}.csv" $data
write_hw_ila_data -force -vcd_file "$ev_dir/${cap_name}.vcd" $data
puts "CAPTURE_OK name=$cap_name build=$build_id"
close_hw_manager
