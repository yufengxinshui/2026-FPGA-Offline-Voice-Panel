# 工作交接手册（2026-11-23）

> 交接对象：接替本项目的下一个 AI 执行窗口
> 项目根目录：`D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel/`
> 当前状态：**M0～M6 已通过；M7 进行中（E3 部分完成）；M8 r15 已完成并验收，QSPI 已固化**
> 说明：当前正式构建 `B20261130_204745`（QSPI 自动启动）；键盘 v1.6（3=风扇加速、A=减速、*=确认、#=取消）；v15 手动页/P5 进度条/EEPROM/RTC/冷启动修复均已上板。
> **语音专项调优交接见 `00_doc/voice_recognition_handoff.md`。**
> 第一原则：**只执行用户当前批准的阶段；每个阶段结束即停止，等待用户批准。**

---

## 0. 给新窗口的第一句话

1. 先完整阅读本手册和 §2 的必读文件，不要凭记忆猜项目状态。
2. M2 已由用户 2026-11-22 批准；M3 已由用户 2026-11-23 批准并关闭；M4 已由用户 2026-11-23 验收通过并关闭，并完成第三轮独立复验。
3. M5 r01 已于 2026-11-23 经用户委托复核验收通过；M6 r01 已按用户“开始执行 M6”完成物理 top/XDC/构建与 `BASELINE_SIM`，**待用户验收；未获用户“开始 M7”指令前，不要上板、不要抓 ILA、不要做外设实物测试。**
4. 任何结论必须标 E0～E4；`PENDING_HW` 不得写成通过。
5. 不得修改赛题、PDF、`_render/`；不得读取 `D:/1Desktop/FPGA/1杂物间_AI不需要阅读/`。

---

## 1. 项目与目标

- 赛题：国赛 26-12《基于 FPGA 的离线语音交互式设备控制面板》。
- 开发板：正点原子达芬奇 ATK-DF7A35，FPGA `XC7A35TFGG484-2I`，Vivado 2020.2。
- 目标：离线语音 + 4×4 键盘 + 3 场景 + 128×64 显示 + 风扇/灯/插座/蜂鸣器 + EEPROM 掉电恢复 + 防误触发 + 加分项（RTC 定时、语音+数字）。
- 团队自备开发板、扩展板与两块 5V 电池；外设已按实际采购锁定。

---

## 2. 必读顺序

1. `GuoSai2026_12_ZhenTi/国赛26-12_总指挥基线与执行门控.md`（总规则）
2. `GuoSai2026_12_ZhenTi/赛题26-12.md`（赛题原文转录）
3. 本手册 `voice_panel/00_doc/handover.md`
4. `00_doc/manifest_M0.md`、`manifest_M1.md`、`manifest_M2.md`、`manifest_M3.md`、`manifest_M4.md`、`manifest_M5.md`、`manifest_M6.md`
5. `00_doc/requirements_traceability.md`（B1～B6/I1/I2/D1/A1、Q01～Q10、DEV-01/02/03）
6. `00_doc/m5_plan.md`、`00_doc/m6_plan.md`（M5/M6 计划与执行状态）
7. `00_doc/command_dictionary.md`（词条、仲裁真值表、蜂鸣/显示）
7. `00_doc/interface.md` + `00_doc/pinmap_m2.md`（接口与 pinmap）
8. `00_doc/m2_integration_review.md` + `00_doc/m2_second_check.md`（实际硬件方案与澄清）
9. `00_doc/model_contract.md`、`test_plan.md`、`risk_register.md`
10. `06_evidence/M1_r01/second_check.md`、`06_evidence/M2_r02/second_check.md`、`06_evidence/M4_r01/second_check.md`、`06_evidence/M5_r01/second_check.md`、`06_evidence/M6_r01/second_check.md`

---

## 3. 当前阶段状态与证据

