# WP4 语音协议异常注入仿真：esp32_voice_ctrl + ESP 行为模型
# 用法：vivado -mode batch -notrace -source 99_script/run_sim_wp4.tcl
# 日志：06_evidence/WP4/sim/
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set model_dir  "$root/02_sim/models"
set tb_dir     "$root/02_sim/tb"
set work_dir   "$root/04_prj/sim_wp4"
set ev_dir     "$root/06_evidence/WP4/sim"

file mkdir $work_dir
file mkdir $ev_dir

proc find_tool_dir {} {
    set d [file dirname [info nameofexecutable]]
    for {set i 0} {$i < 6} {incr i} {
        if {[file exists [file join $d xvlog.bat]]} {
            return $d
        }
        set d [file dirname $d]
    }
    return ""
}

set tool_dir [find_tool_dir]
if {$tool_dir eq ""} {
    error "未找到 xvlog.bat"
}
set xvlog [file join $tool_dir xvlog.bat]
set xelab [file join $tool_dir xelab.bat]
set xsim  [file join $tool_dir xsim.bat]

set srcs [list \
    [file join $rtl_dir uart_rx.v] \
    [file join $rtl_dir uart_tx.v] \
    [file join $rtl_dir voice_frame_rx.v] \
    [file join $rtl_dir esp_word_rom.v] \
    [file join $rtl_dir esp32_voice_ctrl.v] \
    [file join $model_dir model_esp32_proto.v] \
    [file join $tb_dir tb_esp32_voice_ctrl.v] \
]

cd $work_dir
set out ""
if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} {
    puts $out
    error "xvlog 失败"
}
if {[catch {exec $xelab -debug typical tb_esp32_voice_ctrl -s tb_wp4_sim 2>@1} out]} {
    puts $out
    error "xelab 失败"
}
if {[catch {exec $xsim tb_wp4_sim -runall 2>@1} out]} {
    puts $out
    error "xsim 失败"
}
set fh [open [file join $ev_dir tb_esp32_voice_ctrl.log] w]
puts $fh $out
close $fh

set pass [regexp {SELFCHECK: PASS} $out]
puts $out
if {$pass} {
    puts "SIM_RESULT tb_esp32_voice_ctrl PASS"
} else {
    puts "SIM_RESULT tb_esp32_voice_ctrl FAIL"
    exit 1
}
