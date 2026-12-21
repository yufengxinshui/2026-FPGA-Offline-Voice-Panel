# 只读回收：检查 ILA 硬件状态，若已触发则导出残留缓冲
# 不 reprogram、不 run_hw_ila、不重触发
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
puts "ILA_LIST: $ila"
foreach core $ila {
    puts "--- core $core ---"
    foreach prop {CORE_STATUS TRIGGER_STATE CAPTURE_STATE WINDOW_COUNT} {
        if {[catch {set v [get_property $prop $core]} e]} { set v "<ERR:$e>" }
        puts "  $prop = $v"
    }
    foreach p {C_SAMPLE_BUF_DEPTH C_TRIGGERS C_INPUT_CLK_FREQ_HZ} {
        if {[catch {set v [get_property $p $core]} e]} { set v "<ERR>" }
        puts "  $p = $v"
    }
}
puts "PROBES: [get_property NAME [get_hw_probes -of_objects $ila]]"

set outdir "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/06_evidence/rtc_dbg"
file mkdir $outdir

if {[catch {
    set d [upload_hw_ila_data $ila]
    puts "UPLOAD_OK: $d"
    write_hw_ila_data -csv_file "$outdir/recover_prewarn.csv" $d
    puts "RECOVER_CSV_WRITTEN"
} e]} {
    puts "UPLOAD_FAIL: $e"
}

close_hw_manager
puts "RECOVER_EXIT"