| 阶段 | 状态 | 关键结论 | 证据 |
|---|---|---|---|
| M0 | **已通过** | 资源盘点、需求矩阵、Q01～Q07/U02/U04 决策 | `00_doc/manifest_M0.md` |
| M1 | **已通过** | 灯 3 档 PWM（0/50/100%，1kHz），仿真 22/22 PASS，WNS +13.273ns，板上 ILA 实测三档与升降档 | `06_evidence/M1_r01/`、Build **B20261115_184509** |
| M2 | **已通过** | 实际采购+扩展板锁定；BOM 329.04 元；pinmap 23 路；OLED 官方允许；无确认设计错误 | `06_evidence/M2_r02/second_check.md` |
| M3 | **已通过** | 10 个自检 testbench 全 PASS（180 项检查），E1；干净副本复跑一致、哈希 24/24 一致；OLED/键盘/风扇/蜂鸣/I²C/EEPROM/RTC/仲裁；LED 回归 22/22；用户 2026-11-23 批准 | `06_evidence/M3_r01/`、`00_doc/manifest_M3.md` |
| M4 | **已通过** | LD3320 SPI Mode 1/1MHz；24 写+1 读初始化；19 词；回读 1/2/3 次失败复位；重听；11/11 PASS（M4 909 项，总 1089 项）；哈希 37/37；用户 2026-11-23 验收 | `06_evidence/M4_r01/`、`00_doc/manifest_M4.md` |
| M5 | **已通过** | 仲裁/二次确认/三场景/响应时间/EEPROM 恢复/UI 多界面；15/15 PASS，1407 项（M5 318），0 FAIL；哈希 48/48；用户委托复核验收通过 | `06_evidence/M5_r01/`、`00_doc/manifest_M5.md` |
| M6 | **r02 待验收** | 物理 top/XDC 接 23 路 J2；按同事接口表修正 LD3320 六线与继电器极性；构建 WNS 10.424ns/WHS 0.063ns、0 DRC Error；15/15 PASS，1407 项；显示以 OLED 为准（用户 2026-11-25 确认） | `06_evidence/M6_r02/`、`00_doc/manifest_M6.md`、Build **B20261123_201105** |

- M1 基线：`05_out/B20261115_184509_top.bit/.ltx`（未改动）。
- M6 构建：`05_out/B20261123_201105_top.bit/.ltx`（r02）；`05_out/LATEST_BUILD.txt` 已指向该构建；r01 = `B20261123_192006`。
- M2 只做文档与选型，未改 RTL/XDC/构建脚本。

---

## 4. 已冻结的用户决策

| 编号 | 决策 |
|---|---|
| Q01 | 灯只做 **3 档**：关 0% / 中 50% / 亮 100%，1kHz；登记偏离 **DEV-01**（原文“4 级”字面未满足） |
| Q02 | 普通模式：灯中（50%）、风扇低速、插座断、蜂鸣器可鸣 |
| Q03 | 离家模式含静音（灯关、风扇停、插座断、静音） |
| Q04 | 手动锁按对象独立 10s（灯/风扇/插座/静音）；场景命令逐设备跳过锁定项 |
| Q05 | 场景执行中：键盘/语音直接命令立即抢占并取消剩余步骤；语音场景命令忙则拒绝 |
| Q06 | 歧义确认：键盘 1～4 选、* 确认、# 取消、10s 超时（v1.6） |
| Q07 | 静音下全部蜂鸣不响；“静音”命令的提示音在置静音前发出 |
| Q08 | **已确认（2026-11-23）**：有效按键、有效语音交互、确认操作刷新 10s；RTC 每秒刷新与 LCD 扫描不刷新 |
| Q09 | 风扇第 3 档不启用；M9 前确认 |
| Q10 | 手动微调不保存；M5 保持（沿用“不保存”） |
| U02 | 无万用表/示波器；所有板级证据走 **Vivado ILA**，bit/ltx 必须同批次 |
| U04 | 板载蜂鸣器/RTC/EEPROM 允许用于实物验收 |
| DEV-02 | M1 实物照片证据豁免，以 ILA CSV/VCD 替代 |
| 官方澄清 | **允许 OLED，128×64 即可**（2026-11-22）；**DEV-03 关闭** |

---

## 5. 实际硬件方案（已锁定）

### 5.1 BOM（合计 329.04 元）

| 项目 | 数量 | 用途 |
|---|---:|---|
| LD3320（长条，UNV-LD3320-SPI） | 2 | 语音，5V 模块，板载 RT9193-33 与晶振，IO 3.3V |
| 4×4 薄膜矩阵键盘 | 2 | 键盘，8 线 |
| 1 路 5V 光耦继电器 | 2 | 插座；**当前隔离，暂不测** |
| TLV75733PDBVR | 2 | 扩展板 5V→3.3V，1A |
| SS12D10 开关 | 2 | 扩展板电源开关 |
| 0603 1uF/100nF、排针排母、杜邦线、DC 接口 | 1 批 | 扩展板/接线 |
| 1.54 寸 OLED（SSD1309，128×64，3.3V，7 针） | 2 | 显示，官方允许 |
| TB6612FNG 模块 | 2 | 电机驱动 |
| 5V 锂电池组（18650，DC5525） | 2 | 开发板/扩展板独立供电 |
| 130 有刷电机（已有件） | 1 | 风扇，1～6V/0.35～0.4A |

