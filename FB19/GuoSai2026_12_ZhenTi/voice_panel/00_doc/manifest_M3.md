# M3 阶段 Manifest

| 项 | 值 |
|---|---|
| 阶段 | M3 通用外设 RTL 与模型仿真 |
| 迭代 | r01 |
| Build ID | **N/A**（M3 不综合、不生成 bit/ltx） |
| 日期 | 2026-11-22 |
| 执行者 | M3 执行窗口（AI） |
| 用户授权 | 2026-11-22 用户批准 M2 并指示“开始 M3”；范围按 `handover.md` §8.2 |
| 当前状态 | **用户 2026-11-23 批准，M3 关闭；M4/M5 已验收；M6 未开始** |
| 最高证据等级 | **E1**（Vivado 行为仿真自检） |

---

## 1. 本阶段做了什么

1. **OLED**：SSD1309 4 线 SPI 驱动（6.25MHz、24 条初始化、水平寻址、1024B/帧）、128×64 帧缓冲、16×16 字模 ROM（128 字，实际 100 字）、4×8 文本渲染、主界面五类字段布局。
2. **键盘**：4×4 行扫描（20us 建立、0.5ms 采样）、连续 9 次消抖（4ms 判稳，响应 ≤5ms）、单次事件、长按不重复、多键最小键号；配套键盘模型。
3. **风扇**：20kHz PWM（2500 周期）、0/50/100% 两档、100ms 软启动、停止安全态。
4. **蜂鸣器**：一/两/三短鸣（默认 100ms 鸣/100ms 停）、静音优先、鸣叫中静音立即停止。
5. **I²C/EEPROM/RTC**：I²C 主机（1/2 字节字地址、1~32B、10ms 超时）、AT24C64 记录（32B、A/B 双副本、CRC16、写后回读）、PCF8563 七字节读取与 BCD 合法性、EEPROM 优先总线仲裁。
6. **LED 回归**：M1 三个 testbench 纳入 M3 回归，22/22 检查 PASS。
7. **证据**：10 个自检日志、environment、metrics、result 落 `06_evidence/M3_r01/`。

## 2. 本阶段没有做什么（边界）

- 没有综合、没有生成 bit/ltx、没有上板、没有使用 ILA。
- 没有实现 M4 语音控制器、没有写 LD3320 协议。
- 没有实现 M5 仲裁/场景/二次确认/5s/10s/异常界面/EEPROM 场景联动。
- 没有实现继电器/插座（保持隔离与接口占位）。
- 没有改动 M1 基线 `B20261115_184509`；`05_out/LATEST_BUILD.txt` 仍指向该基线。
- 没有修改赛题/PDF/`_render/`。
- 未单独创建 `02_sim/vectors/` 向量文件；全部激励与期望值内置于自检 testbench（便于逐项断言，避免向量与 tb 双份维护）。

---

## 3. 交付文件

| 文件 | 作用 | 状态 |
|---|---|---|
| `01_rtl/tick_gen.v` | 1ms/1s 使能 | 完成 |
| `01_rtl/framebuffer_128x64.v` | 1024×8 帧缓冲 | 完成 |
| `01_rtl/font_rom_16x16.v` | 128 字 16×16 字模 ROM | 完成 |
| `01_rtl/text_renderer_128x64.v` | 文本层渲染 | 完成 |
| `01_rtl/ui_status_screen.v` | 主界面布局 | 完成 |
| `01_rtl/oled_ssd1309_spi.v` | SSD1309 SPI 驱动 | 完成 |
| `01_rtl/key_matrix_scan.v` | 4×4 扫描/消抖 | 完成 |
| `01_rtl/fan_ctrl.v` | 20kHz PWM/软启动 | 完成 |
| `01_rtl/beep_ctrl.v` | 1/2/3 短鸣 | 完成 |
| `01_rtl/i2c_master.v` | I²C 主机 | 完成 |
| `01_rtl/eeprom_store.v` | EEPROM 双副本/CRC | 完成 |
| `01_rtl/pcf8563_rtc.v` | RTC 读取 | 完成 |
| `01_rtl/bus_arbiter.v` | I²C 仲裁 | 完成 |
| `02_sim/models/model_ssd1309.v` | OLED 模型 | 完成 |
| `02_sim/models/model_keypad_4x4.v` | 键盘模型 | 完成 |
| `02_sim/models/model_i2c_dev.v` | EEPROM/RTC 二合一模型 | 完成 |
| `02_sim/tb/tb_oled_ssd1309.v` | OLED 自检 | 完成 |
| `02_sim/tb/tb_key_matrix_scan.v` | 键盘自检 | 完成 |
| `02_sim/tb/tb_fan_ctrl.v` | 风扇自检 | 完成 |
| `02_sim/tb/tb_beep_ctrl.v` | 蜂鸣器自检 | 完成 |
| `02_sim/tb/tb_i2c_eeprom.v` | EEPROM 自检 | 完成 |
| `02_sim/tb/tb_pcf8563_rtc.v` | RTC 自检 | 完成 |
| `02_sim/tb/tb_bus_arbiter.v` | 仲裁自检 | 完成 |
| `99_script/run_sim_m3.tcl` | M3 回归脚本 | 完成 |
| `00_doc/interface.md` §10 | M3 接口补充/字符表 | 完成 |
| `00_doc/model_contract.md` §8 | M3 模型契约回写 | 完成 |
| `00_doc/requirements_traceability.md` | B2/B3/B4/B6/I1 状态更新 | 完成 |
| `00_doc/risk_register.md` | R03/R13/R14/R34 更新 | 完成 |
| `00_doc/manifest_M3.md` | 本文件 | 完成 |
| `06_evidence/M3_r01/*` | 证据包 | 完成 |

