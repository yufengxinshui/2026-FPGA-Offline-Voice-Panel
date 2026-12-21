# M7 r05：下载后用 probe0（SCK,CS）触发抓 LD3320 初始化
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M7_r05/board"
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
foreach p [get_hw_probes -of_objects $ila] {
    puts "PROBE: $p WIDTH=[get_property WIDTH $p]"
}

set trig [get_hw_probes -of_objects $ila -filter {NAME =~ "*probe0*"}]
if {[llength $trig] == 0} { set trig [lindex [get_hw_probes -of_objects $ila] 0] }
puts "TRIG=$trig WIDTH=[get_property WIDTH $trig]"
if {[catch {set_property TRIGGER_COMPARE_VALUE 2'b10 $trig} e1]} {
    puts "TRIG_BUS_ERR: $e1"
    set sck [get_hw_probes -of_objects $ila -filter {NAME =~ "*ld3320_sck*"}]
    puts "SCK=$sck"
    set_property TRIGGER_COMPARE_VALUE eq1'b1 [lindex $sck 0]
}
puts "TRIG_VALUE=[get_property TRIGGER_COMPARE_VALUE $trig]"

reset_hw_ila $ila
run_hw_ila $ila
if {[catch {wait_on_hw_ila -timeout 15 $ila} e2]} {
    puts "WAIT_ERR: $e2"
}
set data [upload_hw_ila_data $ila]
write_hw_ila_data -force -csv_file "$ev_dir/voice_trig.csv" $data
write_hw_ila_data -force -vcd_file "$ev_dir/voice_trig.vcd" $data
puts "VOICE_TRIG_DONE"
close_hw_manager
