# M7：以 SDO=0（模块驱动数据线）触发，判定 LD3320 是否应答（读取最新构建）
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set ev_dir "$root/06_evidence/M7_r12/board"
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
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
refresh_hw_device -update_hw_probes true $dev

set ila [lindex [get_hw_ilas] 0]
set sdo [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sdo*"}] 0]
set cs  [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*cs*"}] 0]
set sck [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sck*"}] 0]
puts "SDO=$sdo CS=$cs SCK=$sck"
set_property TRIGGER_COMPARE_VALUE eq1'b0 $sdo
puts "SDO_TRIG=[get_property TRIGGER_COMPARE_VALUE $sdo] CS_TRIG=[get_property TRIGGER_COMPARE_VALUE $cs] SCK_TRIG=[get_property TRIGGER_COMPARE_VALUE $sck]"

run_hw_ila $ila
set st ""
for {set i 0} {$i < 18} {incr i} {
    after 1000
    set st [get_property STATUS.CORE_STATUS $ila]
    if {$st eq "FULL"} { break }
}
puts "STATUS=$st AFTER=[expr {$i+1}]s"
if {$st eq "FULL"} {
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file "$ev_dir/voice_sdo.csv" $data
    write_hw_ila_data -force -vcd_file "$ev_dir/voice_sdo.vcd" $data
    puts "CAPTURED"
} else {
    puts "NO_TRIGGER: SDO 在 18s 内没有出现低电平（模块未驱动数据线）"
}
puts "VOICE_SDO_DONE"
close_hw_manager
