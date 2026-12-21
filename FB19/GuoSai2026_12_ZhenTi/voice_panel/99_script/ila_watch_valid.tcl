# 决定性验证：触发条件设为 rtc_valid=1，轮询 STATUS.CORE_STATUS 最多 N 秒
# 用法：vivado -mode batch -notrace -source 99_script/ila_watch_valid.tcl -tclargs <秒数> <probe名> <csv名>
# 不 reprogram、不 reset；仅 arm ILA 并轮询
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261207_203918_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

set args $::argv
set maxsec  [expr {[llength $args] > 0 ? [lindex $args 0] : 120}]
set probenm [expr {[llength $args] > 1 ? [lindex $args 1] : "rtc_valid"}]
set csvnm   [expr {[llength $args] > 2 ? [lindex $args 2] : "watch_valid.csv"}]

set ila [get_hw_ilas -of_objects $dev]
set p [get_hw_probes -of_objects $ila -filter "NAME =~ *$probenm*"]
puts "TARGET_PROBE: $p"
if {[llength $p] == 0} { error "未找到探针 $probenm" }

set_property TRIGGER_COMPARE_VALUE eq1'b1 $p
run_hw_ila $ila
puts "ARMED at [clock format [clock seconds]]"

set outdir "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/06_evidence/rtc_dbg"
set hit 0
set elapsed 0
while {$elapsed < $maxsec} {
    after 1000
    incr elapsed
    set st [get_property STATUS.CORE_STATUS $ila]
    if {$st ne "IDLE" && $st ne "ARMED"} {
        puts "STATUS_CHANGE at ${elapsed}s: $st"
    }
    if {$st eq "TRIGGERED" || $st eq "FULL" || $st eq "STOPPED"} {
        set hit 1
        break
    }
}
puts "FINAL_STATUS: [get_property STATUS.CORE_STATUS $ila] elapsed=${elapsed}s hit=$hit"
puts "TRIGGER_START: [get_property TRIGGER_START_TIME_SECONDS $ila]"
puts "TRIGGER_STOP:  [get_property TRIGGER_STOP_TIME_SECONDS $ila]"

if {$hit} {
    set d [upload_hw_ila_data $ila]
    write_hw_ila_data -csv_file "$outdir/$csvnm" $d
    puts "CSV_WRITTEN: $csvnm"
} else {
    puts "NO_TRIGGER_WITHIN_${maxsec}S"
}
close_hw_manager
puts "WATCH_EXIT"