源码 MD5 见 `06_evidence/M3_r01/environment.txt`。

---

## 4. 测试结果

| Testbench | 检查数 | 结果 |
|---|---:|---|
| tb_led_pwm（M1 回归） | 6 | PASS |
| tb_light_level_ctrl（M1 回归） | 10 | PASS |
| tb_dbg_key（M1 回归） | 6 | PASS |
| tb_oled_ssd1309 | 46 | PASS |
| tb_key_matrix_scan | 47 | PASS |
| tb_fan_ctrl | 9 | PASS |
| tb_beep_ctrl | 14 | PASS |
| tb_i2c_eeprom | 26 | PASS |
| tb_pcf8563_rtc | 9 | PASS |
| tb_bus_arbiter | 7 | PASS |
| **合计** | **180** | **10/10 PASS，0 FAIL** |

执行命令：

```powershell
vivado -mode batch -notrace -source "99_script\run_sim_m3.tcl" -log "05_out\m3_sim_console.log" -nojournal
```

结论：`SIM_SUMMARY: total=10 pass=10 fail=0`。

---

## 5. 需求覆盖（最高 E1）

| 需求 | 覆盖 | 结论 |
|---|---|---|
| B2 风扇 | 20kHz、2 档、100ms 软启动、安全态 | E1 完成；E3/E4 `PENDING_HW` |
| B2 插座 | 未实现（隔离） | `PENDING_HW/暂缓` |
| B3 显示 | SSD1309 驱动、主界面五字段、字模逐像素 | E1 完成；实物 `PENDING_HW`；异常界面 M5 |
| B3 蜂鸣 | 1/2/3 短鸣、静音优先 | E1 完成；实物 `PENDING_HW` |
| B3 RTC | 启动读取、BCD 合法性 | E1 完成；1s 轮询 M9 联调 |
| B4 EEPROM | 32B 记录、A/B、CRC、回读、异常注入 | E1 完成；场景序列器 M5 |
| B6 键盘 | 扫描/4ms 判稳（响应 ≤5ms）/单次事件/长按/多键 | E1 完成；实物行列 M7 |
| I1 | RTC 读取子项 | E1 部分；调度器 M9 |
| D1 | RTL/模型/testbench/字模/脚本/证据 | 已纳入 |

---

## 6. 已知缺陷、限制与 `PENDING_HW`

| 编号 | 内容 | 影响 | 处理 |
|---|---|---|---|
| M3-L1 | OLED 实物初始化/对比度/段映射/字模可读性未验证 | 显示可能需调参 | M7 单模块 E3 |
| M3-L2 | 键盘实际行列方向/内部上拉强度未验证 | 键位映射可能需调整 | M7 逐键通断 |
| M3-L3 | TB6612/130 电机实物 20kHz、软启动、堵转未测 | 电机行为未知 | M7 空载->带桨 |
| M3-L4 | 蜂鸣器声压/100ms 实际时长未测；仿真用 20ms 缩放 | 音量/时长未知 | M7 实测 |
| M3-L5 | EEPROM/RTC 模型不模拟总线电容、时钟拉伸；EEPROM 写周期由 DUT 10ms 等待覆盖 | 实物总线可能不同 | M7 实测 |
| M3-L6 | RTC 1s 周期轮询未单独仿真 | 轮询路径未完全验证 | M9 联调 |
| M3-L7 | UI 仅主界面；异常/手动/确认/静默/候选界面未实现 | B3/B5 未覆盖 | M5 `ui_ctrl` |
| M3-L8 | 继电器/插座未实现 | B2 插座 PENDING | 恢复插座时 |
| M3-L9 | M3 未综合，资源/时序未验证 | 资源风险未知 | M5/M6 构建门槛 |
| M3-L10 | Q10 沿用“不保存手动微调”；Q08 无操作定义未使用 | 不阻塞 M3 | M5 前确认 Q08；Q10 保持 |