### 5.2 电源架构

```text
5V 电池 A → 达芬奇 5V 电源扩展口（禁止接 DC 6~16V 口）
5V 电池 B → 扩展板 DC2 → SS12D10 → +5V
                                 ├─ TLV75733 → +3.3V（OLED、TB6612 VCC）
                                 ├─ LD3320（板载 RT9193 再降 3.3V）
                                 ├─ 5V 继电器（H7；当前隔离）
                                 └─ TB6612 VM → 130 电机
核心板 GND ↔ 扩展板 H10 GND（已确认共地；只共地不共 5V）
```

- 两块电池**电源独立**，但**必须共地**；用户已确认共地。
- H7 = 扩展板 +5V（6 脚并联）；H10 = GND（6 脚并联）。
- 不要把 H7 的 +5V 接到核心板 5V；不要 USB 与电池同时供电。

### 5.3 实际 pinmap（23 路，全部 J2）

| 外设 | 信号 | FPGA 管脚 | J2 脚 |
|---|---|---|---:|
| 语音 LD3320 | ld3320_sdi / sdo / sck / cs / rst / irq | M13 / R17 / N15 / M17 / M16 / L15 | 1/3/5/7/9/11 |
| 键盘 | key_row[0..3] | J17 / K18 / H19 / F20 | 13/15/17/19 |
| 键盘 | key_col[0..3] | G20 / L18 / F21 / E17 | 33/35/37/39 |
| OLED | oled_scl / sda / res / dc / cs | N19 / L20 / M20 / J21 / K16 | 27/23/29/31/21 |
| 电机 TB6612 | motor_pwm / ain1 / ain2 | M15 / M18 / M21 | 10/36/43 |
| 继电器 | relay_in1 | N22 | 41 |

- 全部 3.3V 域；J3 不使用；未占用时钟/复位/DDR3/配置脚。
- **LD3320 六线顺序 r02 已修正**：SDI=M13、SDO=R17、SCK=N15、CS=M17、RST=M16、IRQ=L15；依据 H11 排针 + 模块手册，原 M2 表顺序有误。
- OLED 7 针：**1=GND、2=VCC(3.3V)、3=SCL、4=SDA、5=RES、6=DC、7=CS**；H6 与手册一致。
- 同事接口表把显示写成 12864B（ST7920）；**用户 2026-11-25 确认该项有误，以本项目 SSD1309 OLED 为准**，J21=DC。
- TB6612 STBY 在扩展板上固定接 +3.3V（常使能）；停转用 AIN1=AIN2=0、PWM=0。
- 键盘列线使用 FPGA 内部上拉；XDC 需 `PULLTYPE PULLUP`。
- 继电器模块 **跳线=高电平触发**（红色=状态灯、绿色=电源灯）；顶层直连，1=吸合、0=释放；上电默认释放；插座隔离，N22 暂不接负载。

---

## 6. 模块实现要点（M3/M4 必看）

### 6.1 OLED SSD1309（M3）

- 1.54 寸，128×64，4 线 SPI，3.3V；无 MISO、无 busy 引脚。
- 命令/数据由 DC 区分；CS 低有效；RES 低有效。
- **无中文字库**：需在 FPGA 内建 16×16 汉字点阵 ROM（已实现 128 字 × 32B ≈ 4KB，实际使用 100 字），按 8 字/行 × 4 行布局。
- 刷新率与局部刷新在 M3 仿真（整帧约 2.7ms）；实物刷新与亮度在 M7 实测；不得阻塞执行器路径。

### 6.2 LD3320（M4）

- 5V 模块（板载 RT9193-33、晶振），IO 3.3V；SPI 模式。
- 写：`0x04` + addr + data；读：`0x05` + addr + data；CS 全程有效。
- 复位：RSTB 低→高，再对 CS 做一次低→高。
- 词条：拼音字符串，最多 50 条；结果读 `C5/C7/C9/CB`，状态读 `B2/BF`。
- “回读校验”实现为读 BF/BA + C5 + 再读状态；连续 3 次失败复位芯片。
- 模块丝印 MI=MISO、MO=MOSI，接线注意方向。

