# M6 r02 仿真基线脚本（按同事接口表返工后）：与 M5 相同的 15 个 testbench
# 用法：vivado -mode batch -notrace -source 99_script/run_sim_m6_r02.tcl
# 说明：全部路径相对项目根；日志落 06_evidence/M6_r02/sim/；不改 M5/r01 证据
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set model_dir  "$root/02_sim/models"
set tb_dir     "$root/02_sim/tb"
set work_root  "$root/04_prj/sim_m6_r02"
set ev_dir     "$root/06_evidence/M6_r02/sim"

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

proc write_log {path text} {
    set fh [open $path w]
    puts $fh $text
    close $fh
}

# {testbench {RTL 文件...} {模型文件...}}
set cases {
    {tb_led_pwm             {led_pwm.v} {}}
    {tb_light_level_ctrl    {light_level_ctrl.v} {}}
    {tb_dbg_key             {dbg_key_filter.v} {}}
    {tb_oled_ssd1309        {tick_gen.v framebuffer_128x64.v font_rom_16x16.v text_renderer_128x64.v ui_status_screen.v oled_ssd1309_spi.v} {model_ssd1309.v}}
    {tb_key_matrix_scan     {tick_gen.v key_matrix_scan.v} {model_keypad_4x4.v}}
    {tb_fan_ctrl            {tick_gen.v fan_ctrl.v} {}}
    {tb_beep_ctrl           {tick_gen.v beep_ctrl.v} {}}
    {tb_i2c_eeprom          {i2c_master.v eeprom_store.v} {model_i2c_dev.v}}
    {tb_pcf8563_rtc         {tick_gen.v i2c_master.v pcf8563_rtc.v} {model_i2c_dev.v}}
    {tb_bus_arbiter         {bus_arbiter.v} {}}
    {tb_ld3320_ctrl         {ld3320_spi.v ld3320_ctrl.v} {model_ld3320.v}}
    {tb_cmd_arbiter         {tick_gen.v cmd_arbiter.v} {}}
    {tb_scene_sequencer     {tick_gen.v scene_sequencer.v} {}}
    {tb_ui_ctrl             {tick_gen.v ui_ctrl.v ui_status_screen.v ui_message_screen.v text_renderer_128x64.v font_rom_16x16.v framebuffer_128x64.v} {}}
    {tb_system_core         {tick_gen.v key_matrix_scan.v ld3320_spi.v ld3320_ctrl.v cmd_arbiter.v scene_sequencer.v led_pwm.v fan_ctrl.v beep_ctrl.v socket_ctrl.v ui_ctrl.v ui_status_screen.v ui_message_screen.v text_renderer_128x64.v font_rom_16x16.v framebuffer_128x64.v oled_ssd1309_spi.v eeprom_store.v pcf8563_rtc.v bus_arbiter.v i2c_master.v system_core.v} {model_ld3320.v model_keypad_4x4.v model_i2c_dev.v model_ssd1309.v}}
}

set fail_cnt 0
set pass_cnt 0

foreach case $cases {
    set tb    [lindex $case 0]
    set rtls  [lindex $case 1]
    set mods  [lindex $case 2]

    puts "INFO: ===== $tb ====="
    set wd [file join $work_root $tb]
    file mkdir $wd

    set srcs {}
    foreach f $rtls {
        lappend srcs [file join $rtl_dir $f]
    }
    foreach f $mods {
        lappend srcs [file join $model_dir $f]
    }
    lappend srcs [file join $tb_dir ${tb}.v]

    set old_dir [pwd]
    cd $wd

    set all_ok 1
    set out ""

    if {[catch {exec $xvlog -work work {*}$srcs 2>@1} out]} {
        set all_ok 0
    }
    write_log [file join $wd xvlog.log] $out
    if {!$all_ok} {
        write_log [file join $ev_dir "${tb}_xvlog.log"] $out
        cd $old_dir
        puts "SIM_RESULT $tb FAIL (xvlog)"
        incr fail_cnt
        continue
    }

    if {[catch {exec $xelab -debug typical $tb -s ${tb}_sim 2>@1} out]} {
        set all_ok 0
    }
    write_log [file join $wd xelab.log] $out
    if {!$all_ok} {
        write_log [file join $ev_dir "${tb}_xelab.log"] $out
        cd $old_dir
        puts "SIM_RESULT $tb FAIL (xelab)"
        incr fail_cnt
        continue
    }

    if {[catch {exec $xsim ${tb}_sim -runall 2>@1} out]} {
        set all_ok 0
    }
    cd $old_dir
    write_log [file join $wd xsim.log] $out
    write_log [file join $ev_dir "${tb}.log"] $out

    set pass [expr {$all_ok && [regexp {SELFCHECK: PASS} $out]}]
    if {$pass} {
        puts "SIM_RESULT $tb PASS"
        incr pass_cnt
    } else {
        puts "SIM_RESULT $tb FAIL (xsim/selfcheck)"
        incr fail_cnt
    }
}

puts "SIM_SUMMARY: total=[llength $cases] pass=$pass_cnt fail=$fail_cnt"
if {$fail_cnt > 0} {
    exit 1
}
