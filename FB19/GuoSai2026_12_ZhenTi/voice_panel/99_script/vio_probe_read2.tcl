# 只读：枚举 VIO 探针并尝试读 INPUT_VALUE
# 前置条件已修正（PROBES.FILE + refresh -update_hw_probes true），与旧 read_rtc_dbg.tcl 不同
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261207_203918_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

foreach v [get_hw_vios -of_objects $dev] {
    puts "=== VIO $v (cell=[get_property CELL_NAME $v]) ==="
    set ps [get_hw_probes -of_objects $v]
    puts "  probe_count=[llength $ps]"
    foreach p $ps {
        set nm [get_property NAME $p]
        set dir "?"
        catch {set dir [get_property DIRECTION $p]}
        set val "?"
        catch {set val [get_property INPUT_VALUE $p]}
        puts "  $nm dir=$dir INPUT_VALUE=$val"
        # 打印该探针全部可读属性
        foreach prop {INPUT_VALUE OUTPUT_VALUE WIDTH} {
            if {![catch {set x [get_property $prop $p]}]} { puts "      $prop = $x" }
        }
    }
}
close_hw_manager
puts "VIOREAD_EXIT"