> 以上均为 `PENDING_HW`/后续阶段项，不得写成已通过。

---

## 7. 用户决策与待确认

| 项 | 状态 |
|---|---|
| M2 批准 | **已批准**（2026-11-22） |
| M3 启动 | **已批准**（2026-11-22） |
| Q10 手动微调掉电保存 | 沿用建议值“不保存”；M3 记录仅含场景参数与当前场景 |
| Q08 无操作定义 | M3 未使用；M5 前需正式确认 |
| Q09 风扇第 3 档 | 未启用；M9 前确认 |
| M3 验收 | **已批准**（2026-11-23，用户） |

---

## 8. 证据索引

| 证据 | 路径 |
|---|---|
| 执行环境/源码 MD5 | `06_evidence/M3_r01/environment.txt` |
| 指标 CSV | `06_evidence/M3_r01/metrics.csv` |
| 执行结果 | `06_evidence/M3_r01/result.md` |
| 二次核验 | `06_evidence/M3_r01/second_check.md` |
| 干净副本复跑日志 | `06_evidence/M3_r01/second_check/clean_copy_console.log`、`.../tb_*.log` |
| 10 个仿真日志 | `06_evidence/M3_r01/sim/*.log` |
| Vivado 控制台 | `05_out/m3_sim_console.log` |
| 回归脚本 | `99_script/run_sim_m3.tcl` |

---

## 9. 自审结果

| 检查项 | 结果 |
|---|---|
| 是否越权进入 M4 | 否 |
| 是否声称 E2/E3/E4 | 否；全部 E1 |
| 是否生成 bit/ltx 或上板 | 否 |
| 是否改动 M1 基线 | 否；`LATEST_BUILD.txt` = `B20261115_184509` |
| 是否修改赛题/PDF/_render | 否 |
| 是否每项测试有自检器 | 是；`SELFCHECK: PASS/FAIL` |
| 是否保留失败/调试记录 | 是；`result.md` §7 记录 5 项调试问题 |
| 是否把建议值写成官方要求 | 否；Q10/Q08/Q09 明示状态 |

---

## 10. 执行者签名与验收状态

```text
阶段/迭代：M3 / r01
用户授权范围：批准 M2，开始 M3（handover.md §8.2）
本次改动文件：见 §3
未改动但受影响的文件：01_rtl/top.v、led_pwm.v、light_level_ctrl.v、dbg_key_filter.v、03_constr/top.xdc、99_script/build.tcl（M1 基线保持）
执行命令及工作目录：见 §4；工作目录 voice_panel
工具/硬件/Build ID：Vivado/xsim 2020.2；未上板；Build ID = N/A
测试结果：10/10 testbench PASS，180 项检查，0 FAIL
需求覆盖：B2 风扇/B3 显示+蜂鸣+RTC/B4 EEPROM/B6 键盘/I1 读取，全部 E1
证据文件绝对路径：D:\1Desktop\FPGA\GuoSai2026_12_ZhenTi\voice_panel\06_evidence\M3_r01\
已知缺陷和未决项：见 §6
需要总指挥决策的事项：M3 是否验收；Q08 在 M5 前确认
下一步建议（仅建议，不自行执行）：按 handover §8.4 进入 M4（LD3320）
当前状态：用户 2026-11-23 批准，M3 关闭
```

| 角色 | 状态 |
|---|---|
| 执行者 | 已提交（M3 r01） |
| 总指挥复核 | **二次核验通过**（2026-11-23，`06_evidence/M3_r01/second_check.md`；干净副本 10/10、180 项、哈希 24/24 一致） |
| 用户批准 | **已批准（2026-11-23）** |

---

## 11. 二次核验记录

| 项 | 结果 |
|---|---|
| 干净副本复跑 | **10/10 PASS，180 项检查，0 FAIL**（仅复制 `01_rtl`/`02_sim`/`99_script` 到 `%TEMP%`） |
| 源码哈希 | **24/24** 与项目目录一致；与 `environment.txt` **24/24** 匹配 |
| 自检计数 | 干净副本与项目日志逐一相同 |
| M1 基线 | 未改动；`LATEST_BUILD.txt` = `B20261115_184509`；无新 bit/ltx |
| 范围 | 无 M4 RTL；无上板；无综合 |
| 结论 | **通过**；M3 r01 可提交用户批准 |
