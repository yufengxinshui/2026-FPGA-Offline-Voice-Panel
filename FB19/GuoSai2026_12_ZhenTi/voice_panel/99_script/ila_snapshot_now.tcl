# 只读快照：trigger_now 抓当前稳态电平（cfg_enable / valid / countdown / prewarn / scene_req）
# 不 reprogram、不 reset 板子；仅消费 ILA 缓冲
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "未找到 JTAG target" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261207_203918_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

set ila [get_hw_ilas -of_objects $dev]
puts "ILA: $ila"
puts "PROBES: [get_property NAME [get_hw_probes -of_objects $ila]]"
foreach p [get_hw_probes -of_objects $ila] {
    puts "  probe [get_property NAME $p] width=[get_property WIDTH $p]"
}

set outdir "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/06_evidence/rtc_dbg"
file mkdir $outdir

# 立即触发，抓稳态电平
if {[catch {run_hw_ila -trigger_now $ila} e]} { puts "RUN_ERR: $e" }
set n 0
foreach core $ila {
    while {[catch {set st [get_property CORE_STATUS $core]} e2] && $n < 60} {
        after 500
        incr n
    }
    puts "POLL_CORE_STATUS: [catch {get_property CORE_STATUS $core} r] -> $r"
}
if {[catch {set d [upload_hw_ila_data $ila]} e]} {
    puts "UPLOAD_FAIL: $e"
} else {
    write_hw_ila_data -csv_file "$outdir/snapshot_now.csv" $d
    puts "SNAPSHOT_CSV_WRITTEN"
}
close_hw_manager
puts "SNAPSHOT_EXIT"
