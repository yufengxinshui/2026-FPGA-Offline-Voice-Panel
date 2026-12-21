# M6 阶段 Manifest

| 项 | 值 |
|---|---|
| 阶段 | M6 物理顶层、约束、构建/时序与 `BASELINE_SIM` |
| 迭代 | **r02（按同事接口表返工；r01 保留）** |
| Build ID | **B20261123_201105**（r02，bit/ltx 同批次）；r01 = B20261123_192006 |
| 日期 | 2026-11-23 |
| 执行者 | M6 执行窗口（AI） |
| 用户授权 | 2026-11-23“好的，开始执行 M6”；随后要求核对同事接口表并返工 |
| 当前状态 | **r02 已返工并核验，接口表差异全部关闭；待用户验收；M7 未开始** |
| 最高证据等级 | E1（15 TB 仿真）+ 构建/时序；未上板、未抓 ILA |

---

## 1. 本阶段做了什么

### 1.1 r01（首版物理集成）

1. 重写 `top.v`，实例化 `system_core`，接入 23 路 J2 + 板载资源；ILA 4 探针。
2. 重写 `top.xdc`，32 端口 LVCMOS33、key_col 上拉、异步 false_path。
3. 干净构建 `B20261123_192006`，WNS 10.308ns / WHS 0.072ns。
4. 修复 `eeprom_store.v` 的 `rec[20]/rec[21]` 多驱动（CRC 被 GND 覆盖）。
5. 15 TB 回归 15/15 PASS，形成 `BASELINE_SIM`。

### 1.2 r02（同事接口表核对后返工）

1. **LD3320 六线顺序修正**：SDI=M13、SDO=R17、SCK=N15、CS=M17、RST=M16、IRQ=L15。
   - 依据：扩展板 H11 实际连线 + UNV-LD3320-SPI V2.0 模块 2x6 排针手册。
   - r01 的 M13=CS/R17=SCLK/N15=MOSI/M17=MISO 判定为错误。
2. **继电器极性修正**：risym 红板低电平触发，顶层 `relay_in1 = ~socket_on`，复位默认高=释放。
3. 电机端口改名 `motor_pwm/motor_ain1/motor_ain2`（管脚不变）。
4. 更新 `pinmap_m2.md` v1.1、`handover.md`、`interface.md`、`m6_plan.md`。
5. 新增 `run_sim_m6_r02.tcl`，重构建 `B20261123_201105`，15 TB 重跑 15/15。
6. r01 的 bit 从未下载，语音错误映射未造成硬件损坏。

## 2. 本阶段没有做什么（边界）

- 没有上板运行、没有抓取 ILA、没有声称 E2/E3/E4。
- 没有改 M5 业务 RTL/模型/testbench（15 TB 用例不变）。
- 没有覆盖 M1 基线 `B20261115_184509`。
- 没有实现 M9 加分项。
- **没有把显示驱动改成 ST7920**；用户 2026-11-25 已确认同事表显示项有误，以 SSD1309 OLED 为准。
- 没有修改赛题/PDF/`_render/`。

---

## 3. 交付文件

| 文件 | 作用 | 状态 |
|---|---|---|
| `01_rtl/top.v` | 物理顶层（r02：LD3320 重映射、继电器反相） | 完成 |
| `03_constr/top.xdc` | 32 端口物理约束（r02） | 完成 |
| `01_rtl/eeprom_store.v` | 多驱动缺陷修复（r01，行为不变） | 完成 |
| `99_script/run_sim_m6.tcl` | r01 15 TB 仿真 | 完成 |
| `99_script/run_sim_m6_r02.tcl` | r02 15 TB 仿真 | 完成 |
| `00_doc/m6_plan.md` | 阶段计划（含 r02 口径） | 完成 |
| `00_doc/manifest_M6.md` | 本文件 | 完成 |
| `06_evidence/M6_r01/*` | 首版证据 | 保留 |
| `06_evidence/M6_r02/*` | 返工证据 | 完成 |

源码/脚本/XDC 共 52 个文件 MD5 见 `06_evidence/M6_r02/environment.txt`。

---

## 4. 构建与测试结果

### 4.1 r02 构建（TC-BUILD-01）

