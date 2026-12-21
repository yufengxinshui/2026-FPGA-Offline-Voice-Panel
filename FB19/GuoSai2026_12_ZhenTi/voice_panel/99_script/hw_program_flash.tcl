# 将正式 bit 固化到板载 QSPI Flash（N25Q128，16MB）
# 板载 M[2:0]=001 固定为 Master SPI/QSPI，无需跳线。
# 用法：
#   $env:BIT_FILE="...\Bxxxx_top.bit"
#   vivado -mode batch -notrace -source 99_script/hw_program_flash.tcl
# 可选环境变量：
#   FLASH_PART     默认 mt25ql128-spi-x1_x2_x4
#   FLASH_SIZE_MB  默认 16
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "未找到 JTAG target" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

if {![info exists ::env(BIT_FILE)]} { error "未设置 BIT_FILE" }
set bit [file normalize $::env(BIT_FILE)]
if {![file exists $bit]} { error "bit 不存在: $bit" }
puts "BIT_FILE: $bit"

if {[info exists ::env(FLASH_PART)]} {
    set part $::env(FLASH_PART)
} else {
    set part "mt25ql128-spi-x1_x2_x4"
}
if {[info exists ::env(FLASH_SIZE_MB)]} {
    set size $::env(FLASH_SIZE_MB)
} else {
    set size 16
}

set mcs "[file rootname $bit].mcs"
write_cfgmem -format mcs -size $size -interface SPIx4 -loadbit "up 0x00000000 $bit" -checksum -force -disablebitswap -file $mcs
puts "MCS_FILE: $mcs"

# 关键：先显式把 SPI Flash 编程桥 bitstream 载入 FPGA。
# 部分 Vivado 2020.2 安装不会自动加载 cfgmem/bitfile/spi_xc7a35t_pullnone.bit，
# 直接 program_hw_cfgmem 会报 "Failure to set flash parameters"。
set helper "D:/Work/Xilinx/Vivado/2020.2/data/xicom/cfgmem/bitfile/spi_xc7a35t_pullnone.bit"
if {![file exists $helper]} {
    error "缺少 Flash 编程桥 bitstream: $helper（可从 cfgmem/bitfile.zip 解压 bitfile/ 目录）"
}
set_property PROGRAM.FILE $helper $dev
program_hw_devices $dev
puts "HELPER_LOADED: $helper"

set parts [get_cfgmem_parts $part]
if {[llength $parts] == 0} { error "Vivado 不支持 flash part: $part" }
create_hw_cfgmem -hw_device $dev [lindex $parts 0]
set cfgmem [get_property PROGRAM.HW_CFGMEM $dev]
set_property PROGRAM.BLANK_CHECK 0 $cfgmem
set_property PROGRAM.ERASE       1 $cfgmem
set_property PROGRAM.CFG_PROGRAM 1 $cfgmem
set_property PROGRAM.VERIFY      1 $cfgmem
set_property PROGRAM.FILES [list $mcs] $cfgmem
program_hw_cfgmem -hw_cfgmem $cfgmem
puts "FLASH_RESULT: PASS part=$part size=${size}MB file=$mcs"
puts "NEXT: 断电重启（或将开发板启动模式设为 QSPI/Master SPI）验证自动加载"
close_hw_manager
