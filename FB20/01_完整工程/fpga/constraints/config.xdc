# DaVinci Lite 1V0, XC7A35T-FGG484; 50 MHz onboard oscillator.
create_clock -name sys_clk -period 20.000 [get_ports clk]
set_false_path -from [get_ports sys_rst_n]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN PULLUP [current_design]

# Display domain derives from the board oscillator; keep both domains timed.
create_generated_clock -name display_clk -source [get_ports clk] -divide_by 2 [get_pins display_clk_buf/O]
