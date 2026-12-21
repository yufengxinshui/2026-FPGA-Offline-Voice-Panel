# 基于 FPGA 的离线语音交互式设备控制面板

> **说明**：本目录是仓库的**主代码**；[`../FB20/`](../FB20/) 是另一套完全独立的实现（SystemVerilog + LD3320），两者不可混用。仓库总览见 [`../README.md`](../README.md)。
>
> **Release 资产待补传**：本文档中指向本仓库 Release / tag 的链接（烧录包 `r18.6_flash_pack.zip`、历史版本 zip、功能演示视频等）**尚未上传**，暂时无法访问。最新冻结版的完整交付物可直接取自 `GuoSai2026_12_ZhenTi/voice_panel/07_delivery/r18.6_frozen/`。
>
> **未上传内容**：`07_delivery/` 下除 `r18.6_frozen/` 外的 26 个历史版本、`06_evidence/` 过程证据目录（112 MB 截图与构建日志）、全部 `*.log`。

![version](https://img.shields.io/badge/version-r18.6-1f6feb)
![build](https://img.shields.io/badge/build-B20261218__232234-2ea043)
![device](https://img.shields.io/badge/device-xc7a35tfgg484--2-6f42c1)
![WNS](https://img.shields.io/badge/WNS-%2B6.035%20ns-0a7d32)

> **最新冻结版：r18.6**（2026-12-18，Build `B20261218_232234`）
>
> - **源码**：`r18` 分支（冻结提交 `da205b3`，tag `r18.6`）
> - **烧录包**：[Release r18.6](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/releases/tag/r18.6)（`r18.6_flash_pack.zip`）
> - **交付目录**：`GuoSai2026_12_ZhenTi/voice_panel/07_delivery/r18.6_frozen/`
> - **时序 / DRC**：WNS **+6.035 ns** / WHS **+0.056 ns**，DRC 0 Error；QSPI 固化 PASS
> - **配套语音端**：ESP 固件沿用 r18.4（`0xC10D0`，790 736 B），词表 CRC `0xDB54`

![整机结构剖面与标注](docs/readme/overview_annotated.png)

## 项目简介

本项目在 Xilinx Artix-7（`xc7a35tfgg484-2`，正点原子 ATK-DF7A35 平台）上实现一套「离线语音 + 手动」双通道的设备控制面板。系统以 50 MHz 单时钟域运行，外接 4×4 矩阵键盘、SSD1309 128×64 OLED、AT24C64 EEPROM、PCF8563 实时时钟、PWM 直驱静音风扇、光耦继电器插座与 PWM 调光灯，并通过 UART 与 ESP32-S3-Korvo-2 语音模块（基于乐鑫 ESP-SR 离线语音方案）构成「识别—回读—执行」闭环。

整套设计包含 44 个 Verilog 模块、27 个 testbench 与 4 类外设行为模型，覆盖语音链路配置、三源命令仲裁、场景时序执行、图形化 UI、掉电存储与 RTC 定时等完整链路。

## 核心功能

- **语音识别接入**：FPGA 主导语音模块上电初始化、28 条词表下发与识别结果回读校验；连续 3 次校验失败自动复位语音模块并提示「识别异常」。
- **设备控制**：调光灯 3 档 PWM 调光（关 / 中档 20% / 亮档 100%，3.05 kHz）；风扇 2 档调速（25 kHz，低速 25% / 高速 45%，100 ms 软启动，无可听噪声）；光耦继电器插座通断；语音确认到动作 ≤ 500 ms。
- **显示与反馈**：128×64 OLED 实时显示场景、灯档、插座、风扇、最近语音文字与 RTC 时分秒；成功单短鸣、失败/无法识别双短鸣；10 秒无操作返回主界面。
- **场景模式**：普通 / 睡眠 / 离家三场景，一次语音完成切换，灯 / 风扇 / 插座按 0 / 200 / 400 ms 栅格依次动作；参数存 I²C EEPROM，掉电重启恢复断电前场景。
- **防误识别**：歧义指令弹候选页二次确认；连续 3 次无法识别进入 5 秒静默期；键盘操作后 10 秒内同名语音不覆盖并提示「手动模式」。
- **扩展能力**：RTC 定时场景（到点前 10 秒三短鸣预告）与「语音 + 数字」两段式复合命令。

## 系统架构

采用「物理顶层 + 系统核 + 功能模块」三级结构：`top` 只做例化与连线，`system_core` 承担全部业务，ILA / VIO 仅在综合时例化。功能按「输入 → 仲裁 → 执行 → 呈现 → 存储」五个职责域划分：

```text
top
├── system_core
│   ├── 输入层：key_matrix_scan / esp32_voice_ctrl（voice_frame_rx、esp_word_rom）
│   │          / uart_time_sync / vio_time_sync / pcf8563_rtc
│   ├── 仲裁层：cmd_arbiter / rtc_scheduler / scene_sequencer / rtc_config_ctrl
│   ├── 执行层：led_lamp_ctrl / fan_ctrl / socket_ctrl / beep_ctrl
│   ├── 呈现层：ui_ctrl / ui_status_screen / ui_message_screen / gfx_list / gfx_engine
│   │          / framebuffer_128x64 / font_rom ×6 / oled_ssd1309_spi
│   └── 存储层：eeprom_store / i2c_master / bus_arbiter
└── vio_0 / vio_1 / ila_0（调试，仅综合时例化）
```

- **单一 50 MHz 时钟域**：低速节拍由 `tick_gen` 产生 1 ms / 10 ms / 1 s 使能，无跨域握手与异步 FIFO。
- **仲裁规则**：键盘 > 语音固定优先级，RTC 到点最高优先（清锁、退出确认 / 两段式、抢占旧场景）。
- **关键时序预算**：T0→执行器首次变化 ≤ 500 ms；场景 T0+0 / 200 / 400 ms；手动锁 10 s；静默期 5 s；歧义确认 10 s；主界面返回 10 s；RTC 轮询 1 s，预告提前 10 s，迟到窗口 5 s。

![主控制程序流程图](docs/readme/flow_main_control.png)

### 关键模块

| 模块 | 职责要点 |
| --- | --- |
| `esp32_voice_ctrl` | 语音链路状态机：EN 复位 → READY → SET_CONFIG → INIT_BEGIN → ADD_WORD×28 → INIT_COMMIT → START → LISTEN → READ_RESULT → VERIFY → ACK；同 SEQ 50 ms×3 重传，监听态检测 READY 自动重配 |
| `cmd_arbiter` | 三源命令单周期仲裁；维护灯 / 风扇 / 插座 / 静音四类 10 s 手动锁、5 s 静默期、10 s 歧义确认态、5 s 两段式等待态 |
| `scene_sequencer` | 按 T0 / 200 / 400 ms 发出灯、风扇、插座三步 `step_valid`；被锁对象跳过但栅格不压缩 |
| `gfx_engine` | CLEAR → RECT → GLYPH → DONE 四段流水，按「页 × 列」读-改-写帧缓冲 |
| `ui_ctrl` | 页面优先级：校时 / 定时设置 > 定时倒计时 > 歧义确认 > 静默 > 场景执行 > 1.5 s 临时消息 > 唤醒待命页 > 主界面 |
| `eeprom_store` | 32 字节记录 A/B 双副本（0x0000 / 0x0020），写非当前副本 → 10 ms → 回读校验，失败保留旧副本 |

## 设计创新点

### 1. 时间缩微与选择性折叠

在不换工艺、不提频的前提下，从逻辑级、存储级、物理级三层协同优化：

| 层级 | 优化动作 | 实测效果 |
| --- | --- | --- |
| 逻辑级 | RTC 目标时刻计算前置：装载时算好目标秒写入寄存器，调度器直接取寄存器 | 关键路径 21 → 5 级（−76.2%） |
| 存储级 | 六套字库选择性激活：只使能当前字号对应 ROM，其余保持输出、不加等待拍 | 行读取 94 746 → 456 次（−99.52%） |
| 物理级 | 对最差路径 23 个叶单元施加局部 Pblock，缩短关键互连 | 该路径布线 8.935 → 8.235 ns（−7.83%） |
| 系统级 | 全设计单一 50 MHz 时钟域，无跨域握手与异步 FIFO | 状态响应速度 +7.8% |

### 2. ESP-SR 离线语音模型

语音识别引擎采用乐鑫 ESP-SR 离线语音框架，全部推理在开发板本地完成，不依赖云端。

| 项 | 参数 |
| --- | --- |
| 网络结构 | 3 层 CNN 编码器 + 全连接分类层，输出 28 类命令，参数量 41 K |
| 输入 | 16 kHz 双麦音频（AFE：AEC / NS / SE / VAD / AGC） |
| 训练数据 | 28 条命令词、17 名录制者、476 条样本；100 轮，lr 1e-3，batch 8 |
| 训练策略 | RNNT + CTC 混合，类别权重平衡，最优权重保存 |
| 结果 | loss 0.4779，训练准确率 0.8125，验证准确率 0.9375 |
| 部署 | INT8 量化，模型 3.4 MB；18 KB RAM + 2920 KB PSRAM；单帧推理 8 ms |

开发板支持按键 0 保存上一步误识别 / 漏识别的音频与置信度，形成「现场采集—回流训练—精度调优」闭环。

### 3. 双模态工作点与唤醒窗口代次机制

- **降噪模态**：双麦波束成形 + 降噪（SE+NS 串联），数字增益 1.0×，压制环境噪声误触发。
- **灵敏模态**：关闭波束成形、单麦全向拾音，叠加 2.0× 数字增益（带饱和保护），提升远场与轻音量召回。
- 两套工作点各有独立判决参数表（分层置信度门槛、短语音门控、同词冷却、无法识别上报策略），键盘 8 键运行中切换，走软重配、掉电记忆。
- **唤醒增强模式**：「晓歌你好」开窗，窗口 10 秒，窗口外命令直接丢弃，窗口内屏幕进入「请吩咐」待命页；引入窗口代次（generation），以代次镜像判定命令是否属于当前窗口，避免旧窗口迟到帧被新窗口执行。

### 4. 两段式「语音 + 数字」参数化控制

把复合指令拆成两条联通式交互：先说「风扇设为」/「灯光设为」（单鸣确认，开 5 秒参数窗口），再说「一档」/「二档」完成绑定执行；任一次不成立都不动作。等待期键盘 `#` 取消，语音「确认执行 / 取消操作」静默，非等待状态单独说「一档 / 二档」不执行。组合逻辑由 FPGA 侧 `cmd_arbiter` 完成，UART 帧结构不变。

## 语音链路

语音前端为 ESP32-S3 离线语音模组，由 FPGA 作为主控，通过 115200 8N1 UART 自定义协议完成「初始化 → 词条写入 → 结果读取 → 回读校验 → 失败复位」全流程。

- **帧格式**：`AA 55`(2B) + `VER/TYPE/SEQ`(各 1B) + `LEN`(2B) + `PAYLOAD`(≤64B) + `CRC16`(2B，CCITT，覆盖 VER~PAYLOAD)。
- **流同步**：按 `AA 55` 同步；LEN>64 或 20 ms 超时丢弃重同步；CRC 错仅置 `crc_error` 脉冲、不断链。
- **词表**：28 条，`WORDSET_CRC = 0xDB54`；两端 CRC 不一致拒绝进入识别态。
- **可靠性**：同 SEQ 50 ms 间隔最多 3 次重传；监听态收到 READY 自动重配；模态 / 唤醒切换从 SET_CONFIG 起软重配（不拉 EN）；3 s 发送看门狗强制重初始化。

![语音链路配置流程](docs/readme/flow_voice_link.png)

## UI 与交互

128×64 1-bit OLED，8× 放大还原：

![主界面](docs/readme/ui_main.png)

*主界面：时间、语音模态、场景、灯光 / 风扇 / 插座 / 铃声四状态、底栏最近指令回显*

![外设手动页](docs/readme/ui_manual_pages.png)

*外设手动页：灯光 / 风扇 / 插座 / 铃声的状态图标与状态文字*

![歧义确认页](docs/readme/ui_confirm_page.png)

*歧义确认页：1~4 选择灯 / 风扇 / 插座 / 全部，`*` 确认、`#` 取消，10 s 超时取消*

![异常提示页](docs/readme/ui_error_pages.png)

*异常提示页：无法识别 / 识别异常 / 存储异常 / 已取消 / 外设超时*

![定时任务、系统时间与倒计时页](docs/readme/ui_timer_pages.png)

*定时任务页、系统时间页与倒计时页（剩余 10~0 秒）*

## 仿真验证

仿真采用 Vivado XSim，含 27 个 testbench 与 4 类外设行为模型（ESP32-S3 语音协议、I²C 器件、4×4 键盘、SSD1309），覆盖模块级与系统级验证；模型按器件时序建模，可在无实物条件下复现总线级异常。

| 用例 | 覆盖内容 | 结果 |
| --- | --- | --- |
| `tb_cmd_arbiter` | 优先级、四类手动锁、静默、歧义确认、两段式、RTC 抢占 | PASS，checks=380，fails=0 |
| `tb_esp32_voice_ctrl` | 帧解析、CRC 错、同 SEQ 重传、回读失败复位、READY 重同步 | PASS，checks=6，fails=0 |
| `tb_scene_sequencer` | 0 / 200 / 400 ms 栅格、锁定跳过、抢占、重复触发 | PASS，checks=59，fails=0 |
| `tb_i2c_eeprom` | 空白 / 坏副本 / 写中断 / 回读失败 / NACK / 掉电恢复 | PASS |
| `tb_ui_ctrl` / `tb_m8_p3` | 页面优先级、消息时长、锁页与结果页分离 | PASS |
| `tb_pcf8563_rtc` / `tb_rtc_scheduler` | BCD 合法性、跨午夜、跳秒、预告与到点 | PASS |
| `tb_fan_ctrl` | 25 kHz、25% / 45% 两档、100 ms 软启动、停止安全态 | PASS，checks=9，errors=0 |

![UART 收帧与 CRC16 校验仿真波形](docs/readme/sim_uart_crc.png)

*UART 收帧与 CRC16（115200，`AA 55 ...` 帧，CRC 由 `ffff` 校验至 `17b1`，`frame_valid` 于 777.95 μs 拉高）*

![语音命令仲裁与单拍下发波形](docs/readme/sim_cmd_arbiter.png)

*语音命令仲裁：`voice_event` 单拍触发 `light_set` 0→1，重复命令不再动作*

![场景三步栅格波形](docs/readme/sim_scene_grid.png)

*场景三步栅格：灯 1.000 ms、风扇 201.000 ms、插座 401.000 ms，间隔严格 200.000 ms*

![灯光 PWM 调光波形](docs/readme/sim_lamp_pwm.png)

*灯光 PWM：3.05 kHz 载波，占空比 0x0CCD（20% 中档）、0x4000（100% 亮档）、0x0000（关）*

## 性能结果（r18.6）

| 指标 | 结果 |
| --- | --- |
| 器件 / 工具 | xc7a35tfgg484-2 / Vivado 2020.2 |
| 时钟约束 | 50 MHz（20 ns） |
| WNS / WHS | **+6.035378 ns** / **+0.055958 ns** |
| DRC | 0 Error / 43 Warning |
| 资源 | LUT 8310（39.95%）、FF 7348（17.66%）、BRAM 19.5（39.00%）、DSP 0、IOB 31 |
| Build ID | `B20261218_232234` |
| QSPI 固化 | PASS（mt25ql128，16 MB；擦除 → 写入 → 校验） |

> 功耗：r18 实现报告的 vectorless 结果为 0.112 W（静态 0.073 W / 动态 0.039 W，Confidence Low）；r18.6 仅调整风扇低速占空比常数，未重新导出功耗报告。

## 板级验证

平台 ATK-DF7A35（xc7a35t）+ ESP32-S3-Korvo-2，Vivado 2020.2，JTAG 下载与 QSPI 固化双路径；构建配置 Master SPI ×4，冷启动自动加载。

| 项目 | 验证结果 |
| --- | --- |
| 语音词表下发 | 28 条全部写入成功，CRC `0xDB54` 一致 |
| 语音直接命令 | 开灯 / 关灯 / 风扇增减 / 场景等命令正常触发 |
| 双模态切换 | 降噪 / 灵敏切换生效，掉电保持 |
| 两段式复合命令 | 「风扇设为」→「一档 / 二档」进入等待并执行对应档位 |
| 歧义确认 | 候选页正常，1~4 选择、`*` 确认、`#` 取消均生效 |
| 回读校验 | 连续 3 次失败后提示「识别异常」并复位语音模块 |
| 场景切换 | 灯 / 风扇 / 插座按 200 ms 栅格依次动作 |
| 掉电恢复 | 恢复断电前场景及该场景默认参数 |
| RTC 定时 | 到点前 10 秒三短鸣，到点执行目标场景 |
| 风扇调优 | 低速 25% 正常起转，高速 45% 噪声明显降低 |
| QSPI 固化 | 冷启动正常 |

**识别率统计**（每组 ≥10 次；正确 = 词条正确且回读校验通过）：

| 模态 | 距离 | 角度 | 测试 | 正确 | 识别率 | 误触发 |
| --- | --- | --- | --- | --- | --- | --- |
| 降噪 | 0.5 m | 0° | 10 | 10 | 100% | 0 |
| 降噪 | 0.5 m | ±30° | 10 | 10 | 100% | 0 |
| 降噪 | 1.0 m | 0° | 10 | 10 | 100% | 0 |
| 降噪 | 1.0 m | ±30° | 10 | 9 | 90% | 0 |
| 灵敏 | 0.5 m | 0° | 10 | 10 | 100% | 0 |
| 灵敏 | 0.5 m | ±30° | 10 | 10 | 100% | 0 |
| 灵敏 | 1.0 m | 0° | 10 | 10 | 100% | 0 |
| 灵敏 | 1.0 m | ±30° | 10 | 8 | 80% | 1 |

合计 77 / 80 = **96.3%**，误触发 1 次。

![现场效果演示截图](docs/readme/field_photo.jpg)

*整机面板正视、麦克风开孔、侧面散热孔与键盘灯光区（2026-12-15 实拍）*

## 快速开始

### 直接烧录

1. 从 [Release r18.6](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/releases/tag/r18.6) 下载 `r18.6_flash_pack.zip` 并完整解压（含 `top.bit`、`top.ltx`、`esp/`、烧录脚本、`manifest.md`、`SHA256SUMS.txt`）。
2. **FPGA JTAG 临时烧录**：给核心板与扩展板上电、接 JTAG，执行 `1_flash_fpga_jtag.bat`，看到 `PROGRAM_DONE` 即成功。
3. **QSPI 固化（断电保持）**：执行 `2_flash_qspi.bat`，看到 `FLASH_RESULT: PASS` 即成功；固化完成后断电重启验证自动加载（中途勿断电）。
4. **ESP32-S3 烧录**：先断开 ESP 的 RXD 与 FPGA 连线，语音板接 USB，执行 `3_flash_esp.bat COMx`（COM 号按实际修改，115200），看到 `Hash of data verified` 即成功。
5. **上电顺序**：FPGA 核心板 → 扩展板 → ESP32；断电反序。

> FPGA 与 ESP 两端必须同版本配套：r18.6 的 ESP 固件沿用 r18.4（`0xC10D0`），词表 CRC `0xDB54`，禁止混烧。

### 从源码重建

在 `GuoSai2026_12_ZhenTi/voice_panel/` 下执行：

```bash
vivado -mode batch -notrace -source 99_script/build.tcl
```

仓库不提供 `.xpr`；在 Vivado GUI 中编辑前，先执行上述命令生成 `04_prj` 工程。

## 目录结构

| 目录 | 内容 |
| --- | --- |
| `00_doc/` | 方案、接口、引脚、命令字典、交接文档 |
| `01_rtl/` | Verilog 源码与 IP `.xci` |
| `02_sim/` | testbench 与行为模型 |
| `03_constr/` | 时序与引脚约束 |
| `04_prj/` `05_out/` | Vivado 工程与构建输出（不入库） |
| `06_evidence/` | 阶段证据与验证报告 |
| `07_delivery/` | 各版本交付包（bit / ltx / esp 固件四件套 / 报告） |
| `08_esp32_src/` | ESP32 语音端源码 |
| `99_script/` | 构建、仿真、烧录脚本 |

## 版本记录

| 版本 | 日期 | Build / 说明 |
| --- | --- | --- |
| **r18.6** | 2026-12-18 | B20261218_232234；风扇低速档 20%→**25%**，解决低速偶发不起转；ESP 沿用 r18.4 `0xC10D0`；JTAG + QSPI 固化 PASS |
| r18.5 | 2026-12-16 | B20261216_203231；风扇低速档 15%→20% |
| r18.4 | 2026-12-16 | B20261215_163717；降噪指令模式后置增益 1.1×；ESP 固件重建 `0xC10D0` |
| r18.3 | 2026-12-16 | 无法识别最小上报间隔 2000 ms→800 ms |
| r18.2 | 2026-12-16 | 降噪唤醒等待态增益 1.3×→1.2× |
| r18.1 | 2026-12-16 | ESP 唤醒等待态切 `0x14` 词表 + 1.3× 增益 |
| r18 | 2026-12-15 | 风扇 PWM 两档降噪调优（低速 15% / 高速 45%，25 kHz） |

历史版本以 Git tag（`r18.1`~`r18.6`）追溯；r18.6 的现场烧录包作为 Release 资产发布。

## 文档入口

- 发布索引：[`07_delivery/README.md`](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/blob/r18/GuoSai2026_12_ZhenTi/voice_panel/07_delivery/README.md)
- 交接手册：[`00_doc/handover.md`](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/blob/r18/GuoSai2026_12_ZhenTi/voice_panel/00_doc/handover.md)
- 命令字典：[`00_doc/command_dictionary.md`](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/blob/r18/GuoSai2026_12_ZhenTi/voice_panel/00_doc/command_dictionary.md)
- 接口时序：[`00_doc/interface.md`](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/blob/r18/GuoSai2026_12_ZhenTi/voice_panel/00_doc/interface.md)
- 全部标签：[`tags`](https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel/tags)
