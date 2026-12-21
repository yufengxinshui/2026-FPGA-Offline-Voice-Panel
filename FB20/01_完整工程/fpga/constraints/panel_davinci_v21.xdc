# DaVinci ATK-DF7A35 V2.1, XC7A35T-FGG484-2.
create_clock -name sys_clk -period 20.000 [get_ports clk]
set_property -dict {PACKAGE_PIN R4 IOSTANDARD LVCMOS33} [get_ports clk]
set_property -dict {PACKAGE_PIN U2 IOSTANDARD LVCMOS33} [get_ports sys_rst_n]
set_false_path -from [get_ports sys_rst_n]
set_property -dict {PACKAGE_PIN R6 IOSTANDARD LVCMOS33} [get_ports iic_scl]
set_property -dict {PACKAGE_PIN T4 IOSTANDARD LVCMOS33} [get_ports iic_sda]
set_property -dict {PACKAGE_PIN P16 IOSTANDARD LVCMOS33} [get_ports buzzer_enable]

# J2 9-14, native 3.3 V LD3320 SPI pins.
set_property -dict {PACKAGE_PIN M16 IOSTANDARD LVCMOS33} [get_ports ld_cs_n]
set_property -dict {PACKAGE_PIN M15 IOSTANDARD LVCMOS33} [get_ports ld_sck]
set_property -dict {PACKAGE_PIN L15 IOSTANDARD LVCMOS33} [get_ports ld_sdi]
set_property -dict {PACKAGE_PIN L14 IOSTANDARD LVCMOS33} [get_ports ld_sdo]
set_property -dict {PACKAGE_PIN J17 IOSTANDARD LVCMOS33} [get_ports ld_rst_n]
set_property -dict {PACKAGE_PIN K17 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports ld_irq_n]

# J2 15-18, ST7920 serial interface.
set_property -dict {PACKAGE_PIN K18 IOSTANDARD LVCMOS33} [get_ports lcd_cs]
set_property -dict {PACKAGE_PIN K19 IOSTANDARD LVCMOS33} [get_ports lcd_sck]
set_property -dict {PACKAGE_PIN H19 IOSTANDARD LVCMOS33} [get_ports lcd_sid]
set_property -dict {PACKAGE_PIN J19 IOSTANDARD LVCMOS33} [get_ports lcd_rst_n]

# J2 19-22 and 27-30, passive keypad.
set_property -dict {PACKAGE_PIN F20 IOSTANDARD LVCMOS33} [get_ports {keypad_row[0]}]
set_property -dict {PACKAGE_PIN F19 IOSTANDARD LVCMOS33} [get_ports {keypad_row[1]}]
set_property -dict {PACKAGE_PIN K16 IOSTANDARD LVCMOS33} [get_ports {keypad_row[2]}]
set_property -dict {PACKAGE_PIN L16 IOSTANDARD LVCMOS33} [get_ports {keypad_row[3]}]
set_property -dict {PACKAGE_PIN N19 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports {keypad_col_n[0]}]
set_property -dict {PACKAGE_PIN N18 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports {keypad_col_n[1]}]
set_property -dict {PACKAGE_PIN M20 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports {keypad_col_n[2]}]
set_property -dict {PACKAGE_PIN N20 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports {keypad_col_n[3]}]

# J2 31-33, active-high logic to the load drivers.
set_property -dict {PACKAGE_PIN J21 IOSTANDARD LVCMOS33} [get_ports light_pwm]
set_property -dict {PACKAGE_PIN J20 IOSTANDARD LVCMOS33} [get_ports fan_pwm]
set_property -dict {PACKAGE_PIN G20 IOSTANDARD LVCMOS33} [get_ports relay_enable]
# J2 34, tachometer input referenced to 3.3 V.
set_property -dict {PACKAGE_PIN H20 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports fan_tach]
# J2.35, UART TX only, 3.3-V TTL. Connect to the adapter's RX and common GND.
set_property -dict {PACKAGE_PIN L18 IOSTANDARD LVCMOS33 SLEW SLOW} [get_ports debug_uart_tx]
set_property SLEW SLOW [get_ports {ld_cs_n ld_sck ld_sdi ld_rst_n lcd_cs lcd_sck lcd_sid lcd_rst_n light_pwm fan_pwm relay_enable}]

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN PULLUP [current_design]
