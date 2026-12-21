# M7 r04：不重新下载，保持 VIO 调参；IRQ 下降沿触发抓一次识别回读
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set out_dir    "$root/05_out"
set ev_dir     "$root/06_evidence/M7_r04/board"
file mkdir $ev_dir
set fh [open "$out_dir/LATEST_BUILD.txt" r]
set build_id [string trim [read $fh]]
close $fh
set ltx "$out_dir/${build_id}_top.ltx"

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
puts "BUILD_ID=$build_id ILA=$ila"
foreach p [get_hw_probes -of_objects $ila] { puts "  PROBE: $p" }
set irq [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*irq*"}] 0]
if {$irq eq ""} { error "未找到 irq 探针" }
set_property TRIGGER_COMPARE_VALUE eq1'b0 $irq
puts "IRQ_TRIGGER=eq0"

reset_hw_ila $ila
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
    puts "VOICE_IRQ_CAPTURED"
} else {
    puts "VOICE_IRQ_NO_TRIGGER"
}
close_hw_manager