### 6.3 TB6612 + 130 电机（M3）

- AIN1/AIN2 方向、PWMA 调速；STBY 常高；PWM 目标 20kHz。
- 130 电机 1～6V/0.35～0.4A，VM=5V；加 1A 自恢复保险 + 100ms 软启动；堵转按 1.5～2A 预留。
- 电机输出 AM1/AM2 只在 H8 的 4/5 脚，**不得接 FPGA**。

### 6.4 键盘（M3/M7）

- 4×4 薄膜矩阵，8 线；实物布局 `1 2 3 A / 4 5 6 B / 7 8 9 C / * 0 # D`。
- 消抖 ≤5ms（0.5ms 采样、连续 9 次判稳（4ms 窗口），最坏按下→事件 ≈4.6ms）；有效按键单次事件；内部上拉。
- M7 实测：`1/2` 灯加减、`3` 插座切换、`A/4` 风扇加减、`5/6/B` 场景、`7` 静音、`C` 回主界面均正常。
- 确认态按 Q06：`1~4` 选候选、`#` 确认、`*` 取消；M7 已修正 rtl 中误用的 */0/#/D 候选映射。
- M7 优化：手动模式界面只显示 2s，随后回主界面；10s 手动锁仍在后台保持。

### 6.5 继电器/插座（M7 实测）

- 2 路 5V 光耦继电器，N22 控制；红色=状态灯、绿色=电源灯；**跳线设为高电平触发**。
- M7 实测：原顶层按低触发反相，导致“插座断时红灯亮”；已改为直连，`socket_on=1 → relay_in1=1` 吸合。
- 保持不接 220V；后续用 ILA 或 5V 低压负载验证通断。

### 6.6 RTC/EEPROM（M3）

- PCF8563（0x51）与 AT24C64（0x50）共用 IIC1（R6/T4），必须互斥访问。
- RTC 无 INT 引出，只能 1s 轮询。
- EEPROM：32B 页、写周期 10ms、A/B 双副本 + CRC + 写后回读；后台写，不阻塞执行器。

---

## 7. 工程与脚本现状

| 文件 | 作用 |
|---|---|
| `01_rtl/top.v` | **M6 物理顶层**：实例化 system_core + 4 探针 ILA |
| `01_rtl/led_pwm.v`、`light_level_ctrl.v`、`dbg_key_filter.v` | M1 LED 原型（3 档，1kHz） |
| `01_rtl/tick_gen.v`、`framebuffer_128x64.v`、`font_rom_16x16.v`、`text_renderer_128x64.v`、`ui_status_screen.v`、`oled_ssd1309_spi.v` | M3 OLED 链路 |
| `01_rtl/key_matrix_scan.v`、`fan_ctrl.v`、`beep_ctrl.v` | M3 键盘/风扇/蜂鸣 |
| `01_rtl/i2c_master.v`、`eeprom_store.v`、`pcf8563_rtc.v`、`bus_arbiter.v` | M3 I²C/EEPROM/RTC/仲裁 |
| `01_rtl/ld3320_spi.v`、`ld3320_ctrl.v` | M4 LD3320 SPI Mode 1 + 语音控制器 |
| `01_rtl/cmd_arbiter.v`、`scene_sequencer.v`、`ui_ctrl.v`、`ui_message_screen.v`、`socket_ctrl.v`、`system_core.v` | M5 仲裁/场景/UI/插座/系统集成 |
| `01_rtl/ip/ila_0/` | ILA IP（深度 65536） |
| `02_sim/tb/*.v` | M1 三个 + M3 七个 + M4 一个 + M5 四个自检 tb |
| `02_sim/models/model_ssd1309.v`、`model_keypad_4x4.v`、`model_i2c_dev.v`、`model_ld3320.v` | M3/M4/M5 行为模型 |
| `03_constr/top.xdc` | **M6 物理约束**：23 路 J2 + 板载 9 端口，LVCMOS33，key_col 上拉 |
| `99_script/build.tcl` | 干净重建、bit/ltx、报告、Build ID/哈希 |
| `99_script/run_sim.tcl` | M1 仿真自检 |
| `99_script/run_sim_m3.tcl` | M3 全量仿真回归（M1 3 个 + M3 7 个） |
| `99_script/run_sim_m4.tcl` | M4 全量仿真回归（M1 3 个 + M3 7 个 + M4 1 个） |
| `99_script/run_sim_m5.tcl` | M5 全量仿真回归（15 个 TB） |
| `99_script/run_sim_m6.tcl` | M6 仿真基线（同 15 个 TB，日志落 M6 证据） |
| `99_script/ila_capture_now.tcl` | ILA 立即抓取（默认不重下载） |
| `05_out/` | Build 产物；`LATEST_BUILD.txt` 指向 M1 基线 |
| `06_evidence/M0_r01`、`M1_r01`、`M2_r02`、`M3_r01`、`M4_r01`、`M5_r01` | 阶段证据 |

