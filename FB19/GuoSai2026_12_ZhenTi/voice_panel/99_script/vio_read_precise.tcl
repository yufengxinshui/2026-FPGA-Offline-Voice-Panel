# 精确读 VIO：显式设 radix 为 UNSIGNED，确认 cfg/时间数值
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261207_203918_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

set want {baseline_pending state rtc_schedule_inhibit rtc_settings_active rtc_scene_req
          rtc_prewarn rtc_countdown_active rtc_cfg_enable rtc_read_error rtc_valid
          rtc_cfg_hour rtc_cfg_min rtc_cfg_sec rtc_cfg_scene
          rtc_hour_bcd rtc_min_bcd rtc_sec_bcd}

foreach v [get_hw_vios -of_objects $dev] {
    foreach p [get_hw_probes -of_objects $v] {
        set nm [get_property NAME $p]
        if {[lsearch -exact $want $nm] < 0} continue
        set w [get_property WIDTH $p]
        catch {set_property INPUT_VALUE_RADIX UNSIGNED $p}
        after 300
        set u "?"
        catch {set u [get_property INPUT_VALUE $p]}
        catch {set_property INPUT_VALUE_RADIX HEX $p}
        after 200
        set h "?"
        catch {set h [get_property INPUT_VALUE $p]}
        puts "VAL $nm width=$w UNSIGNED=$u HEX=$h"
    }
}
close_hw_manager
puts "VAL_EXIT"
