# M5 阶段 Manifest

| 项 | 值 |
|---|---|
| 阶段 | M5 命令仲裁、三场景、UI 多界面与系统集成 |
| 迭代 | r01 |
| Build ID | **N/A**（M5 不综合、不生成 bit/ltx） |
| 日期 | 2026-11-23 |
| 执行者 | M5 执行窗口（AI） |
| 用户授权 | 2026-11-23 用户要求补验 M4 后“进入 M5，开始执行” |
| 当前状态 | **用户 2026-11-23 委托复核验收通过，M5 关闭；M6 未开始** |
| 最高证据等级 | **E1**（Vivado/xsim 行为仿真自检） |

---

## 1. 本阶段做了什么

1. **命令仲裁**：语音/键盘统一映射；10s 手动锁（灯/风扇/插座/静音独立）；5s 静默；歧义确认 10s；场景忙拒绝与抢占；蜂鸣模式；Q08 活动脉冲。
2. **三场景**：普通/睡眠/离家；灯 T0+0、风扇 T0+200ms、插座 T0+400ms；锁定跳过、栅格不压缩；键盘场景手动优先。
3. **UI 多界面**：主界面 + 10 个消息/状态界面；2s 临时消息；10s 无操作回主界面；RTC 秒刷新不重置；显示忙不写字符。
4. **插座占位**：`socket_ctrl` 寄存输出，上电默认断开。
5. **系统集成**：`system_core` 连接语音、键盘、仲裁、场景、EEPROM、RTC、OLED、执行器；EEPROM 上电恢复与后台保存；双 I²C 主机仲裁。
6. **回归**：`run_sim_m5.tcl` 15 个 testbench，15/15 PASS，1407 项检查（M5 318）。

## 2. 本阶段没有做什么（边界）

- 没有修改 `01_rtl/top.v`、`03_constr/top.xdc`、`99_script/build.tcl`、`05_out`。
- 没有综合、没有生成 bit/ltx、没有上板、没有使用 ILA。
- 没有实现 M9 的 RTC 定时场景、10s 预告、语音+数字；`rtc_event` 未启用。
- 没有做继电器/插座实物测试（PENDING_HW）。
- 没有修改赛题/PDF/`_render/`，没有修改同事工程。

---

## 3. 交付文件

| 文件 | 作用 | 状态 |
|---|---|---|
| `01_rtl/cmd_arbiter.v` | 仲裁/锁/静默/确认/蜂鸣/UI 事件 | 完成 |
| `01_rtl/scene_sequencer.v` | 三场景 0/200/400ms | 完成 |
| `01_rtl/ui_ctrl.v` | 界面选择与计时 | 完成 |
| `01_rtl/ui_message_screen.v` | 状态/消息界面 | 完成 |
| `01_rtl/socket_ctrl.v` | 插座逻辑占位 | 完成 |
| `01_rtl/system_core.v` | 系统集成 | 完成 |
| `02_sim/tb/tb_cmd_arbiter.v` | 110 项 | 完成 |
| `02_sim/tb/tb_scene_sequencer.v` | 59 项 | 完成 |
| `02_sim/tb/tb_ui_ctrl.v` | 72 项 | 完成 |
| `02_sim/tb/tb_system_core.v` | 77 项 | 完成 |
| `99_script/run_sim_m5.tcl` | 15 TB 回归 | 完成 |
| `00_doc/interface.md` §12 | M5 接口补充 | 完成 |
| `00_doc/manifest_M5.md` | 本文件 | 完成 |
| `06_evidence/M5_r01/*` | 证据包 | 完成 |

源码 MD5 见 `06_evidence/M5_r01/environment.txt`（48 个文件）。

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
| `tb_ld3320_ctrl`（M4 回归） | 909 | PASS |
| `tb_cmd_arbiter`（M5） | 110 | PASS |
| `tb_scene_sequencer`（M5） | 59 | PASS |
| `tb_ui_ctrl`（M5） | 72 | PASS |
| `tb_system_core`（M5） | 77 | PASS |
| **合计** | **1407** | **15/15 PASS，0 FAIL** |

执行命令：

```powershell
vivado -mode batch -notrace -source "99_script\run_sim_m5.tcl" -log "05_out\m5_sim_console.log" -nojournal
```

结论：`SIM_SUMMARY: total=15 pass=15 fail=0`。

---

## 5. 需求覆盖（最高 E1）

| 需求 | 覆盖 | 结论 |
|---|---|---|
| B4 语音/键盘统一控制 | 仲裁映射、幂等/边界 | E1 完成 |
| B4 防误触发 | 10s 手动锁、5s 静默、确认 | E1 完成 |
| B5 三场景 | 0/200/400ms、锁定跳过、抢占 | E1 完成 |
| B5 响应时间 | 直接命令 ≤500ms（仿真时间戳） | E1 完成 |
| B5 EEPROM 恢复 | 上电默认/场景保存/B 副本恢复 | E1 完成 |
| B6 显示 | 主界面 + 10 个消息/状态界面 | E1 完成 |
| I1 手动优先级 | 键盘 > 语音直接 > 语音场景；锁 | E1 完成 |
| 插座 | 逻辑占位 | E1；实物 PENDING_HW |

