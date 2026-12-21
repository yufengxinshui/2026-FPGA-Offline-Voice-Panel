# M7 立即抓取 ILA（可先下载 LATEST_BUILD 的 bit/ltx）
# 用法：$env:DO_PROGRAM="1"; $env:CAP_NAME="m7_idle"; vivado -mode batch -source 99_script/m7_capture.tcl
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M7_r01/board"
set bid_file   "$out_dir/LATEST_BUILD.txt"
if {![file exists $bid_file]} { error "缺少 LATEST_BUILD.txt" }
set fh [open $bid_file r]
set build_id [string trim [read $fh]]
close $fh
set bit "$out_dir/${build_id}_top.bit"
set ltx "$out_dir/${build_id}_top.ltx"
if {![file exists $bit] || ![file exists $ltx]} { error "缺少 $build_id 的 bit/ltx" }

set cap_name "m7_cap"
if {[info exists ::env(CAP_NAME)] && $::env(CAP_NAME) ne ""} { set cap_name $::env(CAP_NAME) }
set do_program 0
if {[info exists ::env(DO_PROGRAM)] && $::env(DO_PROGRAM) eq "1"} { set do_program 1 }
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
puts "BUILD_ID=$build_id"
puts "DO_PROGRAM=$do_program"
set ila [lindex [get_hw_ilas] 0]
puts "ILA=$ila"
foreach p [get_hw_probes -of_objects $ila] { puts "  PROBE: $p" }
reset_hw_ila $ila
run_hw_ila $ila -trigger_now
wait_on_hw_ila $ila
set data [upload_hw_ila_data $ila]
write_hw_ila_data -force -csv_file "$ev_dir/${cap_name}.csv" $data
write_hw_ila_data -force -vcd_file "$ev_dir/${cap_name}.vcd" $data
puts "CAPTURE_OK name=$cap_name build=$build_id"
close_hw_manager
