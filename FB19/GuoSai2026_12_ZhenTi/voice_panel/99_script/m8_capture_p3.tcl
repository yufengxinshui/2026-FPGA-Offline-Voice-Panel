# M8 P3 上板 ILA 抓取：{display_busy,engine_busy} / render_req / render_done / LD3320 RST
# 用法：vivado -mode batch -notrace -source 99_script/m8_capture_p3.tcl
# 说明：需先烧录带 M8_UI_ILA 的构建（构建命令见 P3_evidence.md）
# 输出：06_evidence/M8_r15/P3/board/ila_*.csv / .vcd / ila_summary.txt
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

set bus [get_hw_probes -of_objects $ila -filter {WIDTH == 2}]
# 探针按实际名称区分（实板已核对）
set p_req  [get_hw_probes -of_objects $ila -filter {NAME =~ "dbg_render_req*"}]
set p_done [get_hw_probes -of_objects $ila -filter {NAME =~ "dbg_render_done*"}]
set p_rst  [get_hw_probes -of_objects $ila -filter {NAME =~ "ld3320_rst*"}]
if {$bus eq "" || $p_req eq "" || $p_done eq "" || $p_rst eq ""} {
    puts "ERROR: 未找到预期 ILA 探针"
    close $fh
    close_hw_manager
    exit 1
}
puts $fh "TRIG_BUS=[get_property MAP $bus]"
puts $fh "TRIG_REQ=[get_property MAP $p_req]"
puts $fh "TRIG_DONE=[get_property MAP $p_done]"
puts $fh "TRIG_RST=[get_property MAP $p_rst]"

proc capture {ila trig name value timeout} {
    set_property TRIGGER_COMPARE_VALUE $value $trig
    reset_hw_ila $ila
    run_hw_ila $ila
    if {[catch {wait_on_hw_ila -timeout $timeout $ila} e]} {
        puts "CAPTURE $name TIMEOUT: $e"
        return 0
    }
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file [file join $::ev_dir "${name}.csv"] $data
    write_hw_ila_data -force -vcd_file [file join $::ev_dir "${name}.vcd"] $data
    puts "CAPTURE $name DONE"
    return 1
}

# 1) 渲染完成脉冲（正常页面刷新）
set ok1 [capture $ila $p_done "ila_render_done" "eq1'b1" 10]
# 2) 互锁违规：display_busy=1 且 engine_busy=1（应超时，表示无重叠）
set ok2 [capture $ila $bus "ila_overlap_violation" "eq2'b11" 5]
# 3) P6 复位：等待 ld3320_rst 拉低（操作员在 30s 内触发一次识别异常）
puts $fh "INFO: 请在 30s 内触发一次 P6 识别异常（语音芯片异常/复位）"
set ok3 [capture $ila $p_rst "ila_ld3320_reset" "eq1'b0" 30]

puts $fh "RESULT render_done_capture=$ok1"
puts $fh "RESULT overlap_trigger=$ok2 (0 = no violation observed)"
puts $fh "RESULT ld3320_reset_capture=$ok3"
if {$ok2 == 0} {
    puts $fh "INTERLOCK: PASS (no display_busy & engine_busy overlap)"
} else {
    puts $fh "INTERLOCK: FAIL (captured overlap)"
}
close $fh
puts "ILA_P3_DONE"
close_hw_manager
