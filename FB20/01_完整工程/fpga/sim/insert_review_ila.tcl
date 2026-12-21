# 只连接可编程逻辑网络和现有全局 50 MHz 时钟。
proc one_debug_object {kind objects} {
    if {[llength $objects] != 1} { error "Expected one $kind, got [llength $objects]" }
    return [lindex $objects 0]
}

proc debug_io_fabric_net {name} {
    set port [one_debug_object "port $name" [get_ports -quiet $name]]
    set pin_side [get_nets -quiet -of_objects $port]
    set io [one_debug_object "I/O buffer for $name" \
        [get_cells -quiet -of_objects [get_pins -quiet -of_objects $pin_side]]]
    set fabric_pin [expr {[get_property DIRECTION $port] eq "IN" ? "O" : "I"}]
    set pins [get_pins -quiet -of_objects $io -filter "REF_PIN_NAME == $fabric_pin"]
    return [one_debug_object "fabric net for $name" [get_nets -quiet -of_objects $pins]]
}

proc debug_top_net {name} {
    return [one_debug_object "net $name" [get_nets -quiet -hierarchical -filter "NAME == \"$name\""]]
}

set clock_cells [get_cells -quiet -hierarchical -filter {REF_NAME == BUFG}]
set clock_driver [one_debug_object "single BUFG" $clock_cells]
set sample_clock [one_debug_object "BUFG output net" \
    [get_nets -quiet -of_objects [get_pins -quiet -of_objects $clock_driver -filter {REF_PIN_NAME == O}]]]

set core review_ila
create_debug_core $core ila
set_property -dict {C_DATA_DEPTH 4096 C_EN_STRG_QUAL true C_INPUT_PIPE_STAGES 1 ALL_PROBE_SAME_MU_CNT 2} [get_debug_cores $core]
set_property port_width 1 [get_debug_ports $core/clk]
connect_debug_port $core/clk $sample_clock

set groups {}
foreach io {ld_cs_n ld_sck ld_sdi ld_sdo ld_irq_n ld_rst_n light_pwm fan_pwm relay_enable} {
    lappend groups [debug_io_fabric_net $io]
}
foreach scalar {event_valid scene_busy key_valid compare_valid} {
    lappend groups [debug_top_net $scalar]
}
foreach {bus width} {event_code 6 ui_status 4 voice_apply 3} {
    set group {}
    for {set i 0} {$i < $width} {incr i} {
        lappend group [debug_top_net [format {%s[%d]} $bus $i]]
    }
    lappend groups $group
}

# Stage-1 passive voice diagnostics, plus wake/quiet and key arbitration.
set voice_group {}
for {set i 0} {$i < 64} {incr i} {
    lappend voice_group [debug_top_net [format {controller/voice_diag[%d]} $i]]
}
lappend groups $voice_group
foreach scalar {voice_awake quiet_active} {
    lappend groups [debug_top_net $scalar]
}
set probe 0
foreach nets $groups {
    if {$probe != 0} { create_debug_port $core probe }
    set port $core/probe$probe
    set_property MARK_DEBUG TRUE $nets
    set_property port_width [llength $nets] [get_debug_ports $port]
    connect_debug_port $port $nets
    incr probe
}

