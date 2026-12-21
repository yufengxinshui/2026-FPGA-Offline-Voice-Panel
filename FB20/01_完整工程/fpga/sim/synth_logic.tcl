read_verilog -sv [glob rtl/*.sv]
set_property include_dirs {rtl} [current_fileset]
read_xdc logic_clock.xdc
synth_design -top [lindex $argv 0] -part xc7a35tfgg484-2
report_utilization -file logic_utilization.rpt
report_timing_summary -file logic_timing.rpt
puts "PANEL_LOGIC_SYNTH_PASS"
