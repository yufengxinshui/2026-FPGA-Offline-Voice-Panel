# M7-0：只检测 JTAG/器件/已加载 ILA，不下载、不修改 Flash
# 用法：vivado -mode batch -notrace -source 99_script/hw_detect.tcl
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
puts "HW_TARGETS: $targets"
if {[llength $targets] == 0} {
    puts "HW_RESULT: FAIL no_target"
    close_hw_manager
    exit 1
}
open_hw_target [lindex $targets 0]
puts "HW_TARGET_OPEN: [current_hw_target]"
set devs [get_hw_devices]
puts "HW_DEVICES: $devs"
if {[llength $devs] == 0} {
    puts "HW_RESULT: FAIL no_device"
    close_hw_manager
    exit 1
}
set dev [lindex $devs 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes true $dev
puts "HW_DEVICE: $dev"
puts "HW_PART: [get_property PART $dev]"
if {[catch {get_property IDCODE $dev} idcode]} {
    puts "HW_IDCODE: N/A"
} else {
    puts "HW_IDCODE: $idcode"
}
set ilas [get_hw_ilas -of_objects $dev]
puts "HW_ILAS: $ilas"
foreach ila $ilas {
    puts "HW_ILA: $ila"
    set probes [get_hw_probes -of_objects $ila]
    foreach p $probes {
        puts "  HW_PROBE: $p"
    }
}
puts "HW_RESULT: PASS"
close_hw_manager