- Vivado：`D:\Work\Xilinx\Vivado\2020.2`；器件 `xc7a35tfgg484-2`；下载器 Digilent 210512180081。
- 脚本内不写死个人绝对路径；构建/仿真使用项目根相对路径。
- M1 构建命令：
  ```powershell
  & "D:\Work\Xilinx\Vivado\2020.2\bin\vivado.bat" -mode batch -notrace -source "99_script\build.tcl" -log "05_out\build_console.log" -nojournal
  ```
- 仿真：`vivado -mode batch -notrace -source 99_script/run_sim.tcl`
- M3 全量仿真：`vivado -mode batch -notrace -source 99_script/run_sim_m3.tcl -log 05_out/m3_sim_console.log -nojournal`
- M4 全量仿真：`vivado -mode batch -notrace -source 99_script/run_sim_m4.tcl -log 05_out/m4_sim_console.log -nojournal`
- ILA 抓取：`$env:CAP_NAME="hw_level1"; vivado -mode batch -notrace -source 99_script/ila_capture_now.tcl`

---

## 8. M3/M4 任务与完成情况（E1）

> M3 已按 §8.2 顺序完成：OLED -> 键盘 -> 风扇/蜂鸣 -> I²C/EEPROM/RTC -> LED 回归；继电器/插座保持接口占位、暂缓。
> 证据：`06_evidence/M3_r01/`（10 个仿真日志、environment、metrics、result）；阶段清单：`00_doc/manifest_M3.md`。
> M3 已于 2026-11-23 获用户批准。
> M4 已完成 LD3320 语音控制器与模型，11/11 PASS；证据：`06_evidence/M4_r01/`；阶段清单：`00_doc/manifest_M4.md`。

### 8.1 启动条件

> 以下条件已满足：M2 于 2026-11-22 获用户批准；M3 r01 已按本手册执行完毕。

- 用户明确批准 M2；
- 未发现其他窗口正在改同一文件（本项目曾出现并行修改，编辑前必须重新 Read）；
- 只改 M3 授权范围内的 RTL/模型/testbench/文档，不改 M1 基线 bit/ltx。

### 8.2 M3 范围（建议顺序）

1. **OLED SSD1309 SPI 驱动 + 字模 ROM + UI 字段布局**（最高优先级）
2. **4×4 键盘扫描/消抖 + 键盘模型**
3. **风扇 PWM/TB6612 + 蜂鸣器**
4. **I²C 主控 + AT24C64/PCF8563 模型 + EEPROM 双副本/CRC**
5. **LED 回归**（M1 3 档不退化）
6. 继电器/插座：**暂缓**，只保留接口/模型占位

### 8.3 M3 交付

- `01_rtl/` 新模块（一文件一模块）
- `02_sim/models/`、`02_sim/tb/`、`02_sim/vectors/`
- 自检日志到 `06_evidence/M3_r01/sim/`
- `00_doc/manifest_M3.md`、需求矩阵/风险同步更新
- **只到 E1**；不做 E3/E4，不声称实物通过。

### 8.4 M4 完成情况（r01，E1，已验收）

- SPI Mode 1（SCLK 空闲低、下降沿有效）、1MHz、24bit、写 `0x04`/读 `0x05`、CS 全程低。
- RSTB 复位 + CS 低→高激活；24 写 + 1 读初始化；19 词（ID 0x01~0x13）；10 写 ASR 启动。
- 结果读 `2B/29/02/BF/B2/BA/C5`；再读 `BF/BA` 回读校验；1/2/3 次失败重试；第 3 次失败 `voice_abnormal` + 复位芯片。
- 结果后清 `2B/1C` 并重发 ASR 启动序列（重听）；初始化失败 3 次重试后 `init_error`。
- 回归：11/11 PASS，1089 项检查（M4 909），0 FAIL；干净副本 11/11；哈希 37/37。
- 限制：实物 SPI 波形、IRQ 时序、C5 读后行为、识别率/噪声 `PENDING_HW`（M7）。

