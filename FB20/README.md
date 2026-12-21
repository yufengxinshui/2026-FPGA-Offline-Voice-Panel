# FB20 · 离线语音操纵面板（副代码）

> 本目录是**副代码**，与 [`../FB19/`](../FB19/) 的主代码是**两套完全独立的实现**。两者功能目标相近，但硬件语言、语音方案、板卡与代码结构均不同，**不可混用或互相替换**。

## 与 FB19 的关键差异

| 维度 | FB19（主代码） | FB20（本目录） |
| --- | --- | --- |
| 硬件语言 | Verilog-2001 | **SystemVerilog** |
| 语音前端 | ESP32-S3-Korvo-2，UART 帧协议，28 条词表下发 + 回读校验 | **LD3320 语音芯片**，SPI 寄存器事务，50 条词表；可选 ASR-PRO 后端 |
| 开发板 | 正点原子 ATK-DF7A35 | **达芬奇 DaVinci Lite 1V0** |
| 工具链 | Vivado 2020.2 | **Vivado 2023.1** |
| 顶层 | `top.v` → `system_core.v` 三级结构 | `panel_davinci_top.sv` → `panel_ld3320_top.sv` → `panel_logic_top.sv` → `panel_core.sv` |
| 显示驱动 | 单一 SSD1309 后端 | 同一套画面逻辑支持 **ST7920 串口 / ST7920 并口 / SSD1309 SPI** 三种后端 |
| 扩展能力 | RTC 定时、两段式复合命令 | 另有**网页桥接**（UART 快照）、**房间继电器分组**、**语音提示音 MP3**、**风扇测速反馈** |
| 版本管理 | 完整版本历史（r14.1 ~ r18.6） | **无版本历史**，单一快照 |

## 目录

| 目录 | 内容 |
| --- | --- |
| `01_完整工程/fpga/rtl/` | 44 个 `.sv` 模块 + 19 个 `.svh` 头文件（含 4 个顶层） |
| `01_完整工程/fpga/sim/` | 46 个 testbench + 11 个构建/仿真脚本（`.ps1` / `.tcl`） |
| `01_完整工程/fpga/tests/` | 6 个专项 testbench（ASR 回读、定时跨端等） |
| `01_完整工程/fpga/tools/` | `gen_xdc.py`（引脚约束生成）、`prepare_vivado_gbk.py`（中文路径处理）、`test_gen_xdc.py` |
| `01_完整工程/fpga/constraints/` | 板级 XDC 与引脚表（`pinmap.csv`、`panel_davinci_v21.xdc` 等） |
| `02_设计说明书/` | 设计说明书 `.docx` / `.pdf` |
| `03_仿真脚本/` | `run_all.ps1` 一键回归 + 20 个用例（`R01`~`R07`、`W01`~`W10`、`U01`~`U03`） |
| `04_项目功能演示视频/` | 功能演示视频 `2026-F-B-20.mp4` |
| `2026-F-B-20.pdf` / `.pptx` | 赛题文档与答辩 PPT |

## 四个顶层

| 顶层 | 用途 |
| --- | --- |
| `panel_davinci_top.sv` | 板级总装：复位同步、引脚极性、开漏总线、子模块连接 |
| `panel_ld3320_top.sv` | 语音接口集成：把 LD3320 寄存器事务接到业务控制 |
| `panel_logic_top.sv` | 系统逻辑调度：毫秒使能、输入隔离、命令仲裁、执行器连接 |
| `ld3320_selftest_davinci_top.sv` | LD3320 自测专用顶层 |

## 核心模块

| 模块 | 职责 |
| --- | --- |
| `panel_core.sv` | 业务控制核心：命令码 → 灯/风扇/插座/静音/场景状态；手动优先锁、语音静默窗口、歧义确认、档位数字窗口、场景分步执行 |
| `panel_lcd.sv` | 128×64 图形界面合成与刷新调度；快照机制防画面撕裂 |
| `panel_storage.sv` | 持久化与 RTC 管理：场景/定时/参数 A-B 双页 + 序号 + 魔数 + CRC-16，写后读回校验 |
| `panel_schedule.sv` | RTC 定时调度：跨分钟命中、同刻取最小编号、同日防重复、时间跳变重建参考 |
| `ld3320_adapter.sv` | LD3320 事务适配：ASR 与 MP3 共用一条 SPI，MP3 期间 ASR 暂停 |
| `ld3320_spi.sv` / `ld3320_wake.sv` | SPI 位级时序 / 唤醒控制 |
| `ld3320_vocab.svh` | 50 条拼音词表（小智、开灯、关灯、睡眠模式…） |
| `home_web_bridge.sv` | 网页桥接：每 200 ms 输出完整不可变 UART 快照 |
| `panel_outputs.sv` | PWM、继电器、蜂鸣器输出 |
| `panel_rtc_control.sv` / `panel_rtc_voice.sv` | RTC 控制 / RTC 语音播报 |
| `panel_review.sv` / `panel_tuning.sv` / `panel_setup.sv` | 评审页 / 调参 / 设置页 |
| `i2c_register_master.sv` | 共享 I2C 总线寄存器主机 |
| `keypad_scan.sv` / `board_button.sv` | 矩阵键盘扫描 / 板载按键 |
| `fan_feedback.sv` | 风扇测速反馈 |

## 关键时序参数

定义在 `rtl/panel_config.svh`：

| 参数 | 值 |
| --- | --- |
| 系统时钟 | 50 MHz |
| PWM 频率 | 25 kHz |
| 灯光占空比 | 100% / 60% / 25% / 0%（3 档） |
| 风扇档位 | 3 档（85% / 65% / 45%） |
| 场景分步间隔 | 200 ms |
| 手动优先锁 | 10 s |
| 语音静默窗口 | 5 s |
| 歧义确认超时 | 10 s |
| 档位参数窗口 | 5 s |
| 无操作返回主界面 | 10 s |
| 唤醒窗口 | 10 s |

## 编译与仿真

**综合**（在 `01_完整工程/fpga/` 下）：

```powershell
vivado -mode batch -source sim/build_davinci.tcl
```

器件为 `xc7a35tfgg484-2`，综合顶层 `panel_davinci_top`，约束为 `constraints/config.xdc` + `constraints/board_pins.xdc`。脚本支持通过参数开关风扇测速、ILA 调试、语音提示音、ASR-PRO 后端。

**一键回归**（在 `03_仿真脚本/` 下）：

```powershell
.\run_all.ps1 -VivadoBin 'D:\Xilinx\Vivado\2023.1\bin'
```

覆盖 20 个用例：`R01`~`R07`（ASR 回读与定时验证）、`W01`~`W10`（正式源码复跑）、`U01`~`U03`（手动优先级与场景语义）。默认在临时目录建工作区，不污染工程目录。

## 说明

- 本目录**没有**版本历史与冻结交付包，也**没有**烧录用的 `.bit` / `.mcs`，如需直接烧录请使用 FB19 的 `07_delivery/r18.6_frozen/`。
- `rtl/ld3320_vocab.svh`、`rtl/panel_lcd_glyphs.svh`、`rtl/board_options.svh` 均为脚本自动生成，修改请改生成源。点阵字形基于 Noto Sans SC，按 SIL OFL 1.1 分发。
- 引脚分配以 `constraints/pinmap.csv` 为准，物理约束由 `tools/gen_xdc.py` 生成。
