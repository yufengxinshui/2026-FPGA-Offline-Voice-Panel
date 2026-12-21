# M8 P0 仿真：字模测试页 7 页轮播 + display_busy 互锁
# 用法：vivado -mode batch -notrace -source 99_script/run_sim_m8_p0.tcl
# 说明：日志与帧数据落 06_evidence/M8_r15/sim/
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set tb_dir     "$root/02_sim/tb"
set work_root  "$root/04_prj/sim_m8_p0"
set ev_dir     "$root/06_evidence/M8_r15/P0b/sim"

file mkdir $work_root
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
    error "未找到 xvlog.bat，请确认 Vivado 安装完整"
}
set xvlog [file join $tool_dir xvlog.bat]
set xelab [file join $tool_dir xelab.bat]
set xsim  [file join $tool_dir xsim.bat]
puts "INFO: xsim tool dir = $tool_dir"

set srcs {}
foreach f {font_rom_5x7.v font_rom_10x10.v font_rom_12x12.v font_rom_16x16.v
           font_rom_20x20.v font_rom_32x32.v ui_font_test.v} {
    lappend srcs [file join $rtl_dir $f]
}
lappend srcs [file join $tb_dir tb_ui_font_test.v]

set wd [file join $work_root tb_ui_font_test]
file mkdir $wd
set old_dir [pwd]
cd $wd

set all_ok 1
set out ""

if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} {
    set all_ok 0
}
set fh [open [file join $wd xvlog.log] w]
puts $fh $out
close $fh
if {!$all_ok} {
    set fh [open [file join $ev_dir tb_ui_font_test_xvlog.log] w]
    puts $fh $out
    close $fh
    cd $old_dir
    puts "SIM_RESULT tb_ui_font_test FAIL (xvlog)"
    exit 1
}

if {[catch {exec $xelab -debug typical tb_ui_font_test -s tb_ui_font_test_sim 2>@1} out]} {
    set all_ok 0
}
set fh [open [file join $wd xelab.log] w]
puts $fh $out
close $fh
if {!$all_ok} {
    set fh [open [file join $ev_dir tb_ui_font_test_xelab.log] w]
    puts $fh $out
    close $fh
    cd $old_dir
    puts "SIM_RESULT tb_ui_font_test FAIL (xelab)"
    exit 1
}

if {[catch {exec $xsim tb_ui_font_test_sim -runall 2>@1} out]} {
    set all_ok 0
}
cd $old_dir
set fh [open [file join $wd xsim.log] w]
puts $fh $out
close $fh
set fh [open [file join $ev_dir tb_ui_font_test.log] w]
puts $fh $out
close $fh

foreach f [glob -nocomplain [file join $wd frame_page*.hex]] {
    file copy -force $f [file join $ev_dir [file tail $f]]
}

set pass [expr {$all_ok && [regexp {SELFCHECK: PASS} $out]}]
if {$pass} {
    puts "SIM_RESULT tb_ui_font_test PASS"
} else {
    puts "SIM_RESULT tb_ui_font_test FAIL (xsim/selfcheck)"
    exit 1
}
