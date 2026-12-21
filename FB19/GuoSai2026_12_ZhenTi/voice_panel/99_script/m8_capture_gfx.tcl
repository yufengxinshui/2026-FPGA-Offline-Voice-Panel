# M8 P1 上板 ILA 抓取：display_busy / engine_busy 互锁
# 用法：vivado -mode batch -notrace -source 99_script/m8_capture_gfx.tcl
# 输出：06_evidence/M8_r15/P1/board/ila_*.csv / .vcd / ila_summary.txt
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M8_r15/P1/board"
set fh [open "$out_dir/LATEST_BUILD.txt" r]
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
set fh [open "$ev_dir/ila_summary.txt" w]
puts $fh "BUILD_ID=$build_id"
foreach p [get_hw_probes -of_objects $ila] {
    puts "PROBE: $p WIDTH=[get_property WIDTH $p] MAP=[get_property MAP $p]"
    puts $fh "PROBE: $p WIDTH=[get_property WIDTH $p] MAP=[get_property MAP $p]"
}

# 2bit 总线 probe0 = {display_busy, engine_busy}
set trig [lindex [get_hw_probes -of_objects $ila -filter {WIDTH == 2}] 0]
if {$trig eq ""} {
    puts "ERROR: 未找到 2bit 触发探针"
    close $fh
    close_hw_manager
    exit 1
}
puts "TRIG=$trig MAP=[get_property MAP $trig]"
puts $fh "TRIG=$trig MAP=[get_property MAP $trig]"

proc capture {ila trig name value} {
    set_property TRIGGER_COMPARE_VALUE $value $trig
    reset_hw_ila $ila
    run_hw_ila $ila
    if {[catch {wait_on_hw_ila -timeout 20 $ila} e]} {
        puts "CAPTURE $name TIMEOUT: $e"
        return 0
    }
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file [file join $::ev_dir "${name}.csv"] $data
    write_hw_ila_data -force -vcd_file [file join $::ev_dir "${name}.vcd"] $data
    puts "CAPTURE $name DONE"
    return 1
}

# bit1=display_busy, bit0=engine_busy
# 1) display_busy=1 且 engine_busy=0
set ok1 [capture $ila $trig "ila_display_busy" eq2'b10]
# 2) engine_busy=1 且 display_busy=0
set ok2 [capture $ila $trig "ila_engine_busy" eq2'b01]
# 3) 同时为 1（互锁违规）
set ok3 [capture $ila $trig "ila_overlap_violation" eq2'b11]

puts $fh "RESULT display_busy_capture=$ok1"
puts $fh "RESULT engine_busy_capture=$ok2"
puts $fh "RESULT overlap_trigger=$ok3 (0 = no violation observed)"
if {$ok3 == 0} {
    puts $fh "INTERLOCK: PASS (no display_busy & engine_busy overlap)"
} else {
    puts $fh "INTERLOCK: FAIL (captured overlap)"
}
close $fh
puts "ILA_GFX_DONE"
close_hw_manager
