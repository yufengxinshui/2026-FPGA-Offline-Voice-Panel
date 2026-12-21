# M7 r05：CS=0 & SCK=1 & SDO=1 触发，只会在读事务的数据 1 位上命中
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
set_property TRIGGER_COMPARE_VALUE eq1'b1 $sdo
set_property TRIGGER_COMPARE_VALUE eq1'b0 $cs
set_property TRIGGER_COMPARE_VALUE eq1'b1 $sck
puts "TRIG SDO=1 CS=0 SCK=1"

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
    write_hw_ila_data -force -csv_file "$ev_dir/voice_read1.csv" $data
    write_hw_ila_data -force -vcd_file "$ev_dir/voice_read1.vcd" $data
    puts "CAPTURED"
} else {
    puts "NO_TRIGGER: 读事务中 SDO 未出现 1（模块读回全 0 或无应答）"
}
puts "VOICE_READ1_DONE"
close_hw_manager
