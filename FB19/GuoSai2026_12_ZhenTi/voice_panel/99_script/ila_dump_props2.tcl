# dump hw_ila / hw_vio 可用属性名（2020.2 排查用）
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261207_203918_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

set ila [get_hw_ilas -of_objects $dev]
puts "=== ILA PROPERTIES ==="
report_property $ila
puts "=== VIO PROPERTIES ==="
foreach v [get_hw_vios -of_objects $dev] {
    puts "--- $v ---"
    report_property $v
}
puts "=== PROBE PROPERTIES ==="
report_property [get_hw_probes -of_objects $ila]
close_hw_manager
puts "DUMP_EXIT"
