# M8 P3 上板互锁计数读取：VIO 输入（overlap / engine_runs / frame_uploads）
# 用法：vivado -mode batch -notrace -source 99_script/m8_read_vio_p3.tcl
# 输出：06_evidence/M8_r15/P3/board/vio_interlock.txt
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M8_r15/P3/board"
set fh [open "$out_dir/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$out_dir/${build_id}_top.bit"
set ltx "$out_dir/${build_id}_top.ltx"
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
puts "BUILD_ID=$build_id"

set vio [lindex [get_hw_vios] 0]
foreach p [get_hw_probes -of_objects $vio] {
    puts "VIO_PROBE: $p WIDTH=[get_property WIDTH $p]"
}
set p_ov  [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*overlap*"}] 0]
set p_eng [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*engine_runs*"}] 0]
set p_frm [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*frame_uploads*"}] 0]
if {$p_ov eq "" || $p_eng eq "" || $p_frm eq ""} {
    puts "ERROR: VIO 输入探针未找到"
    close_hw_manager
    exit 1
}

after 5000
refresh_hw_vio $vio
set ov1  [get_property INPUT_VALUE $p_ov]
set eng1 [get_property INPUT_VALUE $p_eng]
set frm1 [get_property INPUT_VALUE $p_frm]
puts "T1 overlap=$ov1 engine_runs=$eng1 frame_uploads=$frm1"

after 5000
refresh_hw_vio $vio
set ov2  [get_property INPUT_VALUE $p_ov]
set eng2 [get_property INPUT_VALUE $p_eng]
set frm2 [get_property INPUT_VALUE $p_frm]
puts "T2 overlap=$ov2 engine_runs=$eng2 frame_uploads=$frm2"

set fh [open "$ev_dir/vio_interlock.txt" w]
puts $fh "BUILD_ID=$build_id"
puts $fh "T1 overlap=$ov1 engine_runs=$eng1 frame_uploads=$frm1"
puts $fh "T2 overlap=$ov2 engine_runs=$eng2 frame_uploads=$frm2"
if {[expr {$ov1 == 0 && $ov2 == 0 && $eng2 > $eng1 && $frm2 > $frm1}]} {
    puts $fh "INTERLOCK: PASS (overlap=0, engine/frame counters increasing)"
    puts "INTERLOCK: PASS"
} else {
    puts $fh "INTERLOCK: CHECK (overlap=$ov2, eng $eng1->$eng2, frame $frm1->$frm2)"
    puts "INTERLOCK: CHECK"
}
close $fh
puts "VIO_P3_DONE"
close_hw_manager