| 检查 | 结果 |
|---|---|
| 综合/实现 | Complete，0 error / 0 critical warning |
| WNS / WHS | 10.423520 / 0.063368 ns（≥0） |
| TNS / THS | 0.000 / 0.000 ns |
| LUT / FF / BRAM / DSP | 21.06% / 11.58% / 27.00% / 0.00%（均 <80%） |
| DRC | 0 Error，33 Warning |
| IO | 32/32 已分配；与同事接口表 32/32 一致；key_col PULLUP |
| bit/ltx | `B20261123_201105_top.bit` / `.ltx` 同批次 |
| M1 基线 | 未改动；`LATEST_BUILD.txt` 指向 r02 |

DRC Warning 分类：REQP-1839（11）、REQP-1840（20）为字模 ROM/显存地址由异步复位寄存器驱动；RTSTAT-10（1）位于 `dbg_hub`；CHECK-3（1）为报告条数上限。均无 error。

### 4.2 仿真基线

| Testbench | 检查数 | 结果 |
|---|---:|---|
| `tb_led_pwm`（M1） | 6 | PASS |
| `tb_light_level_ctrl`（M1） | 10 | PASS |
| `tb_dbg_key`（M1） | 6 | PASS |
| `tb_oled_ssd1309`（M3） | 46 | PASS |
| `tb_key_matrix_scan`（M3） | 47 | PASS |
| `tb_fan_ctrl`（M3） | 9 | PASS |
| `tb_beep_ctrl`（M3） | 14 | PASS |
| `tb_i2c_eeprom`（M3） | 26 | PASS |
| `tb_pcf8563_rtc`（M3） | 9 | PASS |
| `tb_bus_arbiter`（M3） | 7 | PASS |
| `tb_ld3320_ctrl`（M4） | 909 | PASS |
| `tb_cmd_arbiter`（M5） | 110 | PASS |
| `tb_scene_sequencer`（M5） | 59 | PASS |
| `tb_ui_ctrl`（M5） | 72 | PASS |
| `tb_system_core`（M5） | 77 | PASS |
| **合计** | **1407** | **15/15 PASS，0 FAIL** |

结论：`SIM_SUMMARY: total=15 pass=15 fail=0`。

---

## 5. 需求覆盖（最高 E1 + 构建/时序）

| 需求 | 覆盖 | 结论 |
|---|---|---|
| B1 语音 | 物理端口 + 构建 + 接口表对齐 | 链路可上板；实物 E3 `PENDING_HW` |
| B2 灯/风扇/插座 | 物理端口 + 约束 + 继电器极性 | 构建通过；实物 M7 |
| B3 显示/蜂鸣/RTC | 物理端口 + 约束 | 构建通过；显示型号待确认 |
| B4 场景/EEPROM | 仿真回归 + 物理 I²C | E1 保持；断电恢复 M7 |
| B5 防误触发/响应 | 仿真回归 | E1 保持；ILA 时间戳 M8 |
| B6 键盘 | 物理端口 + 上拉约束 | 构建通过；逐键 M7 |
| D1 成果物 | 工程/构建产物 | 部分具备；说明书/截图 M11 |
| TC-BUILD-01 | 构建门槛 | **通过** |

---

## 6. 已知缺陷、限制与 `PENDING_HW`

| 编号 | 内容 | 影响 | 处理 |
|---|---|---|---|
| M6-L1 | 未上板；板上仍为 M1 基线，r02 bit 未下载 | 无实物功能结论 | M7/M8 |
| M6-L2 | ~~显示选型冲突~~ | — | **已关闭（2026-11-25 用户确认：同事表显示项有误，以 SSD1309 OLED 为准）** |
| M6-L3 | WHS 0.063ns 余量小 | 温度/电压变化风险 | 构建可用；M7 复核 |
| M6-L4 | ILA 仅 4 探针 | 观测点有限 | M7/M8 按需扩展 |
| M6-L5 | 31 条 RAMB 异步控制 warning | 复位期间读值不定 | 显示被复位保持；M7 实显核对 |
| M6-L6 | `dbg_eeprom_error`/`dbg_rtc_error` 未连接 | 仅综合 warning | 不影响功能 |
| M6-L7 | 继电器/插座隔离 | B2 插座 PENDING | M7 恢复时测 |
| M6-L8 | 灯光 3 档 vs 同事表 4 级 | 功能符合 Q01/DEV-01 | 说明书说明 |
| M6-L9 | 板载调试键/UART 未接入 | 不影响赛题功能 | 需要时再加 |
| M6-L10 | 显示仍为 LED/OLED 原型 | 非真实灯具 | 说明书说明 |

