# M8 P3 仿真：消息页显示列表 + 双列表 mux + 回归
# 用法：vivado -mode batch -notrace -source 99_script/run_sim_m8_p3.tcl
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set tb_dir     "$root/02_sim/tb"
set work_root  "$root/04_prj/sim_m8_p3"
set ev_dir     "$root/06_evidence/M8_r15/P3/sim"
set rg_dir     "$root/06_evidence/M8_r15/P3/regress"
file mkdir $work_root
file mkdir $ev_dir
file mkdir $rg_dir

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

set roms {}
foreach f {font_rom_5x7.v font_rom_10x10.v font_rom_12x12.v font_rom_16x16.v
           font_rom_20x20.v font_rom_32x32.v} {
    lappend roms [file join $rtl_dir $f]
}
set gfx [list [file join $rtl_dir framebuffer_128x64.v] \
              [file join $rtl_dir gfx_list.v] \
              [file join $rtl_dir gfx_engine.v]]
set ui  [list [file join $rtl_dir ui_status_screen.v] \
              [file join $rtl_dir ui_message_screen.v] \
              [file join $rtl_dir ui_ctrl.v] \
              [file join $rtl_dir tick_gen.v]]

# run_one <tb> <srcs> <logdir>
proc run_one {tb srcs logdir} {
    global xvlog xelab xsim work_root
    set wd [file join $work_root $tb]
    file mkdir $wd
    set old_dir [pwd]
    cd $wd
    set out ""
    set ok 1
    if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} { set ok 0 }
    if {!$ok} {
        set fh [open [file join $logdir ${tb}_xvlog.log] w]; puts $fh $out; close $fh
        cd $old_dir
        puts "SIM_RESULT $tb FAIL (xvlog)"
        return 0
    }
    if {[catch {exec $xelab -debug typical $tb -s ${tb}_sim 2>@1} out]} { set ok 0 }
    if {!$ok} {
        set fh [open [file join $logdir ${tb}_xelab.log] w]; puts $fh $out; close $fh
        cd $old_dir
        puts "SIM_RESULT $tb FAIL (xelab)"
        return 0
    }
    if {[catch {exec $xsim ${tb}_sim -runall 2>@1} out]} { set ok 0 }
    set fh [open [file join $logdir ${tb}.log] w]; puts $fh $out; close $fh
    cd $old_dir
    if {[regexp {SELFCHECK: PASS} $out]} {
        puts "SIM_RESULT $tb PASS"
        return 1
    }
    puts "SIM_RESULT $tb FAIL (selfcheck)"
    return 0
}

set ok_all 1
if {![run_one tb_m8_p3 [concat $roms $gfx $ui [list [file join $tb_dir tb_m8_p3.v]]] $ev_dir]} {
    set ok_all 0
}
if {![run_one tb_m8_main [concat $roms $gfx [list [file join $rtl_dir ui_status_screen.v]] \
                          [list [file join $tb_dir tb_m8_main.v]]] $rg_dir]} {
    set ok_all 0
}
if {![run_one tb_m8_ui_loop [concat $roms $gfx $ui [list [file join $tb_dir tb_m8_ui_loop.v]]] $rg_dir]} {
    set ok_all 0
}
if {![run_one tb_m8_ui_msg [concat $roms $gfx $ui [list [file join $tb_dir tb_m8_ui_msg.v]]] $rg_dir]} {
    set ok_all 0
}
if {![run_one tb_ui_ctrl [concat $roms $gfx $ui [list [file join $tb_dir tb_ui_ctrl.v]]] $rg_dir]} {
    set ok_all 0
}
# 业务逻辑回归：确认键位映射 + 语音异常复位
if {![run_one tb_cmd_arbiter [list [file join $rtl_dir cmd_arbiter.v] \
                                   [file join $rtl_dir tick_gen.v] \
                                   [file join $tb_dir tb_cmd_arbiter.v]] $rg_dir]} {
    set ok_all 0
}
if {![run_one tb_ld3320_ctrl [list [file join $rtl_dir ld3320_ctrl.v] \
                                   [file join $rtl_dir ld3320_spi.v] \
                                   [file join $rtl_dir tick_gen.v] \
                                   [file join $root 02_sim/models/model_ld3320.v] \
                                   [file join $tb_dir tb_ld3320_ctrl.v]] $rg_dir]} {
    set ok_all 0
}

# 收集 P3 帧/列表文件
foreach f [glob -nocomplain [file join $work_root tb_m8_p3 *.hex]] {
    file copy -force $f [file join $ev_dir [file tail $f]]
}
foreach f [glob -nocomplain [file join $work_root tb_m8_main main_scene*.hex]] {
    file copy -force $f [file join $rg_dir [file tail $f]]
}

if {!$ok_all} { exit 1 }
