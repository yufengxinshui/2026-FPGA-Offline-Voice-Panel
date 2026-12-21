set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set fh [open "$root/05_out/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$root/05_out/${build_id}_top.bit"
set ltx "$root/05_out/${build_id}_top.ltx"
puts "BUILD_ID=$build_id"

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
refresh_hw_device -update_hw_probes true $dev
set ila [lindex [get_hw_ilas] 0]
puts "ILA=$ila"
foreach p [get_hw_probes -of_objects $ila] {
    puts "PROBE $p"
    foreach prop [list_property $p] {
        if {[catch {set v [get_property $prop $p]} e]} { set v "<err>" }
        puts "   $prop = $v"
    }
}
puts "---- width2 by filter ----"
foreach p [get_hw_probes -of_objects $ila -filter {WIDTH == 2}] { puts "W2 $p" }
puts "DUMP_DONE"
close_hw_manager
