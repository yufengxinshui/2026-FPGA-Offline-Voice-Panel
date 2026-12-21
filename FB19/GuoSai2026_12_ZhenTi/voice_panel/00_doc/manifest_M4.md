# M4 阶段 Manifest

| 项 | 值 |
|---|---|
| 阶段 | M4 LD3320 语音控制器与模型仿真 |
| 迭代 | r01 |
| Build ID | **N/A**（M4 不综合、不生成 bit/ltx） |
| 日期 | 2026-11-23 |
| 执行者 | M4 执行窗口（AI） |
| 用户授权 | 2026-11-23 用户批准 M3 并指示进入 M4；M4 计划经用户批准（`00_doc/m4_plan.md`） |
| 当前状态 | **用户 2026-11-23 验收通过，M4 关闭（含第三轮补验）；M5 已验收；M6 未开始** |
| 最高证据等级 | **E1**（Vivado/xsim 行为仿真自检） |

---

## 1. 本阶段做了什么

1. **SPI 主机**：LD3320 SPI Mode 1（SCLK 空闲低、下降沿有效），24 bit，写 `0x04`/读 `0x05`，CS 全程低；默认 1MHz。
2. **控制器**：复位、24 写 + 1 读初始化、19 条拼音词条、10 写 ASR 启动、结果读取、BF/BA 状态重读校验、1/2/3 次失败重试、连续 3 次失败复位、初始化 3 次重试、结果后清中断并重听。
3. **模型**：`model_ld3320` 寄存器堆 + SPI 从机 + 词条提交 + 结果调度；支持无结果、回读不一致、非法 ID、无 IRQ、SPI 失效、复位无效注入。
4. **自检**：`tb_ld3320_ctrl` 覆盖 T1～T16，909 项检查。
5. **回归**：`run_sim_m4.tcl` 纳入 M1 3 个 + M3 7 个 + M4 1 个 testbench，11/11 PASS。
6. **证据**：日志、environment、metrics、result、second_check 落 `06_evidence/M4_r01/`。

## 2. 本阶段没有做什么（边界）

- 没有实现 M5 仲裁、手动锁、10s、5s 静默、三场景、场景时序、UI 异常界面。
- 没有实现执行器动作（灯/风扇/插座/蜂鸣）。
- 没有实现 M9 数字词条/复合命令。
- 没有综合、没有生成 bit/ltx、没有上板、没有使用 ILA。
- 没有修改 `01_rtl/top.v`、`03_constr/top.xdc`、`99_script/build.tcl`、M1 基线 bit/ltx。
- 没有修改赛题/PDF/`_render/`。
- 没有修改同事工程 `D:/1Desktop/FPGA/voice_interact_system/`。

---

## 3. 交付文件

| 文件 | 作用 | 状态 |
|---|---|---|
| `01_rtl/ld3320_spi.v` | SPI Mode 1 主机 | 完成 |
| `01_rtl/ld3320_ctrl.v` | 语音控制器 | 完成 |
| `02_sim/models/model_ld3320.v` | LD3320 行为模型 | 完成 |
| `02_sim/tb/tb_ld3320_ctrl.v` | 自检 testbench | 完成 |
| `99_script/run_sim_m4.tcl` | M4 全量回归 | 完成 |
| `00_doc/m4_plan.md` | M4 计划 | 完成（已批准） |
| `00_doc/interface.md` §11 | M4 接口补充 | 完成 |
| `00_doc/model_contract.md` §2/§8 | 模型回写 | 完成 |
| `00_doc/requirements_traceability.md` B1 | 状态更新为 E1 | 完成 |
| `00_doc/risk_register.md` | R02/R24/R32/R15 更新 | 完成 |
| `00_doc/manifest_M4.md` | 本文件 | 完成 |
| `06_evidence/M4_r01/*` | 证据包 | 完成 |

源码 MD5 见 `06_evidence/M4_r01/environment.txt`（37 个文件）。

---

## 4. 测试结果

