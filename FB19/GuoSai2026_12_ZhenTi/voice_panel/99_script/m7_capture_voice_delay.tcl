# M7 语音初始化抓取（延时立即触发）：下载后等待指定 ms 再抓 1.31ms 窗口
# 用法：$env:CAP_DELAY_MS="2700"; vivado -mode batch -source 99_script/m7_capture_voice_delay.tcl
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M7_r04/board"
set bid_file   "$out_dir/LATEST_BUILD.txt"
set fh [open $bid_file r]
set build_id [string trim [read $fh]]
close $fh
set bit "$out_dir/${build_id}_top.bit"
set ltx "$out_dir/${build_id}_top.ltx"
set delay_ms 2700
if {[info exists ::env(CAP_DELAY_MS)]} { set delay_ms $::env(CAP_DELAY_MS) }
file mkdir $ev_dir

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
set_property PROGRAM.FILE $bit $dev
refresh_hw_device -update_hw_probes false $dev
program_hw_devices $dev
refresh_hw_device -update_hw_probes true $dev
set ila [lindex [get_hw_ilas] 0]
puts "BUILD_ID=$build_id DELAY_MS=$delay_ms ILA=$ila"
after $delay_ms
reset_hw_ila $ila
run_hw_ila $ila -trigger_now
wait_on_hw_ila $ila
set data [upload_hw_ila_data $ila]
set name "voice_d${delay_ms}"
write_hw_ila_data -force -csv_file "$ev_dir/${name}.csv" $data
write_hw_ila_data -force -vcd_file "$ev_dir/${name}.vcd" $data
puts "CAPTURE_DONE $name"
close_hw_manager
