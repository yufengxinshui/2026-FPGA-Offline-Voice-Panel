read_verilog -sv [glob rtl/*.sv]
set_property include_dirs {rtl} [current_fileset]
read_xdc constraints/config.xdc
read_xdc constraints/board_pins.xdc
set feedback_enable [lindex $argv 0]
set tach_pulses [lindex $argv 1]
set generics [list -generic FAN_FEEDBACK_ENABLE=$feedback_enable -generic FAN_PULSES_PER_REV=$tach_pulses]
if {[llength $argv] >= 3 && [lindex $argv 2] != 0} {
    lappend generics -generic FAN_LEVELS=[lindex $argv 2]
}
set voice_prompts 0
if {[llength $argv] >= 5 && [lindex $argv 4] == 1} {
    set voice_prompts 1
}
set asrpro_enable 0
if {[llength $argv] >= 6 && [lindex $argv 5] == 1} {
    set asrpro_enable 1
}
if {$asrpro_enable} {
    # ASR-PRO 自带唤醒词和命令词；不接 LD3320 MP3，也不使用动态词表切换。
    lappend generics -generic ASRPRO_BACKEND=1 -generic ASR_TRUE_READBACK=1 -generic DYNAMIC_WAKE_VOCAB=0 -generic ENABLE_VOICE_PROMPTS=0
} elseif {$voice_prompts} {
    lappend generics -generic ENABLE_VOICE_PROMPTS=1
}
synth_design -top panel_davinci_top -part xc7a35tfgg484-2 -directive runtimeoptimized {*}$generics
set has_ila [expr {[llength $argv] >= 4 && [lindex $argv 3] == 1}]
if {$has_ila} { source insert_review_ila.tcl }
opt_design
if {$has_ila} {
    # Preserve the linked design for reproducible debug-IP diagnostics.
    write_checkpoint -force panel_debug_linked.dcp
    # Generated debug-IP cells AND nets carry preservation attributes. Net-level
    # DONT_TOUCH also prevents unused LUT inputs/outputs being disconnected.
    # Leave all application nets and their MARK_DEBUG attributes untouched.
    foreach debug_root {dbg_hub review_ila} {
        set cells [get_cells -quiet -hierarchical -filter "NAME =~ $debug_root/* && DONT_TOUCH == 1"]
        set nets [get_nets -quiet -hierarchical -filter "NAME =~ $debug_root/* && DONT_TOUCH == 1"]
        puts "DEBUG_IP_OPTIMIZE $debug_root cells=[llength $cells] nets=[llength $nets]"
        if {[llength $cells]} { set_property DONT_TOUCH false $cells }
        if {[llength $nets]} { set_property DONT_TOUCH false $nets }
    }
    # 第一次 opt_design 链接调试网表；再次执行逻辑优化，
    # 处理已链接网表，包括调试中枢里的常量逻辑。
    opt_design -propconst -sweep -remap
}
# Ask the implementation tools to optimize for the required headroom without changing RTL.
# Restore original setup uncertainty before reporting, the original +5 ns gate remains.
set_clock_uncertainty -setup 5.0 -from [get_clocks sys_clk] -to [get_clocks sys_clk]
place_design -directive Explore
phys_opt_design -directive Explore
route_design -directive Explore
phys_opt_design -critical_pin_opt -routing_opt
set_clock_uncertainty -setup 0.0 -from [get_clocks sys_clk] -to [get_clocks sys_clk]
if {$has_ila} { write_checkpoint -force panel_debug_routed.dcp }
write_checkpoint -force pre_release_gate.dcp
report_timing_summary -file timing.rpt
report_utilization -file utilization.rpt
report_drc -file drc.rpt
report_power -file power.rpt
if {[llength [get_drc_violations -quiet]] != 0} {
    error "Routed design has DRC violations; see drc.rpt"
}
foreach {analysis threshold} {max 5.0 min 0.0} {
    set worst [get_timing_paths -quiet -delay_type $analysis -max_paths 1]
    if {[llength $worst] != 1 || [get_property SLACK $worst] < $threshold} {
        error "Routed design did not meet $analysis timing margin of $threshold ns; see timing.rpt"
    }
}
if {$has_ila} { write_debug_probes -force debug_nets.ltx }
write_checkpoint -force panel_davinci_routed.dcp
write_bitstream -force panel_davinci.bit
puts "PANEL_DAVINCI_BUILD_PASS"
