# M6 实施计划：物理顶层、约束、构建与仿真基线（BASELINE_SIM）

| 项 | 内容 |
|---|---|
| 阶段 | M6（物理 `top.v` + XDC + 构建/时序 + 全量仿真基线） |
| 日期 | 2026-11-23 |
| 依据 | `handover.md` §8.6/§9；总指挥基线 §6 M6；`pinmap_m2.md`；`interface.md`；`test_plan.md` TC-BUILD-01；M5 manifest |
| 授权 | 用户 2026-11-23“好的，开始执行 M6” |
| 状态 | **r01 已完成；r02 按同事接口表返工完成（Build `B20261123_201105`）；接口表差异全部关闭；待用户验收；M7 未开始** |
| 证据上限 | **E1（仿真）+ 构建/时序报告**；不声称 E2/E3/E4，不做 ILA 实测 |
| 前置 | M1～M5 已验收；M5 `system_core` 15/15 PASS；M1 基线 `B20261115_184509` 不得覆盖 |

---

## 1. 目标与边界

### 1.1 本阶段目标

1. **物理顶层**：重写 `01_rtl/top.v`，实例化 `system_core`，接入全部板载与 J2 外设端口；不含业务状态机。
2. **约束**：重写 `03_constr/top.xdc`，覆盖 23 路 J2 + 板载时钟/复位/蜂鸣/I²C/LED，电平 LVCMOS33、键盘列内部上拉。
3. **构建**：执行干净构建，生成新 Build ID 的 bit/ltx（同批次），记录 WNS/WHS、资源、DRC、IO 报告。
4. **仿真基线**：`run_sim_m5.tcl` 15 个 testbench 全量回归，形成 `BASELINE_SIM`。
5. **硬件差距审查**：列出全部 `PENDING_HW` 与对应 M7/M8 测试编号；本阶段不虚假关闭。

### 1.2 明确不做（边界）

- 不做 M7 外设实物测试、不做 ILA 抓取、不声称任何 E2/E3/E4 结论。
- 不修改 `system_core` 及 M5 已验证业务逻辑；不改 M5 的 15 个 testbench。
- 不覆盖 M1 基线 `B20261115_184509`；新构建使用新 Build ID。
- 不做 M9 加分项（RTC 定时、语音+数字）；`rtc_event` 仍固定 0。
- 不修改赛题/PDF/`_render/`，不修改同事工程。

---

## 2. 物理顶层设计

### 2.1 端口（全部为物理端口）

| 端口 | 方向 | 说明 |
|---|---|---|
| `sys_clk` / `sys_rst_n` | in | 50MHz / 低有效复位 |
| `key_row[3:0]` / `key_col[3:0]` | out / in | 4×4 键盘；列线内部上拉 |
| `ld3320_sdi/sck/cs/rst` | out | LD3320：M13/N15/M17/M16（r02 修正） |
| `ld3320_sdo/irq` | in | LD3320：R17/L15（r02 修正） |
| `oled_cs_n/sclk/sdin/dc/res_n` | out | SSD1309 4 线 SPI |
| `motor_pwm/ain1/ain2` | out | TB6612 |
| `relay_in1` | out | 继电器（M7 实测模块跳线=高电平触发，顶层直连） |
| `beep` | out | 板载蜂鸣器 |
| `iic_scl` / `iic_sda` | out / inout | 板载 EEPROM + RTC |
| `led[3:0]` | out | LED0=灯光 PWM；LED1/2=中/亮档指示；LED3=灭 |

- `top` 只做实例化与连线；参数取 `system_core` 默认值（CLK_HZ=50MHz、SCLK=1MHz、OLED_CLK_DIV=8、I2C=100kHz）。
- ILA：沿用 M1 的 4 探针 IP（2/1/1/1，深度 65536），探针映射 `dbg_light_level[1:0]`、`light_pwm`、`dbg_voice_event`、`dbg_key_event`；仅 `USE_ILA` 综合时例化，仿真不例化。
- 灯光实物仍以 LED0 为原型（与 M1 E2 一致）；J2 23 路中不含灯光输出。

### 2.2 物理管脚（与 `pinmap_m2.md` 一致）

| 外设 | 信号 | 管脚 |
|---|---|---|
| 语音 | sdi/sdo/sck/cs/rst/irq | M13/R17/N15/M17/M16/L15 |
| 键盘 | row[0..3] | J17/K18/H19/F20 |
| 键盘 | col[0..3] | G20/L18/F21/E17 |
| OLED | cs_n/sclk/sdin/dc/res_n | K16/N19/L20/J21/M20 |
| 风扇 | pwm/ain1/ain2 | M15/M18/M21 |
| 继电器 | relay_in1（低有效） | N22 |
| 板载 | sys_clk/sys_rst_n/beep | R4/U2/P16 |
| 板载 | iic_scl/iic_sda | R6/T4 |
| 板载 | led[0..3] | R2/R3/V2/Y2 |

---

## 3. XDC 约束口径

1. 全部端口 `PACKAGE_PIN` + `IOSTANDARD LVCMOS33`，无未约束 IO。
2. `create_clock -period 20.000 -name sys_clk [get_ports sys_clk]`。
3. `key_col[*]` 加 `PULLTYPE PULLUP`（键盘无外部上拉）。
4. 异步/慢速输入 `sys_rst_n`、`key_col[*]`、`ld3320_sdo`、`ld3320_irq`、`iic_sda` 设 `set_false_path`，并在注释中说明原因（异步复位/消抖/SPI 慢速/开漏）；输出路径按系统时钟分析。
5. `CFGBVS VCCO`、`CONFIG_VOLTAGE 3.3` 与官方一致；不占用配置/DDR3/J3。

---

