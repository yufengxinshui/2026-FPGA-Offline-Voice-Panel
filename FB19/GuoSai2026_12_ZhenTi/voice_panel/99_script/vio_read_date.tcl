# 读日期诊断探针（新 bit B20261208_100322）
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261208_101137_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

foreach v [get_hw_vios -of_objects $dev] {
    foreach p [get_hw_probes -of_objects $v] {
        set nm [get_property NAME $p]
        set w  [get_property WIDTH $p]
        catch {set_property INPUT_VALUE_RADIX HEX $p}
        after 150
        set h "?"; catch {set h [get_property INPUT_VALUE $p]}
        catch {set_property INPUT_VALUE_RADIX UNSIGNED $p}
        after 150
        set u "?"; catch {set u [get_property INPUT_VALUE $p]}
        puts "RD $nm w=$w HEX=$h UNS=$u"
    }
}
close_hw_manager
puts "RD_EXIT"
