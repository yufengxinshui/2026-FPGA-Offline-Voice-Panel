# M7 语音初始化抓取：下载后等 ILA 武装，CS 低电平触发；用于抓 LD3320 初始化 SPI
# 用法：vivado -mode batch -notrace -source 99_script/m7_capture_voice_init.tcl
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
file mkdir $ev_dir
puts "BUILD_ID=$build_id"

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
puts "ILA=$ila"
foreach p [get_hw_probes -of_objects $ila] { puts "  PROBE: $p" }

# SCK 上升沿触发（更可靠，避免复位期间 CS 电平误触发）
set sck_probe [get_hw_probes -of_objects $ila -filter {NAME =~ "*ld3320_sck*"}]
puts "SCK_PROBE=$sck_probe"
if {[llength $sck_probe] > 0} {
    set_property TRIGGER_COMPARE_VALUE eq1'b1 [lindex $sck_probe 0]
    puts "SCK_TRIGGER=[get_property TRIGGER_COMPARE_VALUE [lindex $sck_probe 0]]"
}
reset_hw_ila $ila
run_hw_ila $ila
if {[catch {wait_on_hw_ila -timeout 10 $ila} err]} {
    puts "WAIT_ERR: $err"
}
set data [upload_hw_ila_data $ila]
write_hw_ila_data -force -csv_file "$ev_dir/voice_init.csv" $data
write_hw_ila_data -force -vcd_file "$ev_dir/voice_init.vcd" $data
puts "VOICE_INIT_CAPTURE_DONE build=$build_id"
close_hw_manager
