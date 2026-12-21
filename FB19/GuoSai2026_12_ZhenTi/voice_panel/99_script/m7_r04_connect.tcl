# M7 r04 连接核验：器件/当前构建/ILA/VIO 探针清单
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set ev_dir     "$root/06_evidence/M7_r04"
file mkdir $ev_dir

open_hw_manager
connect_hw_server -allow_non_jtag
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
puts "DEVICE=[get_property PART $dev]"
puts "IDCODE=[get_property IDCODE $dev]"
foreach ila [get_hw_ilas] {
    puts "ILA=$ila"
    foreach p [get_hw_probes -of_objects $ila] { puts "  PROBE: $p" }
}
foreach vio [get_hw_vios] {
    puts "VIO=$vio"
    foreach p [get_hw_probes -of_objects $vio] { puts "  PROBE: $p" }
}
puts "CONNECT_OK"
close_hw_manager