### 8.5 M5 完成情况（r01，E1，已验收）

- 仲裁：10s 手动锁、5s 静默、歧义确认 10s、场景忙拒绝/抢占、键盘手动优先；Q08 活动脉冲。
- 场景：普通/睡眠/离家；灯 T0+0、风扇 T0+200ms、插座 T0+400ms；锁定跳过、栅格不压缩。
- UI：主界面 + 10 个消息/状态界面；2s 临时消息；10s 无操作回主界面；RTC 秒刷新不重置。
- 系统：`system_core` 集成语音/键盘/仲裁/场景/EEPROM/RTC/OLED/执行器；EEPROM 上电恢复与场景后台保存；双 I²C 主机仲裁。
- 回归：15/15 PASS，1407 项检查（M5 318），0 FAIL；干净副本 15/15；哈希 48/48；用户 2026-11-23 委托复核验收通过。
- 限制：物理 top/XDC/构建 M6；插座实物 M7；响应时间实物 M8；确认界面无高亮。

### 8.6 后续阶段

- M6：**r02 已执行，待用户验收**。按同事接口表修正 LD3320 六线（SDI=M13/SDO=R17/SCK=N15/CS=M17）与继电器极性；Build `B20261123_201105`（WNS 10.424ns / WHS 0.063ns，0 DRC Error）；15/15 PASS 形成 `BASELINE_SIM`；显示以 OLED 为准（2026-11-25 用户确认）。**M7 实测继电器模块为高电平触发，已改为直连。**
- M7：到货单模块 E3（OLED/键盘/LD3320/TB6612；继电器恢复时再测）。
- M8：整机 E4，形成 `BASELINE_BASIC_HW`。
- M9：RTC 定时、10s 预告、语音+数字；M8 回归不得退化。
- M10/M11：可靠性统计、交付与答辩。

---

## 9. 红线与硬约束

1. **阶段门控**：只执行用户批准的阶段；阶段结束即停止。
2. **证据等级**：E0 资料、E1 仿真、E2 板载 LED/ILA、E3 单模块、E4 整机；不得混用。
3. **不伪造**：不得编造识别率、照片、波形、实测值；失败日志保留。
4. **验证不改 DUT**：验证执行者只写模型/向量/tb/检查器；改设计由集成负责人执行。
5. **XDC/top/构建/ILA**：只由集成负责人维护；跨模块接口变更先提交变更单。
6. **电源安全**：5V 电池不接 DC 6～16V 口；只共地不共 5V；USB 与电池不同时供电。
7. **OLED**：1=GND、2=3.3V，已确认；若换屏/换板必须重新核对。
8. **电机**：AM1/AM2 不得接 FPGA；先空载再带桨；加保险/软启动。
9. **继电器**：当前隔离；恢复时只接低压负载，不接市电。
10. **并发修改**：编辑前重新 Read 文件；发现他人改动先合并/确认，不覆盖。

---

## 10. 已知风险与未决项