| Testbench | 检查数 | 结果 |
|---|---:|---|
| `tb_led_pwm`（M1 回归） | 6 | PASS |
| `tb_light_level_ctrl`（M1 回归） | 10 | PASS |
| `tb_dbg_key`（M1 回归） | 6 | PASS |
| `tb_oled_ssd1309`（M3 回归） | 46 | PASS |
| `tb_key_matrix_scan`（M3 回归） | 47 | PASS |
| `tb_fan_ctrl`（M3 回归） | 9 | PASS |
| `tb_beep_ctrl`（M3 回归） | 14 | PASS |
| `tb_i2c_eeprom`（M3 回归） | 26 | PASS |
| `tb_pcf8563_rtc`（M3 回归） | 9 | PASS |
| `tb_bus_arbiter`（M3 回归） | 7 | PASS |
| `tb_ld3320_ctrl`（M4） | 909 | PASS |
| **合计** | **1089** | **11/11 PASS，0 FAIL** |

执行命令：

```powershell
vivado -mode batch -notrace -source "99_script\run_sim_m4.tcl" -log "05_out\m4_sim_console.log" -nojournal
```

结论：`SIM_SUMMARY: total=11 pass=11 fail=0`；M4 自检 `SELFCHECK: PASS, checks=909, fails=0`。

---

## 5. 需求覆盖（最高 E1）

| 需求 | 覆盖 | 结论 |
|---|---|---|
| B1 初始化 | 24 写 + 1 读，逐条地址/数据比对 | E1 完成 |
| B1 词条写入 | 19 条（≥12），拼音逐字符 + 长度比对 | E1 完成 |
| B1 结果读取 | `2B/29/02/BF/B2/BA/C5` | E1 完成 |
| B1 回读校验 | 再读 BF/BA；1/2/3 次失败注入 | E1 完成 |
| B1 连续 3 次失败复位 | `voice_abnormal` + 芯片复位 + 重初始化 | E1 完成 |
| B1 初始化失败恢复 | 3 次重试 + `init_error` + `init_req` 恢复 | E1 完成 |
| B1 重听 | 结果后重发 ASR 启动序列 | E1 完成 |
| 实物 SPI/识别率 | —— | `PENDING_HW`（M7） |

---

## 6. 已知缺陷、限制与 `PENDING_HW`

| 编号 | 内容 | 影响 | 处理 |
|---|---|---|---|
| M4-L1 | 手册未明确 `C5` 读后是否清零 | 回读方式可能需调整 | 默认 BF/BA 状态重读；M7 实测后可切 C5 双读 |
| M4-L2 | 拼音前缀混淆（`da kai`/`da kai deng`、`guan bi`/`guan bi deng`、`qu xiao`/`qu xiao jing yin`） | 实物识别率未知 | M7 实测；只改词表 ROM |
| M4-L3 | LD3320 实物 SPI/IRQ/复位时序未验证 | 实物行为未知 | M7 单模块 E3 |
| M4-L4 | 复位后必须重写 19 词 | 初始化时间较长 | 流程固定；M7 测实际初始化时间 |
| M4-L5 | M4 未综合，资源/时序未知 | 资源风险未知 | M5/M6 构建门槛 |
| M4-L6 | `DELAY_SCALE` 为仿真参数 | 综合默认 1 = 真实毫秒 | TB 用 1000；综合不启用 |
| M4-L7 | 识别率/噪声未测 | 演示效果未知 | M7/M10 统计 |
| M4-L8 | 插座/继电器执行器未实现 | B2 插座 PENDING | M5/M8 |
| M4-L9 | 未接入仲裁/UI/场景 | 系统联调未做 | M5 |

> 以上均为 `PENDING_HW`/后续阶段项，不得写成已通过。

---

## 7. 用户决策与待确认

| 项 | 状态 |
|---|---|
| M3 批准 | **已批准**（2026-11-23） |
| M4 启动 | **已批准**（2026-11-23） |
| M4 计划 | **已批准**（2026-11-23，含 19 词表与重写方案） |
| Q08 无操作定义 | 未使用；M5 前需正式确认 |
| Q09 风扇第 3 档 | 未启用；M9 前确认 |
| Q10 手动微调掉电保存 | 沿用“不保存” |
| M4 验收 | **已验收**（2026-11-23，用户） |

---

## 8. 证据索引

