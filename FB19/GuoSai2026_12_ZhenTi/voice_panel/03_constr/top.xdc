# M6 r02 物理顶层约束（按同事《引脚划分与外设接口表（阶段一·最终版）》修正）
# 说明：
#   1. 23 路外设全部走 J2；板载只用时钟/复位/蜂鸣/I2C/LED；
#   2. 全部 IO 为 3.3V 域（LVCMOS33）；
#   3. 键盘列线无外部上拉，使用 FPGA 内部上拉；
#   4. LD3320：SDI=M13、SDO=R17、SCK=N15、CS=M17、RST=M16、IRQ=L15；
#   5. 继电器模块跳线=高电平触发，顶层直连（1=吸合、0=释放）；
#   6. 异步/慢速输入只做 false_path，不做板级 IO 时序预算（见 m6_plan.md §3）。

create_clock -period 20.000 -name sys_clk [get_ports sys_clk]

# ------------------------------------------------------------
# 板载固定资源
# ------------------------------------------------------------
set_property -dict {PACKAGE_PIN R4 IOSTANDARD LVCMOS33} [get_ports sys_clk]
set_property -dict {PACKAGE_PIN U2 IOSTANDARD LVCMOS33} [get_ports sys_rst_n]
set_property -dict {PACKAGE_PIN P16 IOSTANDARD LVCMOS33} [get_ports beep]
set_property -dict {PACKAGE_PIN R6 IOSTANDARD LVCMOS33} [get_ports iic_scl]
set_property -dict {PACKAGE_PIN T4 IOSTANDARD LVCMOS33} [get_ports iic_sda]

# 板载 UART 接收（PC 授时，9600 8N1；TXD=T6 本版未使用）
set_property -dict {PACKAGE_PIN U5 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports uart_rxd]

# LED0 = 板上镜像（与扩展板灯珠同源）；LED1/LED2 = 中/亮档指示；LED3 保留（高电平点亮）
set_property -dict {PACKAGE_PIN R2 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN R3 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN V2 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN Y2 IOSTANDARD LVCMOS33} [get_ports {led[3]}]

# 扩展板灯珠 PWM（F2.0）：L16 → R1 100R → LED 阳极 → GND，高电平点亮
# 电流预算：(3.3 - Vf 1.9~2.1)/100 ≈ 12~14mA 理论值，计入输出内阻实测约 10~11mA；
# 灯珠额定 20mA，属欠驱动，安全。DRIVE 12 是单脚长期连续推荐值。
set_property -dict {PACKAGE_PIN L16 IOSTANDARD LVCMOS33 DRIVE 12 SLEW SLOW} [get_ports lamp_pwm]

# ------------------------------------------------------------
# J2 外设（23 路）
# ------------------------------------------------------------
# ESP32-S3 语音（UART + EN；原 N15/M17/L15 已释放）
set_property -dict {PACKAGE_PIN M13 IOSTANDARD LVCMOS33} [get_ports esp_uart_tx]
set_property -dict {PACKAGE_PIN R17 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports esp_uart_rx]
set_property -dict {PACKAGE_PIN M16 IOSTANDARD LVCMOS33} [get_ports esp_en]

# 4x4 键盘：行输出、列输入（内部上拉）
set_property -dict {PACKAGE_PIN J17 IOSTANDARD LVCMOS33} [get_ports {key_row[0]}]
set_property -dict {PACKAGE_PIN K18 IOSTANDARD LVCMOS33} [get_ports {key_row[1]}]
set_property -dict {PACKAGE_PIN H19 IOSTANDARD LVCMOS33} [get_ports {key_row[2]}]
set_property -dict {PACKAGE_PIN F20 IOSTANDARD LVCMOS33} [get_ports {key_row[3]}]
set_property -dict {PACKAGE_PIN G20 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports {key_col[0]}]
set_property -dict {PACKAGE_PIN L18 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports {key_col[1]}]
set_property -dict {PACKAGE_PIN F21 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports {key_col[2]}]
set_property -dict {PACKAGE_PIN E17 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports {key_col[3]}]

# OLED SSD1309（4 线 SPI）
set_property -dict {PACKAGE_PIN K16 IOSTANDARD LVCMOS33} [get_ports oled_cs_n]
set_property -dict {PACKAGE_PIN N19 IOSTANDARD LVCMOS33} [get_ports oled_sclk]
set_property -dict {PACKAGE_PIN L20 IOSTANDARD LVCMOS33} [get_ports oled_sdin]
set_property -dict {PACKAGE_PIN J21 IOSTANDARD LVCMOS33} [get_ports oled_dc]
set_property -dict {PACKAGE_PIN M20 IOSTANDARD LVCMOS33} [get_ports oled_res_n]

# TB6612 风扇
set_property -dict {PACKAGE_PIN M15 IOSTANDARD LVCMOS33} [get_ports motor_pwm]
set_property -dict {PACKAGE_PIN M18 IOSTANDARD LVCMOS33} [get_ports motor_ain1]
set_property -dict {PACKAGE_PIN M21 IOSTANDARD LVCMOS33} [get_ports motor_ain2]

# 继电器/插座（模块跳线=高电平触发；1=吸合、0=释放）
set_property -dict {PACKAGE_PIN N22 IOSTANDARD LVCMOS33} [get_ports relay_in1]

# ------------------------------------------------------------
# 异步/慢速输入：不参与系统时钟建立/保持分析
# ------------------------------------------------------------
# 复位为异步置位、同步释放
set_false_path -from [get_ports sys_rst_n]
# 键盘列线经扫描消抖，变化远慢于 50MHz
set_false_path -from [get_ports {key_col[*]}]
# LD3320 SDO/IRQ 由外部器件驱动；I2C SDA 为开漏异步双向
set_false_path -from [get_ports {esp_uart_rx iic_sda}]

# ------------------------------------------------------------
# 配置电压与 QSPI 启动（固化到板载 N25Q128 用）
# ------------------------------------------------------------
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
# M[2:0]=001 已固定为 Master SPI/QSPI，无需跳线
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property CONFIG_MODE SPIx4 [current_design]
set_property BITSTREAM.CONFIG.CONFIGRATE 50 [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN PULLUP [current_design]