---

## 6. 已知缺陷、限制与 `PENDING_HW`

| 编号 | 内容 | 影响 | 处理 |
|---|---|---|---|
| M5-L1 | 未接入物理 top/XDC/构建 | 无 bit/时序 | M6 |
| M5-L2 | 插座/继电器实物未验证 | B2 PENDING | M7 |
| M5-L3 | 仿真响应时间不等于实物 | 演示指标未知 | M8 ILA 实测 |
| M5-L4 | 确认界面无高亮/反显 | UX 略弱 | 说明书说明；不阻塞 |
| M5-L5 | 上电首次 RTC 读可能与 EEPROM 装载冲突 | 首秒可能无时间 | 1s 轮询恢复；M7 实测 |
| M5-L6 | 场景参数固定，手动微调不保存 | 功能符合 Q02/Q03/Q10 | 说明书明示 |
| M5-L7 | 风扇第 3 档未启用 | 符合 Q09 | M9 前确认 |
| M5-L8 | 1MHz 仿真 I²C 事务间隔为仿真参数 | 实物 50MHz 另测 | M7 复核 |

---

## 7. 用户决策与待确认

| 项 | 状态 |
|---|---|
| M4 补验 | **通过**（2026-11-23，第三轮独立复跑） |
| M5 启动 | **已批准**（2026-11-23） |
| Q08 无操作定义 | **已确认**（2026-11-23，按建议值） |
| “全部”候选语义 | **已确认**（2026-11-23，按建议值） |
| Q09 风扇第 3 档 | 未启用；M9 前确认 |
| Q10 手动微调掉电保存 | 沿用“不保存” |
| M5 验收 | **已验收（2026-11-23，用户委托复核）** |

---

## 8. 证据索引

| 证据 | 路径 |
|---|---|
| 执行环境/48 个源码 MD5 | `06_evidence/M5_r01/environment.txt` |
| 指标 CSV | `06_evidence/M5_r01/metrics.csv` |
| 执行结果 | `06_evidence/M5_r01/result.md` |
| 二次核验 | `06_evidence/M5_r01/second_check.md` |
| 验收轮干净副本 | `06_evidence/M5_r01/accept_check/clean_copy_console.log`、`.../sim/tb_*.log` |
| 15 个仿真日志 | `06_evidence/M5_r01/sim/*.log` |
| Vivado 控制台 | `05_out/m5_sim_console.log` |
| 回归脚本 | `99_script/run_sim_m5.tcl` |
| M5 计划 | `00_doc/m5_plan.md` |

---

## 9. 自审结果

| 检查项 | 结果 |
|---|---|
| 是否越权进入 M6 | 否 |
| 是否声称 E2/E3/E4 | 否；全部 E1 |
| 是否生成 bit/ltx 或上板 | 否 |
| 是否改动 M1 基线 | 否；`LATEST_BUILD.txt` = `B20261115_184509` |
| 是否修改赛题/PDF/_render | 否 |
| 是否每项测试有自检器 | 是；`SELFCHECK: PASS/FAIL` |
| 是否保留调试/修正记录 | 是；`result.md` §5 记录 9 项 |
| 是否把建议值写成官方要求 | 否；Q08/Q09/Q10 明示状态 |

---

## 10. 执行者签名与验收状态

```text
阶段/迭代：M5 / r01
用户授权范围：补验 M4 后进入 M5 执行
本次改动文件：见 §3
未改动但受影响的文件：01_rtl/top.v、03_constr/top.xdc、99_script/build.tcl（M1 基线保持）
执行命令及工作目录：见 §4；工作目录 voice_panel
工具/硬件/Build ID：Vivado/xsim 2020.2；未上板；Build ID = N/A
测试结果：15/15 testbench PASS，1407 项检查（M5 318），0 FAIL
需求覆盖：B4/B5/B6/I1，全部 E1；插座实物 PENDING_HW
证据文件绝对路径：D:\1Desktop\FPGA\GuoSai2026_12_ZhenTi\voice_panel\06_evidence\M5_r01\
已知缺陷和未决项：见 §6
需要总指挥决策的事项：M5 是否验收；Q09 在 M9 前确认
下一步建议（仅建议，不自行执行）：验收后进入 M6（物理 top/XDC/构建/时序）
当前状态：用户 2026-11-23 委托复核验收通过，M5 关闭；M6 未开始
```

| 角色 | 状态 |
|---|---|
| 执行者 | 已提交（M5 r01） |
| 总指挥复核 | **二次核验通过**（2026-11-23，`06_evidence/M5_r01/second_check.md`；干净副本 15/15、48/48 哈希） |
| 用户批准 | **已验收（2026-11-23，用户委托复核）** |
