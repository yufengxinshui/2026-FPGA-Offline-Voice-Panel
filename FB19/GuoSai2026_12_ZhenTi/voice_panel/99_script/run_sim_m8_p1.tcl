# M8 P1 仿真：gfx_engine 用例自检 + 静态场景帧导出
# 用法：vivado -mode batch -notrace -source 99_script/run_sim_m8_p1.tcl
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set tb_dir     "$root/02_sim/tb"
set work_root  "$root/04_prj/sim_m8_p1"
set ev_dir     "$root/06_evidence/M8_r15/P1/sim"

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
if {$tool_dir eq ""} { error "未找到 xvlog.bat" }
set xvlog [file join $tool_dir xvlog.bat]
set xelab [file join $tool_dir xelab.bat]
set xsim  [file join $tool_dir xsim.bat]
puts "INFO: xsim tool dir = $tool_dir"

set cases {
    {tb_gfx_engine {font_rom_5x7.v font_rom_10x10.v font_rom_12x12.v font_rom_16x16.v font_rom_20x20.v font_rom_32x32.v framebuffer_128x64.v gfx_list.v gfx_engine.v}}
    {tb_gfx_scene  {font_rom_5x7.v font_rom_10x10.v font_rom_12x12.v font_rom_16x16.v font_rom_20x20.v font_rom_32x32.v framebuffer_128x64.v gfx_list.v gfx_engine.v gfx_test_scene.v}}
}

set fail_cnt 0
set pass_cnt 0
foreach case $cases {
    set tb   [lindex $case 0]
    set rtls [lindex $case 1]
    set wd [file join $work_root $tb]
    file mkdir $wd
    set srcs {}
    foreach f $rtls { lappend srcs [file join $rtl_dir $f] }
    lappend srcs [file join $tb_dir ${tb}.v]
    set old_dir [pwd]
    cd $wd
    set all_ok 1
    set out ""
    if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} { set all_ok 0 }
    if {!$all_ok} {
        set fh [open [file join $ev_dir ${tb}_xvlog.log] w]; puts $fh $out; close $fh
        cd $old_dir; puts "SIM_RESULT $tb FAIL (xvlog)"; incr fail_cnt; continue
    }
    if {[catch {exec $xelab -debug typical $tb -s ${tb}_sim 2>@1} out]} { set all_ok 0 }
    if {!$all_ok} {
        set fh [open [file join $ev_dir ${tb}_xelab.log] w]; puts $fh $out; close $fh
        cd $old_dir; puts "SIM_RESULT $tb FAIL (xelab)"; incr fail_cnt; continue
    }
    if {[catch {exec $xsim ${tb}_sim -runall 2>@1} out]} { set all_ok 0 }
    cd $old_dir
    set fh [open [file join $ev_dir ${tb}.log] w]; puts $fh $out; close $fh
    foreach f [glob -nocomplain [file join $wd gfx_scene*.hex]] {
        file copy -force $f [file join $ev_dir [file tail $f]]
    }
    set pass [expr {$all_ok && [regexp {SELFCHECK: PASS} $out]}]
    if {$pass} { puts "SIM_RESULT $tb PASS"; incr pass_cnt } else { puts "SIM_RESULT $tb FAIL"; incr fail_cnt }
}

puts "SIM_SUMMARY: total=2 pass=$pass_cnt fail=$fail_cnt"
if {$fail_cnt > 0} { exit 1 }