| 编号 | 项 | 状态/处理 |
|---|---|---|
| —— | M6 r02 已返工核验，待用户验收 | 未获用户“开始 M7”指令前不上板、不抓 ILA、不做外设实物测试 |
| M6 | 构建/时序已通过，未上板 | 实物功能 M7/M8 |
| M6 | ~~显示选型冲突~~ | **已关闭**：用户 2026-11-25 确认同事表显示项有误，SSD1309 OLED 为准 |
| M6 | WHS 仅 0.063ns | 构建可用；M7 复核 |
| M6 | ILA 仅 4 探针 | M7/M8 按需扩展并重构建 |
| M5 | 插座/继电器实物未验证 | M7 |
| M5 | 确认界面无高亮/反显 | 说明书说明 |
| M5 | 上电首次 RTC 读可能与 EEPROM 装载冲突 | 1s 轮询恢复；M7 实测 |
| M2 | 5V 电池容量/极性/续航未实测 | 到货 M7 用万用表确认 |
| M3 | OLED 字模 ROM/刷新率 | **已实现（E1，M3 r01）**；实物显示/对比度 M7 |
| M3 | EEPROM/RTC 行为模型与实物差异 | **E1 通过**；真实总线/写周期/断电恢复 M7 |
| M4 | LD3320 语音控制器 | **已实现（E1，M4 r01）**；实物 SPI/IRQ/C5/识别率 M7 |
| M7 | 键盘行列方向未逐键确认 | M7 通断测试后写 RTL 映射 |
| M7 | LD3320 噪声识别率未实测 | M7 统计；不达标评估 SYN7318 |
| 暂缓 | 继电器 3.3V 触发/默认态 | 恢复插座时再测；B2 插座 PENDING |
| DEV-01 | 灯 3 档 vs 原文“4 级” | 已用户确认；说明书/答辩主动说明 |
| R23 | 最终成果物仍需“现场效果演示截图” | M11 由 ILA 数据生成/补拍 |
| U01 | 实物板丝印版本未肉眼核对 | 方便时核对，不影响当前结论 |

---

## 11. 新窗口交接检查清单

- [ ] 读完 §2 的必读文件，尤其是总指挥基线与 M6 manifest。
- [x] M3 已获用户批准（2026-11-23）。
- [x] M4 已获用户验收（2026-11-23），并完成第三轮独立复验。
- [ ] 检查是否有其他窗口正在修改 `00_doc`/`01_rtl`；编辑前重新 Read。
- [ ] 确认 M1 基线 `B20261115_184509` 未被改动；M6 构建为 `B20261123_201105`（r02）。
- [x] M5 r01 已执行完毕并通过用户委托复核验收。
- [x] M6 r02 已按同事接口表返工完成；**待用户验收；未获“开始 M7”前不进入 M7**。
- [ ] 每完成一个模块，跑自检、落 `06_evidence/M*_*/`、更新 manifest/风险。
- [ ] 阶段结束提交“待总指挥验收”；不自行宣布通过，不进入下一阶段。

---

## 12. 文件索引

| 内容 | 路径 |
|---|---|
| 总规则 | `GuoSai2026_12_ZhenTi/国赛26-12_总指挥基线与执行门控.md` |
| 赛题 | `GuoSai2026_12_ZhenTi/赛题26-12.md` |
| 需求/决策/偏离 | `voice_panel/00_doc/requirements_traceability.md` |
| M0/M1/M2/M3/M4/M5/M6 manifest | `00_doc/manifest_M0.md`、`manifest_M1.md`、`manifest_M2.md`、`manifest_M3.md`、`manifest_M4.md`、`manifest_M5.md`、`manifest_M6.md` |
| 实际硬件方案 | `00_doc/m2_integration_review.md` |
| P1～P6 二次核实 | `00_doc/m2_second_check.md` |
| 实际 pinmap | `00_doc/pinmap_m2.md` |
| M4 计划 | `00_doc/m4_plan.md` |
| M5 计划 | `00_doc/m5_plan.md` |
| 命令/仲裁 | `00_doc/command_dictionary.md` |
| 接口 | `00_doc/interface.md` |
| 模型契约 | `00_doc/model_contract.md` |
| 测试计划 | `00_doc/test_plan.md` |
| 风险 | `00_doc/risk_register.md` |
| 电源预算 | `00_doc/power_budget.csv` |
| M1 证据 | `06_evidence/M1_r01/` |
| M2 二次核验 | `06_evidence/M2_r02/second_check.md` |
| M3 结果与证据 | `06_evidence/M3_r01/result.md`、`06_evidence/M3_r01/second_check.md`、`06_evidence/M3_r01/sim/` |
| M4 结果与证据 | `06_evidence/M4_r01/result.md`、`06_evidence/M4_r01/second_check.md`、`06_evidence/M4_r01/sim/` |
| M5 结果与证据 | `06_evidence/M5_r01/result.md`、`06_evidence/M5_r01/second_check.md`、`06_evidence/M5_r01/accept_check/`、`06_evidence/M5_r01/sim/` |

---

**交接状态：M4 已于 2026-11-23 验收通过并关闭，并完成第三轮独立复验；M5 r01 已于 2026-11-23 执行完毕并经用户委托复核验收通过、关闭；未获用户“开始 M6”指令前不得进入 M6、不得生成 bit。**