| 证据 | 路径 |
|---|---|
| 执行环境/源码 MD5 | `06_evidence/M4_r01/environment.txt` |
| 指标 CSV | `06_evidence/M4_r01/metrics.csv` |
| 执行结果 | `06_evidence/M4_r01/result.md` |
| 二次核验 | `06_evidence/M4_r01/second_check.md` |
| 干净副本日志 | `06_evidence/M4_r01/second_check/clean_copy_console.log`、`.../sim/tb_*.log` |
| 11 个仿真日志 | `06_evidence/M4_r01/sim/*.log` |
| Vivado 控制台 | `05_out/m4_sim_console.log` |
| 回归脚本 | `99_script/run_sim_m4.tcl` |
| M4 计划 | `00_doc/m4_plan.md` |

---

## 9. 自审结果

| 检查项 | 结果 |
|---|---|
| 是否越权进入 M5 | 否 |
| 是否声称 E2/E3/E4 | 否；全部 E1 |
| 是否生成 bit/ltx 或上板 | 否 |
| 是否改动 M1 基线 | 否；`LATEST_BUILD.txt` = `B20261115_184509` |
| 是否修改赛题/PDF/_render | 否 |
| 是否每项测试有自检器 | 是；`SELFCHECK: PASS/FAIL` |
| 是否保留失败/调试记录 | 是；`result.md` §7 记录 5 项 |
| 是否把建议值写成官方要求 | 否；Q08/Q09/Q10 明示状态 |

---

## 10. 执行者签名与验收状态

```text
阶段/迭代：M4 / r01
用户授权范围：批准 M3，进入 M4；M4 计划已批准
本次改动文件：见 §3
未改动但受影响的文件：01_rtl/top.v、03_constr/top.xdc、99_script/build.tcl（M1 基线保持）
执行命令及工作目录：见 §4；工作目录 voice_panel
工具/硬件/Build ID：Vivado/xsim 2020.2；未上板；Build ID = N/A
测试结果：11/11 testbench PASS，1089 项检查（M4 909），0 FAIL
需求覆盖：B1 初始化/词条/结果/回读/3 次失败复位/重听，全部 E1
证据文件绝对路径：D:\1Desktop\FPGA\GuoSai2026_12_ZhenTi\voice_panel\06_evidence\M4_r01\
已知缺陷和未决项：见 §6
需要总指挥决策的事项：M4 是否验收；Q08 在 M5 前确认
下一步建议（仅建议，不自行执行）：验收后按 handover §8.4 进入 M5（仲裁/场景/响应时间）
当前状态：用户 2026-11-23 验收通过，M4 关闭
```

| 角色 | 状态 |
|---|---|
| 执行者 | 已提交（M4 r01） |
| 总指挥复核 | **二次核验通过**（2026-11-23，`06_evidence/M4_r01/second_check.md`；干净副本 11/11、M4 909 项、哈希 37/37 一致） |
| 用户批准 | **已验收（2026-11-23）** |

---

## 11. 二次核验记录

| 项 | 结果 |
|---|---|
| 干净副本复跑 | **11/11 PASS，1089 项检查，0 FAIL**（仅复制 `01_rtl`/`02_sim`/`99_script`） |
| 源码哈希 | **37/37** 与项目目录一致；与 `environment.txt` **37/37** 匹配 |
| 自检计数 | 干净副本与项目日志逐一相同 |
| 内容抽查 | 24 写初始化、19 词、9 次结果读、回读 1/2/3 次、复位恢复、重听、SPI 1MHz 1000ns 均通过 |
| M1 基线 | 未改动；`LATEST_BUILD.txt` = `B20261115_184509`；无新 bit/ltx |
| 范围 | 无 M5 RTL；无上板；无综合 |
| 结论 | **通过**；M4 r01 可提交用户验收 |
| 用户复验补验（第三轮） | **通过**：独立副本 11/11 PASS、37/37 哈希一致、11/11 日志计数一致、内容抽查 4/4；M4 维持关闭，允许进入 M5（`second_check.md` §8） |
| M5 后续共享文件改动 | M5 对 `model_ld3320`（新增 `inject_hold`）、`bus_arbiter`（新增 `GAP_CYCLES`）、`eeprom_store`/`pcf8563_rtc`（新增 `CLK_HZ`）做向后兼容改动；M5 回归中 M4 909 项、M3 7/26/9 项仍全部 PASS |
