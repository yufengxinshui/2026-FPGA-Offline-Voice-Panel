# 全量回归仿真入口：25 个 testbench（xvlog/xelab/xsim，自检日志落 06_evidence/regression）
# 用法：vivado -mode batch -notrace -source 99_script/run_sim.tcl
# 可选：vivado -mode batch -notrace -source 99_script/run_sim.tcl -tclargs tb_led_pwm
# 说明：脚本使用相对项目根目录，不写死个人绝对路径；输出目录不绑定版本号

set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set model_dir  "$root/02_sim/models"
set tb_dir     "$root/02_sim/tb"
set work_root  "$root/04_prj/sim"
set ev_dir     "$root/06_evidence/regression/sim"

file mkdir $work_root
file mkdir $ev_dir

# 从 vivado 可执行文件位置向上查找 xvlog.bat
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

proc write_log {path text} {
    set fh [open $path w]
    puts $fh $text
    close $fh
}

# ---- 源码分组 ----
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
set disp [concat $roms $gfx $ui]

# run_one <tb> <srcs>
proc run_one {tb srcs} {
    global xvlog xelab xsim work_root ev_dir
    set wd [file join $work_root $tb]
    file mkdir $wd
    set old_dir [pwd]
    cd $wd
    set out ""
    set ok 1

    if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} {
        set ok 0
    }
    write_log [file join $ev_dir ${tb}_xvlog.log] $out
    if {!$ok} {
        cd $old_dir
        puts "SIM_RESULT $tb FAIL (xvlog)"
        return 0
    }

    if {[catch {exec $xelab -debug typical $tb -s ${tb}_sim 2>@1} out]} {
        set ok 0
    }
    write_log [file join $ev_dir ${tb}_xelab.log] $out
    if {!$ok} {
        cd $old_dir
        puts "SIM_RESULT $tb FAIL (xelab)"
        return 0
    }

    if {[catch {exec $xsim ${tb}_sim -runall 2>@1} out]} {
        set ok 0
    }
    cd $old_dir
    write_log [file join $ev_dir ${tb}.log] $out

    if {$ok && [regexp {SELFCHECK: PASS} $out]} {
        puts "SIM_RESULT $tb PASS"
        return 1
    }
    puts "SIM_RESULT $tb FAIL (xsim/selfcheck)"
    return 0
}

set cases {}

# ---- 1. 外设/驱动单模块 ----
lappend cases [list tb_led_pwm           [list [file join $rtl_dir led_pwm.v]]]
lappend cases [list tb_led_lamp_ctrl     [list [file join $rtl_dir led_lamp_ctrl.v] \
                                                [file join $rtl_dir tick_gen.v]]]
lappend cases [list tb_light_level_ctrl  [list [file join $rtl_dir light_level_ctrl.v]]]
lappend cases [list tb_dbg_key           [list [file join $rtl_dir dbg_key_filter.v]]]
lappend cases [list tb_key_matrix_scan   [list [file join $rtl_dir tick_gen.v] \
                                                [file join $rtl_dir key_matrix_scan.v] \
                                                [file join $model_dir model_keypad_4x4.v]]]
lappend cases [list tb_fan_ctrl          [list [file join $rtl_dir tick_gen.v] \
                                                [file join $rtl_dir fan_ctrl.v]]]
lappend cases [list tb_beep_ctrl         [list [file join $rtl_dir tick_gen.v] \
                                                [file join $rtl_dir beep_ctrl.v]]]
lappend cases [list tb_i2c_eeprom        [list [file join $rtl_dir i2c_master.v] \
                                                [file join $rtl_dir eeprom_store.v] \
                                                [file join $model_dir model_i2c_dev.v]]]
lappend cases [list tb_pcf8563_rtc       [list [file join $rtl_dir tick_gen.v] \
                                                [file join $rtl_dir i2c_master.v] \
                                                [file join $rtl_dir pcf8563_rtc.v] \
                                                [file join $model_dir model_i2c_dev.v]]]
lappend cases [list tb_rtc_scheduler     [list [file join $rtl_dir rtc_scheduler.v]]]
lappend cases [list tb_rtc_config_ctrl   [list [file join $rtl_dir rtc_config_ctrl.v]]]
lappend cases [list tb_uart_time_sync    [list [file join $rtl_dir uart_rx.v] \
                                                [file join $rtl_dir uart_time_sync.v]]]
lappend cases [list tb_bus_arbiter       [list [file join $rtl_dir bus_arbiter.v]]]
lappend cases [list tb_ld3320_ctrl       [list [file join $rtl_dir ld3320_spi.v] \
                                                [file join $rtl_dir ld3320_ctrl.v] \
                                                [file join $rtl_dir tick_gen.v] \
                                                [file join $model_dir model_ld3320.v]]]
lappend cases [list tb_cmd_arbiter       [list [file join $rtl_dir tick_gen.v] \
                                                [file join $rtl_dir cmd_arbiter.v]]]
lappend cases [list tb_scene_sequencer   [list [file join $rtl_dir tick_gen.v] \
                                                [file join $rtl_dir scene_sequencer.v]]]

# ---- 2. 显示链路 ----
lappend cases [list tb_oled_ssd1309      [concat $roms $gfx \
                                                [list [file join $rtl_dir ui_status_screen.v] \
                                                      [file join $rtl_dir tick_gen.v] \
                                                      [file join $rtl_dir oled_ssd1309_spi.v] \
                                                      [file join $model_dir model_ssd1309.v]]]]
lappend cases [list tb_ui_font_test      [concat $roms [list [file join $rtl_dir ui_font_test.v]]]]
lappend cases [list tb_gfx_engine        [concat $roms $gfx]]
lappend cases [list tb_gfx_scene         [concat $roms $gfx \
                                                [list [file join $rtl_dir gfx_test_scene.v]]]]
lappend cases [list tb_m8_main           [concat $roms $gfx \
                                                [list [file join $rtl_dir ui_status_screen.v]]]]
lappend cases [list tb_m8_p3             $disp]
lappend cases [list tb_m8_ui_loop        $disp]
lappend cases [list tb_m8_ui_msg         $disp]
lappend cases [list tb_ui_ctrl           $disp]

# ---- 3. 系统集成（全 RTL + 全部模型）----
set all_rtl [lsort [glob -directory $rtl_dir *.v]]
set all_models [lsort [glob -directory $model_dir *.v]]
lappend cases [list tb_system_core       [concat $all_rtl $all_models]]

set pass_cnt 0
set fail_cnt 0
set run_cnt 0
set only ""
if {[info exists ::argv] && [llength $::argv] > 0} {
    set only [lindex $::argv 0]
}
foreach case $cases {
    set tb [lindex $case 0]
    if {$only ne "" && $tb ne $only} {
        continue
    }
    set srcs [concat [lindex $case 1] [list [file join $tb_dir ${tb}.v]]]
    puts "INFO: ===== $tb ====="
    incr run_cnt
    if {[run_one $tb $srcs]} {
        incr pass_cnt
    } else {
        incr fail_cnt
    }
}

if {$run_cnt == 0} {
    error "未找到匹配的 testbench: $only"
}

# 收集帧/列表文件
foreach pat {tb_m8_p3/*.hex tb_m8_main/*.hex tb_oled_ssd1309/*.hex tb_ui_font_test/*.hex} {
    foreach f [glob -nocomplain [file join $work_root $pat]] {
        file copy -force $f [file join $ev_dir [file tail $f]]
    }
}

puts "SIM_SUMMARY: total=$run_cnt pass=$pass_cnt fail=$fail_cnt"
if {$fail_cnt > 0} {
    exit 1
}
