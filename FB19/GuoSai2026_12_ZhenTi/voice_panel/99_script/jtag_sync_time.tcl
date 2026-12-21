# JTAG/VIO 授时：通过自带下载器把电脑当前时间写入 FPGA，再由 FPGA 写 PCF8563
# 用法：
#   vivado -mode batch -notrace -source 99_script/jtag_sync_time.tcl
#   vivado -mode batch -notrace -source 99_script/jtag_sync_time.tcl -tclargs loop
# 说明：
#   1. 需要先烧录带 vio_1 的 bit/ltx（USE_ILA 构建），并保持 JTAG 连接
#   2. loop 模式每 10s 同步一次；Ctrl+C 退出
#   3. 时间取本机当前时:分:秒（二进制写入 probe_out0~2，probe_out3 为 commit 脉冲）

set do_loop 0
if {[llength $argv] > 0 && [lindex $argv 0] eq "loop"} {
    set do_loop 1
}

proc find_vio_time {} {
    set dev [lindex [get_hw_devices] 0]
    if {$dev eq ""} { error "未找到 JTAG 器件" }
    current_hw_device $dev
    refresh_hw_device -update_hw_probes true $dev
    foreach v [get_hw_vios -of_objects $dev] {
        if {[string match "*vio_1*" [get_property NAME $v]]} {
            return $v
        }
    }
    error "未找到 vio_1（请确认烧录的是 USE_ILA 构建且 ltx 已下载）"
}

proc sync_once {} {
    set vio [find_vio_time]
    set now [clock seconds]
    set hh [expr {[clock format $now -format %H] + 0}]
    set mi [expr {[clock format $now -format %M] + 0}]
    set ss [expr {[clock format $now -format %S] + 0}]

    set_property OUTPUT_VALUE $hh [get_hw_probes probe_out0 -of_objects $vio]
    set_property OUTPUT_VALUE $mi [get_hw_probes probe_out1 -of_objects $vio]
    set_property OUTPUT_VALUE $ss [get_hw_probes probe_out2 -of_objects $vio]
    set_property OUTPUT_VALUE 0  [get_hw_probes probe_out3 -of_objects $vio]
    commit_hw_vio $vio

    set_property OUTPUT_VALUE 1 [get_hw_probes probe_out3 -of_objects $vio]
    commit_hw_vio $vio
    after 200
    set_property OUTPUT_VALUE 0 [get_hw_probes probe_out3 -of_objects $vio]
    commit_hw_vio $vio
    puts [format "JTAG_SYNC: %02d:%02d:%02d" $hh $mi $ss]
}

open_hw_manager
connect_hw_server
open_hw_target

if {$do_loop} {
    while {1} {
        if {[catch {sync_once} err]} {
            puts "JTAG_SYNC ERROR: $err"
        }
        after 10000
    }
} else {
    sync_once
    puts "JTAG_SYNC_DONE"
}

close_hw_manager