---

## 7. 用户决策与待确认

| 项 | 状态 |
|---|---|
| M6 启动 | **已批准**（2026-11-23） |
| 同事接口表核对 | **已完成**；语音顺序/继电器极性已返工 |
| 显示类型（OLED vs ST7920） | **已确认（2026-11-25）：同事表显示项有误，SSD1309 OLED 为准** |
| 灯光 3 档 | 沿用 Q01/DEV-01 |
| M6 验收 | **待用户验收** |

---

## 8. 证据索引

| 证据 | 路径 |
|---|---|
| r02 引脚对照与依据 | `06_evidence/M6_r02/pin_compare.md` |
| r02 环境/52 个源码 MD5 | `06_evidence/M6_r02/environment.txt` |
| r02 指标 | `06_evidence/M6_r02/metrics.csv` |
| r02 执行结果 | `06_evidence/M6_r02/result.md` |
| r02 二次核验 | `06_evidence/M6_r02/second_check.md` |
| r02 构建报告/bit/ltx | `06_evidence/M6_r02/build/` |
| r02 15 个仿真日志 | `06_evidence/M6_r02/sim/*.log` |
| r01 证据（首版，保留） | `06_evidence/M6_r01/` |
| M6 计划 | `00_doc/m6_plan.md` |

---

## 9. 自审结果

| 检查项 | 结果 |
|---|---|
| 是否越权进入 M7 | 否 |
| 是否声称 E2/E3/E4 | 否；仅 E1 + 构建/时序 |
| 是否覆盖 M1 基线 | 否；旧 bit/ltx 未改动 |
| 是否修改赛题/PDF/_render | 否 |
| 是否每项测试有自检器 | 是；15 个 `SELFCHECK: PASS` |
| 是否保留失败/修正记录 | 是；r01/r02 证据、`pin_compare.md` |
| 是否把 PENDING 写成通过 | 否 |
| 业务 RTL 是否变化 | 否（仅 top/XDC/文档；eeprom 修复在 r01） |

---

## 10. 执行者签名与验收状态

```text
阶段/迭代：M6 / r02
用户授权范围：开始执行 M6；核对同事接口表并按差异返工
本次改动文件：01_rtl/top.v、03_constr/top.xdc、99_script/run_sim_m6_r02.tcl、00_doc/{pinmap_m2,handover,interface,m6_plan,manifest_M6}.md、06_evidence/M6_r02/*
未改动：M5 业务 RTL/模型/testbench；M1 基线 bit/ltx；build.tcl
执行命令及工作目录：见 06_evidence/M6_r02/environment.txt；工作目录 voice_panel
工具/硬件/Build ID：Vivado 2020.2；未上板；Build ID = B20261123_201105
构建结果：PASS（WNS 10.424ns / WHS 0.063ns；0 DRC Error）
测试结果：15/15 testbench PASS，1407 项检查，0 FAIL
需求覆盖：B1～B6 物理链路就绪；TC-BUILD-01 通过；实物项 PENDING_HW
证据文件绝对路径：D:\1Desktop\FPGA\GuoSai2026_12_ZhenTi\voice_panel\06_evidence\M6_r02\
已知缺陷和未决项：见 §6（显示项已关闭，以 OLED 为准）
需要总指挥决策的事项：M6 是否验收
下一步建议（仅建议，不自行执行）：验收后进入 M7
当前状态：r02 待用户验收；M7 未开始
```

| 角色 | 状态 |
|---|---|
| 执行者 | 已提交（M6 r02） |
| 二次核验 | **通过**（2026-11-23，接口表 32/32、干净副本 15/15、52/52 哈希；`06_evidence/M6_r02/second_check.md`） |
| 用户批准 | **待验收** |
