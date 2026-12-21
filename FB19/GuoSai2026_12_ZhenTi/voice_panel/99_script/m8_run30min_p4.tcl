# M8 P4 连续运行 30 分钟监测：VIO 计数（overlap / engine_runs / frame_uploads）
# 用法：vivado -mode batch -notrace -source 99_script/m8_run30min_p4.tcl
# 输出：06_evidence/M8_r15/P4/board/run30min.txt
# 判据：overlap 恒为 0；engine/frame 每 5 分钟增量约 300（1 次/s），且两者增量一致
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M8_r15/P4/board"
file mkdir $ev_dir
set fh [open "$out_dir/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$out_dir/${build_id}_top.bit"
set ltx "$out_dir/${build_id}_top.ltx"
if {![file exists $ltx]} {
    puts "ERROR: 缺少 $ltx（验收构建需 M8_UI_ILA）"
    exit 1
}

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
set p_ov  [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*overlap*"}] 0]
set p_eng [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*engine_runs*"}] 0]
set p_frm [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*frame_uploads*"}] 0]
if {$p_ov eq "" || $p_eng eq "" || $p_frm eq ""} {
    puts "ERROR: VIO 输入探针未找到"
    close_hw_manager
    exit 1
}

proc sample {vio p_ov p_eng p_frm tag} {
    refresh_hw_vio $vio
    set ov  [scan [get_property INPUT_VALUE $p_ov] %x]
    set eng [scan [get_property INPUT_VALUE $p_eng] %x]
    set frm [scan [get_property INPUT_VALUE $p_frm] %x]
    set ts  [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]
    puts "SAMPLE $tag time=$ts overlap=$ov engine_runs=$eng frame_uploads=$frm"
    return [list $ts $ov $eng $frm]
}

set rounds 6
set interval_ms 300000
set out_name "run30min.txt"
if {[llength $::argv] >= 1} { set rounds [lindex $::argv 0] }
if {[llength $::argv] >= 2} { set interval_ms [lindex $::argv 1] }
if {[llength $::argv] >= 3} { set out_name [lindex $::argv 2] }

set log [open "$ev_dir/$out_name" w]
puts $log "BUILD_ID=$build_id"
puts $log "START=[clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]"
set s0 [sample $vio $p_ov $p_eng $p_frm T0]
puts $log "T0 time=[lindex $s0 0] overlap=[lindex $s0 1] engine_runs=[lindex $s0 2] frame_uploads=[lindex $s0 3]"

set eng_prev [lindex $s0 2]
set frm_prev [lindex $s0 3]
set expected [expr {$interval_ms / 1000}]
puts $log "CONFIG rounds=$rounds interval_ms=$interval_ms expected_per_round=$expected"
set ok 1
for {set i 1} {$i <= $rounds} {incr i} {
    after $interval_ms
    set s [sample $vio $p_ov $p_eng $p_frm T$i]
    set ov  [lindex $s 1]
    set eng [lindex $s 2]
    set frm [lindex $s 3]
    set d_eng [expr {$eng - $eng_prev}]
    set d_frm [expr {$frm - $frm_prev}]
    puts $log "T$i time=[lindex $s 0] overlap=$ov engine_runs=$eng frame_uploads=$frm d_engine=$d_eng d_frame=$d_frm"
    if {$ov != 0 || [expr {abs($d_eng - $expected)}] > 30 || $d_eng != $d_frm} { set ok 0 }
    set eng_prev $eng
    set frm_prev $frm
}
set s_end [list [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}] [get_property INPUT_VALUE $p_ov] [get_property INPUT_VALUE $p_eng] [get_property INPUT_VALUE $p_frm]]
puts $log "END=[lindex $s_end 0]"
if {$ok} {
    puts $log "RUN30MIN: PASS overlap=0, engine/frame ~1/s, deltas matched"
    puts "RUN30MIN: PASS"
} else {
    puts $log "RUN30MIN: FAIL (见各行 overlap/delta)"
    puts "RUN30MIN: FAIL"
}
close $log
close_hw_manager
