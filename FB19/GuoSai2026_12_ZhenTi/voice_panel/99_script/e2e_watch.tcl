# 端到端验证：arm ILA 抓 rtc_prewarn，同时 VIO 轮询调度器时间线
# 板子当前 bit：B20261208_101137（VL 自愈修复 + 诊断探针）
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261208_101137_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

set ila [get_hw_ilas -of_objects $dev]
set p_pre [get_hw_probes -of_objects $ila -filter {NAME =~ "*rtc_prewarn*"}]
puts "ILA: $ila"
puts "P_PRE: $p_pre"
if {[llength $p_pre] == 0} { error "未找到 rtc_prewarn 探针" }

set_property TRIGGER_COMPARE_VALUE eq1'b1 $p_pre
run_hw_ila $ila
puts "ARMED_PREWARN at [clock format [clock seconds]]"

# VIO 探针索引
set vios [get_hw_vios -of_objects $dev]
array set V {}
foreach v $vios {
    foreach p [get_hw_probes -of_objects $v] {
        set nm [get_property NAME $p]
        catch {set_property INPUT_VALUE_RADIX HEX $p}
        set V($nm) $p
    }
}

proc rd {name} {
    global V
    if {![info exists V($name)]} { return "?" }
    if {[catch {set x [get_property INPUT_VALUE $V($name)]} e]} { return "ERR" }
    return $x
}

set outdir "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/06_evidence/rtc_dbg"
set maxsec 420
set hit 0
for {set i 0} {$i < $maxsec} {incr i} {
    after 2000
    set st [get_property STATUS.CORE_STATUS $ila]
    set hh [rd rtc_hour_bcd]; set mm [rd rtc_min_bcd]; set ss [rd rtc_sec_bcd]
    set line "T=$hh:$mm:$ss valid=[rd rtc_valid] rerr=[rd rtc_read_error] st=[rd state] bp=[rd baseline_pending] inh=[rd rtc_schedule_inhibit] setact=[rd rtc_settings_active] pre=[rd rtc_prewarn] cd=[rd rtc_countdown_active] scene=[rd rtc_scene_req] cfg=[rd rtc_cfg_hour]:[rd rtc_cfg_min]:[rd rtc_cfg_sec] en=[rd rtc_cfg_enable] ILA=$st"
    puts $line
    if {$st eq "TRIGGERED" || $st eq "FULL" || $st eq "STOPPED"} { set hit 1; break }
}

puts "FINAL_ILA_STATUS: [get_property STATUS.CORE_STATUS $ila] hit=$hit"
if {$hit} {
    if {![catch {set d [upload_hw_ila_data $ila]} e]} {
        write_hw_ila_data -csv_file "$outdir/e2e_prewarn.csv" $d
        puts "E2E_CSV_WRITTEN"
    } else {
        puts "UPLOAD_FAIL: $e"
    }
} else {
    puts "NO_PREWARN_TRIGGER_WITHIN_${maxsec}S"
}
close_hw_manager
puts "E2E_EXIT"
