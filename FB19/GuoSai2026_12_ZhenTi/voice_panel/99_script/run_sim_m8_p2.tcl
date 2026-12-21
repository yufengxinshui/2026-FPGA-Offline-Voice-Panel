# M8 P2 仿真：主页面显示列表 + gfx_engine
# 用法：vivado -mode batch -notrace -source 99_script/run_sim_m8_p2.tcl
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set tb_dir     "$root/02_sim/tb"
set work_root  "$root/04_prj/sim_m8_p2"
set ev_dir     "$root/06_evidence/M8_r15/P2/sim"
file mkdir $work_root
file mkdir $ev_dir

proc find_tool_dir {} {
    set d [file dirname [info nameofexecutable]]
    for {set i 0} {$i < 6} {incr i} {
        if {[file exists [file join $d xvlog.bat]]} { return $d }
        set d [file dirname $d]
    }
    return ""
}
set tool_dir [find_tool_dir]
set xvlog [file join $tool_dir xvlog.bat]
set xelab [file join $tool_dir xelab.bat]
set xsim  [file join $tool_dir xsim.bat]

set srcs {}
foreach f {font_rom_5x7.v font_rom_10x10.v font_rom_12x12.v font_rom_16x16.v
           font_rom_20x20.v font_rom_32x32.v framebuffer_128x64.v
           gfx_list.v gfx_engine.v ui_status_screen.v} {
    lappend srcs [file join $rtl_dir $f]
}
lappend srcs [file join $tb_dir tb_m8_main.v]

set wd [file join $work_root tb_m8_main]
file mkdir $wd
set old_dir [pwd]
cd $wd
set all_ok 1
set out ""
if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} { set all_ok 0 }
if {!$all_ok} {
    set fh [open [file join $ev_dir tb_m8_main_xvlog.log] w]; puts $fh $out; close $fh
    cd $old_dir; puts "SIM_RESULT tb_m8_main FAIL (xvlog)"; exit 1
}
if {[catch {exec $xelab -debug typical tb_m8_main -s tb_m8_main_sim 2>@1} out]} { set all_ok 0 }
if {!$all_ok} {
    set fh [open [file join $ev_dir tb_m8_main_xelab.log] w]; puts $fh $out; close $fh
    cd $old_dir; puts "SIM_RESULT tb_m8_main FAIL (xelab)"; exit 1
}
if {[catch {exec $xsim tb_m8_main_sim -runall 2>@1} out]} { set all_ok 0 }
cd $old_dir
set fh [open [file join $ev_dir tb_m8_main.log] w]; puts $fh $out; close $fh
foreach f [glob -nocomplain [file join $wd main_scene*.hex]] {
    file copy -force $f [file join $ev_dir [file tail $f]]
}
if {[regexp {SELFCHECK: PASS} $out]} {
    puts "SIM_RESULT tb_m8_main PASS"
} else {
    puts "SIM_RESULT tb_m8_main FAIL (selfcheck)"
    exit 1
}