## 4. 构建与门槛（TC-BUILD-01）

```powershell
& "D:\Work\Xilinx\Vivado\2020.2\bin\vivado.bat" -mode batch -notrace -source "99_script\build.tcl" -log "05_out\build_console.log" -nojournal
```

| 门槛 | 通过条件 |
|---|---|
| 构建 | 综合/实现 100%，无 error |
| 时序 | WNS ≥ 0，WHS ≥ 0 |
| 资源 | LUT/FF/BRAM/DSP 均 < 80% |
| DRC | 无 error（warning 逐条记录） |
| IO | 全部端口已分配，无 unconstrained |
| 产物 | 同 Build ID 的 `_top.bit` 与 `_top.ltx` |
| 基线 | 不写 `B20261115_184509_*`；`LATEST_BUILD.txt` 指向新构建 |

构建脚本仍从 `01_rtl/*.v` 自动收集源码，预期无需新增文件列表；若 ILA 探针宽度/数量与现有 IP 不符，先修 IP 再构建。

---

## 5. 仿真基线（BASELINE_SIM）

```powershell
vivado -mode batch -notrace -source "99_script\run_sim_m6_r02.tcl" -log "05_out\m6_r02_sim_console.log" -nojournal
```

- 15 个 testbench、1407 项检查；要求 `total=15 pass=15 fail=0`。
- `run_sim_m6_r02.tcl` 与 M5 回归用例一致，仅日志目录改为 `06_evidence/M6_r02/sim/`，不覆盖 M5/r01 证据。
- 仿真不编译 `top.v`，物理顶层改动不得影响 M1～M5 行为。
- 日志落 `06_evidence/M6_r02/sim/`，控制台落 `05_out/m6_r02_sim_console.log`。

---

## 6. 交付物

| 文件 | 作用 |
|---|---|
| `01_rtl/top.v` | 物理顶层（`system_core` + ILA） |
| `03_constr/top.xdc` | 32 个物理端口约束 |
| `99_script/build.tcl` | 构建脚本（如需微调） |
| `06_evidence/M6_r02/environment.txt` | 环境、命令、源码哈希 |
| `06_evidence/M6_r02/result.md` | 构建/时序/资源/仿真结论 |
| `06_evidence/M6_r02/metrics.csv` | WNS/WHS/资源/检查数 |
| `06_evidence/M6_r02/build/*` | timing/util/io/drc/build_info 副本 |
| `06_evidence/M6_r02/sim/*.log` | 15 个回归日志 |
| `00_doc/manifest_M6.md` | 阶段清单 |
| `00_doc/m6_plan.md` | 本文件 |

---

## 7. 验收门槛（四关）

| 关 | 内容 | 通过条件 |
|---|---|---|
| G1 范围与边界 | 是否越界 M7/M9；是否改业务 RTL | 只改 top/XDC/build/文档；M5 业务 RTL 哈希不变 |
| G2 构建与证据 | 构建、时序、资源、DRC、IO、bit/ltx | 全部达标并落盘 |
| G3 仿真基线 | 干净副本重跑 15 TB + 源码哈希 | 15/15 一致；哈希一致 |
| G4 内容抽查 | 管脚逐一核对 pinmap、异步约束、PENDING_HW 清单 | 与 `pinmap_m2.md` 一致；无虚假关闭 |

四关全过 → 提交 `manifest_M6.md` 待用户验收；任一不过 → 开 M6 r02 并保留 r01 失败记录。

---

## 8. PENDING_HW 清单（M6 不关闭）

| 需求 | 当前最高证据 | 待硬件项 | 测试编号（M7/M8） |
|---|---|---|---|
| B1 语音 | E1（M4/M5） | SPI 波形、IRQ、C5 读后行为、识别率/噪声 | TC-VOICE-01/02/03 |
| B2 灯 | E1 + E2（M1 ILA） | 实物灯具参数（当前 LED 原型） | TC-ACT-01 |
| B2 风扇 | E1（M3/M5） | TB6612/电机转向、软启动、堵转 | TC-ACT-02 |
| B2 插座 | E0/E1 逻辑 | 继电器 3.3V 触发/默认断开 | TC-ACT-01（恢复后） |
| B3 显示/蜂鸣/RTC | E1（M3/M5） | OLED 实显/对比度、蜂鸣响度、RTC 走时 | TC-UI-01 |
| B4 场景/EEPROM | E1（M3/M5） | 实物断电恢复、写周期 | TC-SCENE-01、TC-EEP-01 |
| B5 防误触发/响应 | E1（M5） | ILA 时间戳 T0→T1 ≤500ms | TC-ACT-03、TC-SAFE-01/02 |
| B6 键盘 | E1（M3/M5） | 行列方向、内部上拉、逐键通断 | TC-KEY-01 |
| I1/I2 加分 | 未实现 | RTC 定时、10s 预告、语音+数字 | M9 |

> 本阶段只形成仿真基线；上表任何项均不得写成“已通过实物”。

---

## 9. 风险与限制（M6）

| 编号 | 风险/限制 | 处理 |
|---|---|---|
| M6-L1 | 物理 top 未在实物运行 | 只声称构建/时序；实物 M7/M8 |
| M6-L2 | 异步输入使用 false_path，未做板级 IO 时序预算 | 器件均为低速外设；M7 用 ILA 复核 |
| M6-L3 | ILA 仅 4 探针 | M6 只规划；M7/M8 按需扩展并重构建 |
| M6-L4 | 继电器/插座隔离 | `relay_in1` 仅约束输出；实物 M7 |
| M6-L5 | 实测功耗/发热未知 | M7 上电前检查 |
| M6-L6 | 构建机与 Vivado 版本固定 | 记录 environment；换机需复跑 TC-BUILD-01 |
