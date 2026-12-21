# 临时诊断：抓取 rtc_prewarn / rtc_scene_req 事件波形
# 用法：vivado -mode batch -notrace -source 99_script/capture_rtc_ila.tcl
# 前置：烧录 RTC ILA 诊断 bit；用户把目标设为当前时间 +3 分钟
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "未找到 JTAG target" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/05_out/B20261207_203918_top.ltx" $dev
refresh_hw_device -update_hw_probes true $dev

set ila [get_hw_ilas -of_objects $dev]
puts "ILA: $ila"
set p_pre   [get_hw_probes -of_objects $ila -filter {NAME =~ "*rtc_prewarn*"}]
set p_scene [get_hw_probes -of_objects $ila -filter {NAME =~ "*rtc_scene_req*"}]
puts "P_PRE: $p_pre"
puts "P_SCENE: $p_scene"
file mkdir 06_evidence/rtc_dbg

# 1) 先抓预告（目标前 10s）
set_property TRIGGER_COMPARE_VALUE eq1'b1 $p_pre
run_hw_ila $ila
if {[catch {wait_on_hw_ila -timeout 150 $ila} e]} { puts "WAIT_PREWARN_ERR: $e" }
upload_hw_ila_data $ila
write_hw_ila_data -csv_file 06_evidence/rtc_dbg/prewarn.csv [get_hw_ila_data]
puts "PREWARN_DONE"

# 2) 再抓到点请求（目标整分）
set_property TRIGGER_COMPARE_VALUE eq1'b1 $p_scene
run_hw_ila $ila
if {[catch {wait_on_hw_ila -timeout 90 $ila} e]} { puts "WAIT_SCENE_ERR: $e" }
upload_hw_ila_data $ila
write_hw_ila_data -csv_file 06_evidence/rtc_dbg/scene.csv [get_hw_ila_data]
puts "SCENE_DONE"

close_hw_manager
