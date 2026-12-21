# M7 r05：WR 接地后，用 CS=0 & SCK=1 & SDO=0 复合触发，抓模块真实的读回数据
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set ev_dir "$root/06_evidence/M7_r05/board"
set build_id "B20261125_134523"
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
set sdi [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sdi*"}] 0]
set_property TRIGGER_COMPARE_VALUE eq1'b0 $sdo
set_property TRIGGER_COMPARE_VALUE eq1'b0 $cs
set_property TRIGGER_COMPARE_VALUE eq1'b1 $sck
puts "TRIG SDO=[get_property TRIGGER_COMPARE_VALUE $sdo] CS=[get_property TRIGGER_COMPARE_VALUE $cs] SCK=[get_property TRIGGER_COMPARE_VALUE $sck] SDI=[get_property TRIGGER_COMPARE_VALUE $sdi]"
puts "POS=[get_property CONTROL.TRIGGER_POSITION $ila]"

run_hw_ila $ila
set st ""
for {set i 0} {$i < 20} {incr i} {
    after 1000
    set st [get_property STATUS.CORE_STATUS $ila]
    if {$st eq "FULL"} { break }
}
puts "STATUS=$st AFTER=[expr {$i+1}]s"
if {$st eq "FULL"} {
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file "$ev_dir/voice_read.csv" $data
    write_hw_ila_data -force -vcd_file "$ev_dir/voice_read.vcd" $data
    puts "CAPTURED"
} else {
    puts "NO_TRIGGER: 未捕获到读事务数据位"
}
puts "VOICE_READ_DONE"
close_hw_manager
