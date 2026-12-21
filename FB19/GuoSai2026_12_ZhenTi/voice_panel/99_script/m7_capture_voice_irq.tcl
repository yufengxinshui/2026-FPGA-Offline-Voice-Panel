# M7 r06：下载正式构建，以 IRQ 下降沿触发，抓一次语音识别的事件与结果回读
set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set ev_dir "$root/06_evidence/M7_r06/board"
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
set irq [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*irq*"}] 0]
set cs  [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*cs*"}] 0]
set sdo [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sdo*"}] 0]
set sck [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sck*"}] 0]
set sdi [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sdi*"}] 0]
puts "IRQ=$irq"
set_property TRIGGER_COMPARE_VALUE eq1'b0 $irq
puts "IRQ_TRIG=eq0 (其余探针 don't care)"

run_hw_ila $ila
set st ""
for {set i 0} {$i < 60} {incr i} {
    after 1000
    set st [get_property STATUS.CORE_STATUS $ila]
    if {$st eq "FULL"} { break }
}
puts "STATUS=$st AFTER=[expr {$i+1}]s"
if {$st eq "FULL"} {
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file "$ev_dir/voice_irq.csv" $data
    write_hw_ila_data -force -vcd_file "$ev_dir/voice_irq.vcd" $data
    puts "CAPTURED"
} else {
    puts "NO_TRIGGER: 60s 内 IRQ 未出现下降沿"
}
puts "VOICE_IRQ_DONE"
close_hw_manager
