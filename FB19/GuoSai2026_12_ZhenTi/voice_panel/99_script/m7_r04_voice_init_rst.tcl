# M7 r04：不重新下载；武装 ILA 后由用户按复位键，抓 LD3320 重新初始化的 SPI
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
set p0 [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*sck*"}] 0]
set cs [lindex [get_hw_probes -of_objects $ila -filter {NAME =~ "*cs*"}] 0]
puts "SCK=$p0 CS=$cs"
# CS 空闲为高；初始化开始/每次事务都会拉低，触发 CS=0 不会在武装瞬间误触发
set_property TRIGGER_COMPARE_VALUE eq1'b0 $cs
puts "CS_TRIGGER=[get_property TRIGGER_COMPARE_VALUE $cs]"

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
    write_hw_ila_data -force -csv_file "$ev_dir/voice_init_rst.csv" $data
    write_hw_ila_data -force -vcd_file "$ev_dir/voice_init_rst.vcd" $data
    puts "VOICE_INIT_RST_CAPTURED"
} else {
    puts "VOICE_INIT_RST_NO_TRIGGER"
}
close_hw_manager
