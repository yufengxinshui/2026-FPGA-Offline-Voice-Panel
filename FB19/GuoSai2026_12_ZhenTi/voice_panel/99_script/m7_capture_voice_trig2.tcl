# M7 r05：重新下载后用 SCK 上升沿触发抓 LD3320 初始化（不调用 reset_hw_ila，避免清掉触发设置）
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set ev_dir "$root/06_evidence/M7_r05/board"
set fh [open "$root/05_out/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$root/05_out/${build_id}_top.bit"
set ltx "$root/05_out/${build_id}_top.ltx"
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
program_hw_devices $dev
refresh_hw_device -update_hw_probes true $dev

set ila [lindex [get_hw_ilas] 0]
set sck [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sck*"}] 0]
set cs  [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*cs*"}] 0]
puts "SCK=$sck CS=$cs"
set_property TRIGGER_COMPARE_VALUE eq1'b1 $sck
puts "SCK_TRIG=[get_property TRIGGER_COMPARE_VALUE $sck]"
puts "CS_TRIG=[get_property TRIGGER_COMPARE_VALUE $cs]"
puts "POS=[get_property CONTROL.TRIGGER_POSITION $ila]"

run_hw_ila $ila
if {[catch {wait_on_hw_ila -timeout 15 $ila} e2]} {
    puts "WAIT_ERR: $e2"
}
puts "STATUS=[get_property STATUS.CORE_STATUS $ila]"
puts "SCK_TRIG_AFTER=[get_property TRIGGER_COMPARE_VALUE $sck]"
set data [upload_hw_ila_data $ila]
write_hw_ila_data -force -csv_file "$ev_dir/voice_trig2.csv" $data
write_hw_ila_data -force -vcd_file "$ev_dir/voice_trig2.vcd" $data
puts "VOICE_TRIG2_DONE"
close_hw_manager
