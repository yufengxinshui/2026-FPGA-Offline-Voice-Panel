# 诊断：下载最新 bit，武装 ILA（SCK 上升沿），用 VIO apply 触发一次重新初始化并抓取
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set fh [open "$root/05_out/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set bit "$root/05_out/${build_id}_top.bit"
set ltx "$root/05_out/${build_id}_top.ltx"
set ev_dir "$root/06_evidence/M7_r12/board"
file mkdir $ev_dir
puts "DIAG build=$build_id"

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
set sdo [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sdo*"}] 0]
set sdi [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sdi*"}] 0]
set_property TRIGGER_COMPARE_VALUE eq1'b1 $sck
puts "ARM sck=1 (others don't care)"
run_hw_ila $ila

set vio [lindex [get_hw_vios] 0]
set p_mic   [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*mic*"}] 0]
set p_b4    [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*vad_start*"}] 0]
set p_vad   [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*vad*" && NAME !~ "*start*"}] 0]
set p_b7    [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*pass*"}] 0]
set p_apply [lindex [get_hw_probes -of_objects $vio -filter {NAME =~ "*apply*"}] 0]
set_property OUTPUT_VALUE 43 $p_mic
set_property OUTPUT_VALUE 20 $p_vad
set_property OUTPUT_VALUE 18 $p_b4
set_property OUTPUT_VALUE 02 $p_b7
commit_hw_vio $vio
after 100
set_property OUTPUT_VALUE 1 $p_apply
commit_hw_vio $vio
after 200
set_property OUTPUT_VALUE 0 $p_apply
commit_hw_vio $vio
puts "APPLY pulsed"

set st ""
for {set i 0} {$i < 12} {incr i} {
    after 500
    set st [get_property STATUS.CORE_STATUS $ila]
    if {$st eq "FULL"} { break }
}
puts "ILA_STATUS=$st"
if {$st eq "FULL"} {
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file "$ev_dir/voice_diag.csv" $data
    write_hw_ila_data -force -vcd_file "$ev_dir/voice_diag.vcd" $data
    puts "CAPTURED"
} else {
    puts "NO_SPI: 触发窗口内没有 SCK 上升沿（控制器未发 SPI 或未退出复位）"
}
puts "DIAG_DONE"
close_hw_manager
