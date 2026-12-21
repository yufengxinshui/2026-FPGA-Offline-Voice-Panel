# 模块接口与顶层约定（M0 草案）

| 项 | 内容 |
|---|---|
| 文档版本 | v1.3（M9-RTC WP01，RTC 调度/仲裁/存储接口冻结） |
| 日期 | 2026-11-15；M6 回写 2026-11-23；M9-RTC WP01 回写 2026-12-03 |
| 状态 | **接口骨架已定**；Q01 按 3 档（DEV-01）、Q02~Q07 已冻结；M2 锁定 OLED SSD1309 / TB6612 / LD3320 / 4×4 键盘；M6 r02 物理 top/XDC/构建；**M8 r15 十页自由排布 UI 已完成并验收（P0–P4）**；**M9-RTC WP01 接口同步完成（§13），RTL 尚未实施** |
| 适用范围 | 全部 RTL 模块与顶层 |
| 证据等级 | E1（仿真）+ M6 构建/时序；实物 E3/E4 `PENDING_HW` |

---

## 1. 通用约定

1. **单一 `sys_clk` = 50MHz**（R4），全部逻辑在同一时钟域；低速节拍用时钟使能产生（1ms、10ms、1s）。
2. **`sys_rst_n` 低有效**（U2），异步置位、同步释放；模块内部统一 `always @(posedge sys_clk or negedge sys_rst_n)`。
3. **所有命令事件必须是单周期脉冲**，禁止用电平持续表示一条命令；同一命令不得因电平保持而重复执行。
4. 每个模块必须给出 `busy` / `done` / `error`（或 `valid` 脉冲），错误码全项目统一（见 §6）。
5. 执行器输出寄存化，上电复位后为安全态：灯关、风扇停、插座断、蜂鸣器静音。
6. `top` 只做实例化与连线，不承载业务状态机。
7. 跨模块不得直接引用对方内部信号，只通过本文件定义的端口。

---

## 2. 顶层端口草案

### 2.1 板载固定端口

| 端口 | 方向 | 管脚 | 说明 |
|---|---|---|---|
| sys_clk | in | R4 | 50MHz |
| sys_rst_n | in | U2 | 低有效 |
| led[3:0] | out | R2/R3/V2/Y2 | 高有效；M6：LED0=灯光 PWM，LED1/2=中/亮档指示，LED3 保留 |
| beep | out | P16 | 高有效，有源蜂鸣器 |
| iic_scl | out | R6 | 开漏/三态实现，外部 4.7K 上拉 |
| iic_sda | inout | T4 | 双向，外部 4.7K 上拉 |
| uart_rxd | in | U5 | 调试串口（M6 未接入） |
| uart_txd | out | T6 | 调试串口（M6 未接入） |

### 2.2 外部外设端口（J2，候选管脚见 `expansion_io_plan_draft.md`）

| 端口 | 方向 | 说明 |
|---|---|---|
| light_pwm | out | 灯 PWM（3 档，默认 1kHz）；实际接板载 LED0，J2 未分配灯光 |
| motor_pwm | out | TB6612 PWMA（≥20kHz） |
| motor_ain1 | out | TB6612 AIN1（方向） |
| motor_ain2 | out | TB6612 AIN2（方向） |
| relay_in1 | out | 2 路 5V 光耦继电器（N22，**高电平触发**，1=吸合、0=释放；上电默认释放） |
| key_row[3:0] | out | 4×4 键盘行扫描 |
| key_col[3:0] | in | 4×4 键盘列读取（FPGA 内部上拉） |
| ld3320_sdi / ld3320_sck / ld3320_cs | out | LD3320 SPI：M13/N15/M17 |
| ld3320_sdo / ld3320_irq | in | LD3320 SPI 数据/中断：R17/L15 |
| ld3320_rst | out | 语音芯片复位：M16 |
| oled_cs_n / oled_sclk / oled_sdin / oled_dc / oled_res_n | out | SSD1309 OLED 128×64 4 线 SPI（3.3V；官方允许 OLED）；同事表称 12864B ST7920，若换屏需重写驱动 |

> 所有外部端口默认 `LVCMOS33`；实际管脚见 `pinmap_m2.md`。开发板与扩展板两块 5V 电池独立供电，**必须共地**；OLED 电源极性在确认前不得上电（P1）。

---

## 3. 模块接口表

| 模块 | 主要输入 | 主要输出 | 不承担 |
|---|---|---|---|
| `voice_ctrl` | `sys_clk/sys_rst_n`、`init_req`、`chip_reset_req`、SPI MISO、INT | SPI 主控信号、`voice_event`（`cmd_id`+单周期 valid）、`voice_result_confirmed`（脉冲=T0）、`readback_fail_cnt[1:0]`、`unrecog_event`、`state`/`error` | 不决定执行器动作、不做仲裁 |
| `key_matrix` | 键盘行/列、扫描使能 | `key_event`（`key_id[3:0]`+单周期 valid）、`key_raw_valid` | 不解释业务含义 |
| `cmd_arbiter` | `voice_event`、`key_event`、`rtc_scene_req/rtc_scene_id`、`rtc_prewarn`、`scene_busy`、`lock_status`、`silent_status`、`confirm_pending` | `light_setpoint[1:0]`、`fan_setpoint[1:0]`、`socket_setpoint`、`mute_setpoint`、`scene_req`（编号+脉冲）、`rtc_scene_accept`、`beep_req[1:0]`、`ui_msg`、`reject_reason[3:0]`、`lock_refresh` | 不产生 PWM、不做位级时序、不做 RTC 时间比较 |
| `scene_sequencer` | `scene_req`、`t0`（即 `voice_result_confirmed` 或按键事件）、`preempt`、`lock_status` | 三步 `step_valid`（灯/风扇/插座）、`scene_busy`、`scene_done` | 不访问 EEPROM 位级接口 |
| `light_pwm` | `light_level[1:0]` | `light_pwm` | 不解析命令 |
| `fan_pwm` | `fan_level[1:0]` | `fan_pwm`、`fan_en` | 不承载场景计时 |
| `relay_out` | `socket_on` | `relay_out` | 不含消抖/延时策略 |
| `beep_ctrl` | `beep_req[1:0]`、`mute` | `beep`、`busy` | 不判断命令语义 |
| `lcd12864_ctrl` | `ui_msg` 字段组、`refresh_req` | LCD 串行信号、`busy` | 不保存系统主状态 |
| `ui_ctrl` | `ui_msg`、`manual_lock`、`silent_remain`、`rtc_time`、`last_cmd_text`、`rtc_countdown_*`、`rtc_settings_*` | OLED 字段、`ui_screen_id` | 不阻塞执行器控制、不保存定时配置真值 |
| `i2c_master` | `i2c_req`（读/写、器件地址、寄存器、长度）、`wdata` | `i2c_ack`、`rdata`、`busy`、`error` | 不含业务规则 |
| `bus_arbiter` | RTC 请求、EEPROM 请求 | 单一 `i2c_req` 授权 | 不做协议位级 |
| `pcf8563_rtc` | I²C 读结果、`rtc_req`/1s 节拍 | `hour/min/sec/day/month/year` BCD、`valid`、`sample_valid`（合法新样本单周期）、`read_error` | 不判断定时任务、不产生场景请求 |
| `rtc_scheduler` | `rtc_valid`、`sample_valid`、BCD 时分秒、`cfg_*`、`cfg_change`、`schedule_inhibit`、`cancel_req`、`scene_accept` | `prewarn_req`、`countdown_active/countdown_sec/countdown_scene`、`scene_req`（保持电平）、`scene_id` | 不驱动执行器、不解析键盘、不访问 EEPROM |
| `rtc_config_ctrl` | `key_event/key_id`、EEPROM v3 装载值、当前 RTC 时分秒、`save_done/save_error` | `settings_active`、`cal_active`、`cfg_enable/cfg_hour/cfg_min/cfg_sec/cfg_scene`、编辑/校时影子值、`rtc_set_req`、`cfg_change`、`schedule_inhibit`、`save_req` 与保存快照 | 不绘制 OLED、不执行场景、不直接访问 I²C |
| `eeprom_store` | `save_req`、参数快照（含 v2 定时字段）、`load_req` | `params`、`load_done`、`crc_error`、`save_busy`、v2 定时配置 | 不按秒写 RTC 时间 |
| `top` | 全部物理端口 | 全部物理端口 | 不堆业务状态机 |

---

## 4. 命令事件格式

```text
cmd_src[1:0] : 00 = KEY, 01 = VOICE, 10 = RTC
cmd_id[7:0]  : 见 command_dictionary.md §2
cmd_param[7:0] : 恒为 0（r17.3：ESP 结果 param 仍为 0；两段式复合关系由 `cmd_arbiter` 用两个独立 `voice_cmd_id` 组合，不使用 UART param）
cmd_valid    : 单周期脉冲
cmd_ready    : 仲裁器可接收
cmd_accept   : 仲裁结果（执行/拒绝）
reject_reason[3:0] : 见 §6
```

握手规则：

1. 源端在 `cmd_valid=1` 且 `cmd_ready=1` 的同一周期完成提交，不得重发，直到收到 `cmd_accept` 或超时。
2. 仲裁器每周期最多接收一条普通命令；同一周期键盘/语音冲突按“键盘 > 语音”固定优先级选择，其余源保持等待（语音侧最多缓存 1 条）。
3. `voice_result_confirmed` 只由 `voice_ctrl` 在**回读校验通过**后产生一次，作为 T0。
   r17.3 两段式复合命令的**响应起点为最终数字词的 `voice_result_confirmed`**；前缀词不作为 T0、不触发执行器动作。
4. RTC 到点场景不走普通单周期 `cmd_valid` 通道：`rtc_scheduler.scene_req` 保持电平，`scene_id` 在请求期间稳定；`cmd_arbiter` 真正启动 RTC 场景时返回单周期 `rtc_scene_accept`。请求不得因同拍键盘/语音或单周期分支被丢弃，必须在有界仲裁周期内接收。
5. RTC 场景启动后，键盘/语音普通命令仍按既有 A5/A6/A7 规则处理；RTC 到点请求优先于旧场景/确认态/手动锁/残留语音。
6. `cmd_src=10` 仅用于事件标记/调试；RTC 定时场景不占用 `cmd_id` 词条，不使用语音词条表。

---

## 5. 计时与计数规则

| 计时/计数 | 值 | 触发 | 清零 |
|---|---|---|---|
| 响应时间窗口 | 500ms（上限） | T0 → 执行器输出首次变化 | 每次命令 |
| 场景步骤 | 0 / 200 / 400ms | T0 | 场景结束/抢占 |
| 手动锁 | 10s（每对象独立） | 键盘命令完成 | 到期、再次键盘操作（重装）或 RTC 到点强制场景清除 |
| 静默期 | 5s | 连续 3 次无法识别 | 到期 |
| LCD 无操作返回 | 10s | 最后一次有效操作 | 任何有效操作（Q08） |
| 歧义确认超时 | 10s | 候选出现 | 确认/取消/超时 |
| RTC 轮询 | 1s | 自由运行 | —— |
| RTC 预告提前量 | 10s | 目标时刻前 | 每次任务 |
| RTC 到点迟到窗口 | 2s（`FIRE_LATE_SEC`） | 目标时刻 | 接收请求/离开窗口 |
| RTC 活动窗口 | `[F-10, F+2]` 模 86400 | 每日 | 离开窗口自动回 `ARMED` |
| 回读失败计数 | 0～3 | 每次结果回读失败 | 回读成功或语音芯片复位 |
| 无法识别计数 | 0～3 | 每次无法识别 | 任一次有效识别 |

> 所有计时以 1ms 使能为基准，误差 ≤1ms；不得用计数器分频时钟替代。
> RTC 倒计时秒数由 RTC 样本计算，不另建自由运行秒计数器；到点允许约 1 个轮询周期误差。

---

## 6. 统一错误码

| 码 | 名称 | 含义 | LCD 文本 | 蜂鸣 |
|---|---|---|---|---|
| 0x0 | OK | 成功 | —— | 一短鸣 |
| 0x1 | READBACK_FAIL | 单次回读校验失败（已自动重读） | 不显示（内部记录） | 无 |
| 0x2 | VOICE_ABNORMAL | 连续 3 次回读失败 | 识别异常 | 两短鸣 |
| 0x3 | UNRECOGNIZED | 无法识别 | 无法识别 | 两短鸣 |
| 0x4 | SILENT | 静默期内语音被忽略 | 静默 Xs | 无 |
| 0x5 | AMBIGUOUS | 歧义待确认 | 请确认 | 两短鸣 |
| 0x6 | MANUAL_LOCK | 手动锁拒绝 | 手动模式 | 两短鸣 |
| 0x7 | SCENE_BUSY | 场景执行中拒绝 | 场景执行中 | 两短鸣 |
| 0x8 | PARAM_INVALID | 参数非法（M9） | 参数非法 | 两短鸣 |
| 0x9 | STORAGE_ERROR | EEPROM 读写/CRC 错误 | 存储异常 | 两短鸣 |
| 0xA | TIMEOUT | 外设超时 | 外设超时 | 两短鸣 |
| 0xB | CONFIRM_CANCEL | 用户取消 | 已取消 | 两短鸣 |

---

## 7. EEPROM 数据布局（v2 冻结，M9-RTC）

保持 32 字节记录与 A/B 地址不变（A 区 0x0000、B 区 0x0020）：

| 偏移 | 长度 | 字段 | 说明 |
|---|---:|---|---|
| 0x00 | 2 | magic = 0x56 0x50（"VP"） | 空白判断 |
| 0x02 | 1 | format_version | v3 写 0x03；读取兼容 0x01/0x02/0x03 |
| 0x03 | 1 | sequence | 每次写 +1（8 位回绕） |
| 0x04 | 1 | current_scene | 0/1/2 |
| 0x05 | 1 | mute | 0/1（写场景默认值；手动静音不落盘） |
| 0x06 | 1 | wake_en | 唤醒增强模式 0/1（全局设置，掉电保存） |
| 0x07 | 1 | voice_mode | 0xA5=降噪、0x5A=灵敏（全局设置；旧记录 0x00 按降噪） |
| 0x08 | 12 | 三场景参数 | 每场景 4B：灯/风扇/插座/保留 |
| 0x14 | 2 | crc16（CCITT） | v1 覆盖 0x00～0x13；v2 覆盖 0x00～0x13 + 0x16～0x19；v3 覆盖 0x00～0x13 + 0x16～0x1A |
| 0x16 | 1 | rtc_enable | 定时使能，合法值 0/1 |
| 0x17 | 1 | rtc_hour | 二进制 0～23 |
| 0x18 | 1 | rtc_min | 二进制 0～59 |
| 0x19 | 1 | rtc_scene | 目标场景，二进制 0～2 |
| 0x1A | 1 | rtc_sec | 二进制 0～59（v3；v2 记录按 0） |
| 0x1B | 5 | 保留 | 写 0 |

- v1 记录加载后，定时配置使用默认值（使能=1、22:00、睡眠）；下一次保存升级为 v3。
- v2 记录加载后，目标秒按 0 处理；下一次保存升级为 v3。
- 空白或 A/B 双副本无效时使用同一默认配置；v2/v3 定时字段非法（使能>1、时>23、分>59、场景>2、v3 秒>59）视为该副本无效，不得把非法时间送入调度器。
- 保存时必须保留 `current_scene`、`wake_en`、`voice_mode`、三场景参数等既有字段；禁止每秒或因 RTC 刷新写 EEPROM。
- 记录长度 **32 字节 = 1 页**；启动时选"CRC 正确且 sequence 更新"的副本；两份都坏 → 用默认参数并生成首份有效记录。
- 写入流程：写非当前副本 → 10ms → 回读校验 CRC → 更新 sequence。禁止原地覆盖唯一副本；失败保留旧副本并置 `save_error`。
- 写周期按 10ms（AT24C64 手册 p.1）留足等待；EEPROM 访问与 RTC 访问经 `bus_arbiter` 互斥。
- 记录写入在后台完成，**不得阻塞执行器路径**（T0→T1 不受影响）。

---

## 8. 时钟、复位与 IO 约束约定

1. `create_clock -period 20.000 -name sys_clk [get_ports sys_clk]`。
2. 所有物理端口 `LVCMOS33`，除非 M2 明确要求其他标准。
3. `iic_sda` 必须三态实现（`IOBUF` 或 `inout` + 输出使能），空闲释放为高阻。
4. 异步输入（`voice_int_n`、`key_col`）必须两级同步后才可进入状态机。
5. 复位期间所有输出为安全态；`relay_out` 不得出现上电毛刺（需在约束中确认 IO 上电默认态）。
6. ILA 通过内部信号观测，不占用 J2 引脚。

---

## 9. 未冻结项（M2 关闭）

| 编号 | 未冻结项 | 影响 |
|---|---|---|
| I-01 | 语音模块真实协议（SPI/UART、CPOL/CPHA、命令集、复位时序） | **M2 已锁定 LD3320 SPI**；M4 实现 |
| I-02 | 12864 控制器型号、串/并模式、字库、背光极性 | **已冻结**：SSD1309 128×64、4 线 SPI、3.3V、无 MISO；中文字模自制 |
| I-03 | 键盘行列方向、上拉位置 | **已冻结**：FPGA 内部上拉；行/列方向 M7 逐键确认 |
| I-04 | 电机驱动 EN/DIR 语义、PWM 极性与频率上限 | **已冻结**：TB6612 AIN1/AIN2 + PWMA，20kHz，STBY 固定高 |
| I-05 | 继电器触发电平与默认态 | 插座已隔离，恢复时实测 |
| I-06 | 各外设最终管脚 | **M2 已冻结**（`pinmap_m2.md`，23 路 J2） |
| I-07 | 场景参数默认值（Q02/Q03） | **已冻结**：普通=灯中/风扇低/插座断/蜂鸣可鸣；离家=全关+静音 |

---

## 10. M3 实现补充（r01，E1 仿真通过）

### 10.1 OLED（SSD1309，4 线 SPI）

| 项 | 实现值 |
|---|---|
| SCLK | 50MHz / 8 = **6.25MHz**（手册 tcycle≥100ns，余量充足） |
| 字节序 | MSB first；D/C# 低=命令、高=数据；CS# 低有效 |
| 初始化 | 24 条命令：AE, D5 80, A8 3F, D3 00, 40, A1, C8, DA 12, 81 CF, D9 F1, DB 34, 20 00, 2E, A4, A6, AF |
| 寻址 | 水平寻址；每帧写前 21 00 7F / 22 00 07；连续 1024 字节（8 页 × 128 列） |
| 帧缓冲 | `framebuffer_128x64`：1024×8bit；写口=`gfx_engine`；读口由 `eng_sel` 在 OLED 上传与引擎读-改-写之间互斥复用 |
| 显示列表 | `gfx_list`：字形 96×24bit（`last,x[6:0],y[5:0],size[2:0],code[6:0]`）、矩形 24×27bit（`last,x,y,w,h`）；UI 写、引擎读 |
| 图形引擎 | `gfx_engine`：CLEAR → RECT → GLYPH → DONE；仅 `display_busy=0` 时启动；`refresh_req` 单拍脉冲由内部 `refresh_pending` 锁存，忙期间到达不丢失 |
| 字库 | 5×7 / 10×10 / 12×12 / 16×16 / 20×20 / 32×32 六套 ROM（见 §10.1.2） |
| 主界面 | 像素级自由排布，坐标见 §10.1.1；时间每秒刷新 1 次 |
| 刷新时间 | 单帧引擎约 1500–3000 拍；OLED 整帧 1024B @6.25MHz |

#### 10.1.1 M8 主页面坐标（128×64，最终版）

| 元素 | x | y | 字号/说明 |
|---|---|---|---|
| 时间 `HH:MM:SS` | 3/9/15/17/23/29/31/37 | 2 | 5×7；冒号为两个 1×1 点（0x0B） |
| 语音模态文字 | 52、64 | 0 | 12×12 顶栏中央：降噪/灵敏（键盘 8 切换） |
| 场景文字 / 手动锁 | 102、114 / 90 | 0 / 1 | 12×12 / 10×10；场景为普通/睡眠/离家 |
| 灯泡图标 / 灯光文字 | 8 / 30、42 | 12 / 16 | 20×20 / 12×12（关/中档/亮档） |
| 竖分隔线 | 64（宽 1） | 14–49 | 矩形 |
| 风扇图标 / 风扇文字 | 76 / 98、110 | 12 / 16 | 20×20 / 12×12（关/低速/高速） |
| 插头图标 / 插座文字 | 8 / 30、42 | 32 / 36 | 20×20（顶行已削）/ 12×12（连通/断开） |
| 铃铛图标 / 铃声文字 | 76 / 98、110 | 32 / 36 | 20×20（顶行已削）/ 12×12（响铃/静音） |
| 麦克风图标 / 唤醒模式文字 | 5 / 17、29 | 53 / 52 | 10×10 / 12×12（指令/唤醒） |
| 历史图标 / 最近语音回显 | 64 / 78、90、102、114 | 52 | 12×12 时钟图标 + 4 字（贴屏幕下缘） |

#### 10.1.2 字库编码

| ROM | 容量/内容 | 编码要点 |
|---|---|---|
| `font_rom_5x7` | 32 字 × 7 行 × 8bit | 0x01–0x0A 数字；0x0B 冒号（两个 1×1 点）；0x0C `#`、0x0D `*`、0x0E `-`、0x0F `/`、0x10 `→`、0x11 `?` |
| `font_rom_10x10` | 128 字 × 10 行 × 10bit | 仅图标：0x54 房子、0x55 麦克风、0x56 锁 |
| `font_rom_12x12` | 128 字 × 12 行 × 12bit | 0x10 起 68 个汉字（顺序见 `m8_ui_plan.md` §4.2）；0x54 时钟图标、0x55 唤、0x56 醒、0x57 灵、0x58 敏、0x59 降、0x5A 噪、0x5B 'A'、0x5C 'B'、0x5D 默；r17.17 新增 0x5E 置、0x5F 信、0x60 度、0x61 数、0x62 据、0x63 保（r17.18 按行 1..12 重栅格化补全底行）；r17.18 新增 0x64 定、0x65 任、0x66 务、0x67 系、0x68 统 |
| `font_rom_16x16` | 128 字 × 16 行 × 16bit | 仅主字中文（P7–P9 文案），编码见 ROM 头部 |
| `font_rom_20x20` | 8 字 × 20 行 × 20bit | 0 灯泡、1 插头、2 铃铛、3 麦克风、4 锁、5 对勾、6 箭头、7 风扇；插头/铃铛顶行已削，内容 19 行 |
| `font_rom_32x32` | 64 字 × 32 行 × 32bit | 0–9 大数字、10 警告、11–13 普通/睡眠/离家场景图标；0x10–0x37 为手动页 10 个 64×64 图标的 4 个 32×32 tile（每图标 base+0..3 = TL/TR/BL/BR） |

> M8 起主页面不再使用 4 行 × 8 列 16×16 文本层；`font_rom_16x16` 仅保留给 P7–P9 主文案。字符/坐标最终以 `01_rtl/*.v` 与 `00_doc/m8_ui_plan.md` 为准。

### 10.2 键盘

- 扫描：仅一行拉低，20us 建立，0.5ms 形成一次判稳采样。
- 消抖：首个变化样本计为第 1 次，连续 9 次相同（4ms 判稳窗口）才更新稳定矩阵；最坏按下→事件延迟 ≈4.6ms（≤5ms）；按下沿产生单周期 `key_valid`。
- `key_id = row*4 + col`（0~15），低有效；长按不重复；多键按最小键号上报一次。
- 列线使用 FPGA 内部上拉，XDC 在 M5 集成时设置 `PULLTYPE PULLUP`。

### 10.3 风扇与蜂鸣器

- `fan_ctrl`：PWM 周期 2000（25kHz）；档位 0/25%/45%；100ms 软启动（每 1ms +1%）；停止/PWM=0 时 AIN1=AIN2=0。
- `beep_ctrl`：默认 100ms 鸣/100ms 停；模式 1/2/3；静音优先，静音时请求被忽略、鸣叫中置静音立即停止。

### 10.4 I²C / EEPROM / RTC

| 项 | 实现值 |
|---|---|
| I²C 速率 | 每位 3 个 H 相位，H=250；实际约 **66.7kHz**（SCL 高 5us、低 10us，满足 100kHz 标准时序） |
| 字地址 | `addr_bytes`：1=1 字节（PCF8563），2=2 字节（AT24C64） |
| 缓冲 | 32 字节写/读缓冲，`i2c_rd_addr` 异步读 |
| 超时 | 单次事务 10ms，超时强制 STOP + `ack_error` |
| EEPROM 记录 | 32B；r16 为 version 0x01，M9-RTC 起写 v2（0x02）并兼容读取 v1；完整字段见 §7 |
| EEPROM 策略 | A=0x0000、B=0x0020；选 CRC 正确且 sequence 较新副本；写非当前副本 -> 等 10ms -> 回读校验；失败保留旧副本 |
| RTC | 0x51，寄存器 0x02~0x08 七字节；启动 10ms 后读一次，之后 1s 轮询；BCD 合法性 + VL 位检查；每个合法新样本输出一次 `sample_valid` |
| 仲裁 | `bus_arbiter`：EEPROM 优先，一次只授权一个客户端；两主机开漏并联 |

> M3 的 EEPROM/RTC 均为行为模型验证；真实总线电容、时钟拉伸、EEPROM 写周期和 OLED 实物时序在 M7 逐项实测。

---

## 11. M4 实现补充（r01，E1 仿真通过）

### 11.1 LD3320 SPI（Mode 1）

| 项 | 实现值 |
|---|---|
| 模式 | **SPI Mode 1**：SCLK 空闲低，上升沿更新 MOSI，下降沿采样 MISO（手册图 3/图 4） |
| 速率 | 默认 **1MHz**（50MHz/50）；`SCLK_HZ` 参数可调 |
| 事务 | 24 个 SCLK；CS 全程低；事务间 CS 高 ≥1 个 SCLK |
| 命令 | 写 `0x04 + addr + data`；读 `0x05 + addr + dummy` |
| 端口 | `voice_cs_n / voice_sclk / voice_mosi`（out）、`voice_miso`（in） |

### 11.2 `ld3320_ctrl` 端口与行为

| 端口 | 方向 | 说明 |
|---|---|---|
| `init_req` | in | 单周期；重新初始化（上电自动一次） |
| `chip_reset_req` | in | 单周期；复位语音芯片并重初始化 |
| `voice_rst_n` | out | 低有效；复位期间为低 |
| `voice_int_n` | in | 低有效中断；两级同步 + 下降沿检测 |
| `voice_cmd_id[7:0]` | out | 识别结果 ID（0x01~0x13） |
| `voice_event` | out | 单周期；回读校验通过 |
| `voice_result_confirmed` | out | 单周期；T0，与 `voice_event` 同拍 |
| `unrecog_event` | out | 单周期；无法识别 |
| `readback_fail_cnt[1:0]` | out | 回读失败计数（0~3） |
| `voice_abnormal` | out | 单周期；连续 3 次失败 |
| `init_done / init_error / busy` | out | 状态 |
| `state[3:0]` | out | 0=IDLE 1=RESET 2=INIT 3=ADD 4=RUN 5=WAIT 6=READ 7=VERIFY 8=CLEAR 9=ERROR |

### 11.3 时序与重试

| 项 | 实现值 |
|---|---|
| 复位 | RSTB 低 1ms → 高 1ms → CS 低 1ms → 高 1ms |
| 初始化 | 24 写 + 1 读 `0x06`；`0x17=0x35` 后 10ms；`0x89/0xCF/0x17=0x4C` 后 5ms；`0x17=0x48` 后 10ms；末条后 1ms |
| 词条 | 19 条；每条 `B2=0x21` 检查（10 次×10ms）、`C1/C3/08/05/B9/B2/37` |
| 启动 | `35=0x43, 1C=09, BD=20, 08=01, 08=00, B2=FF, 37=06, 1C=0B, 29=10, BD=00`（10 写） |
| 结果读取 | `2B, 29, 02, BF, B2, BA, C5, BF, BA`；先读后清 `29=0, 02=0` |
| 回读通过 | `2B[4]=1`、`BF1=0x35`、`B2=0x21`、`BA1∈1..4`、`BF2=0x35`、`BA2=BA1`、`C5∈1..19` |
| 失败重试 | 单次结果最多重读 3 次；第 3 次失败 → `voice_abnormal` + 复位芯片 |
| 重听 | 清 `2B=0, 1C=0` 后重发启动序列 |
| 初始化失败 | `B2` 10 次≠0x21 → 复位重试 3 次 → `init_error` |
| 仿真缩放 | `DELAY_SCALE=1000`（TB）；综合默认 1 = 真实毫秒 |

> M4 为 E1 仿真；LD3320 实物 SPI 波形、IRQ 电平、复位宽度、识别率与 C5 读后行为在 M7 实测。

---

## 12. M5 实现补充（r01，E1 仿真通过）

### 12.1 `cmd_arbiter`

| 端口组 | 信号 | 说明 |
|---|---|---|
| 语音输入 | `voice_event/voice_cmd_id/voice_unrecog_event/voice_abnormal` | M4 上行事件；单周期 |
| 键盘输入 | `key_event/key_id[3:0]` | M3 键盘事件；单周期 |
| 场景 | `scene_busy/scene_done/scene_step_*`；`scene_req/scene_id/scene_force_all/scene_preempt` | 场景请求与步骤应用 |
| EEPROM 恢复 | `preset_valid/preset_scene/preset_light/preset_fan/preset_socket/preset_mute/preset_wake/preset_voice_mode` | 上电恢复，单周期 |
| 设备 | `light_set[1:0]/fan_set[1:0]/socket_set/mute_set/current_scene[1:0]` | 唯一设备状态持有者 |
| 蜂鸣/UI | `beep_valid/beep_mode`；`ui_msg[3:0]/ui_msg_valid/ui_activity/last_voice_cmd` | 蜂鸣统一延迟一拍发出 |
| 状态 | `lock_status[3:0]`（灯/风扇/插座/静音）、`silent_active/silent_sec/unrecog_count`、`confirm_pending/confirm_sel/confirm_kind`、`reject_reason/reject_valid` | 供 UI/调试 |

- 键盘直接命令（键 0~4/8）与语音直接命令在场景忙时置 `scene_preempt`；键盘场景命令置 `scene_force_all=1` 并刷新四锁。
- 语音场景命令遵守既有锁；三设备全锁拒绝 0x6。
- 确认期仅接受 0x12/0x13（语音）与键 9/10/12~15（键盘）；其他语音忽略，其他键盘取消候选后执行。
- 静音命令/场景静音：先发提示音，`MUTE_DELAY_MS=100` 后置 `mute=1`；取消静音立即生效。

### 12.2 `scene_sequencer`

| 端口 | 说明 |
|---|---|
| `start/start_force_all/scene_id/preempt/lock_status` | 启动、键盘手动优先、抢占、锁 |
| `busy/done/step_valid/step_obj[1:0]/step_val[1:0]/mute_target` | 步骤 0=灯/1=风扇/2=插座；`mute_target` 由仲裁器在 done 后按时序应用 |

- 参数固定：场景 0 灯中/风扇低/插座断/可鸣；场景 1 灯关/风扇低/插座断/静音；场景 2 全关/静音。
- 时序：灯 T0+0、风扇 T0+200ms、插座 T0+400ms；被锁对象跳过但栅格不压缩；`start` 同时到来时按新场景重开。

### 12.3 `ui_ctrl` / `ui_status_screen` / `ui_message_screen`

| 界面 ID | M8 页面 | 内容 |
|---:|---|---|
| 0 | MAIN 主页面 | 时间/语音模态（降噪/灵敏）/场景/锁/四设备/唤醒模式/最近语音回显（§10.1.1） |
| 1 | P2 语音执行成功 | 标题「已识别」+ 对勾 + 「已执行」+ 指令/状态栏 |
| 2 | P1 手动模式 | 四页单设备（`manual_kind` 0灯/1风扇/2继电器/3铃声）：64×64 图标 (32,0)–(95,63) + 12×12 状态字 (100,50)/(112,50)，单字 (106,50) |
| 3 | P7 无法识别 | 模板页：图标 + 16×16「请再说一次」 |
| 4 | P6 识别异常 | 警告图标 + 「正在复位」 |
| 5 | P4 静默 | 标题「静音」+ 32×32 倒计时 + 6 进度点 |
| 6 | P3 歧义确认 | 标题「请确认」+ 四栏（灯/风扇/插座/全部）+ 序号/下划线 + `*确认 #取消` |
| 7 | P5 场景执行中 | 标题「场景执行中」+ 32×32 场景图标 + 场景名 + 进度条 |
| 8 | P8 存储异常 | 模板页：图标 + 「使用默认参数」 |
| 9 | P9 已取消 | 模板页：图标 + 「请再说一次」 |
| 10 | P9 外设超时 | 模板页：图标 + 「请稍候」（RTC 读错误） |
| 11 | 定时任务（r17.18 改版） | 左 12×12 标题「定时任务」(3,0)…(39,0) + 顶栏右场景(72,0)(84,0)/开关(102,0) + 16×16 时间（y=23，三组两位：数字 x=11/22、50/61、89/100，冒号 x=36/75）+ 1px 分隔线 (8,48,112,1) + 底栏 `* 存 0 时 # 取消`（y=52 不变）；共 22 glyph + 2 rect；无按键提示行 |
| 12 | 定时倒计时（M9） | 目标场景、10～0 剩余秒、`#` 取消提示 |
| 13 | 系统时间（r17.18 改版） | 左 12×12 标题「系统时间」(3,0)…(39,0) + 16×16 时间（同 11 排布）+ 1px 分隔线 + 底栏 `* 存 0 设 # 取消`（y=52 不变）；共 19 glyph + 2 rect |
| 14 | 手动锁拒绝 | 锁图标 + 「手动模式」 |
| 15 | 唤醒待命页 | 32×32 鸽子 + 16×16「请吩咐」（随 `window_open` 开合） |
| 16 | 保存提示（r17.17） | 方案 B 左图右文：标题「已存储」+ 20×20 对勾 + 12×12「低置信度数据 / 已保存」；`MSG_SNAP=13`，0 键触发，1.5s 临时页 |

> `screen_id` / `dbg_screen` 为 5 bit（r17.17 起；0~16）。

- 优先级：定时设置 > 定时倒计时 > 确认 > 静默 > 场景执行中 > 1.5s 临时消息 > 唤醒待命页 > 主界面；设置页打开时取消倒计时，倒计时不得被普通临时消息或语音静默页长期遮盖。
- `activity`（有效按键/有效语音/确认操作）刷新 10s；RTC 秒刷新不刷新空闲计时。
- 临时消息 1.5s（`MSG_MS=1500`）；`display_busy` 为 OLED 整帧上传忙，忙时暂停显示列表写入。
- P5 场景进度由 `ui_ctrl` 从 `scene_start` 统一计时（20ms/档，400ms 满格）；`scene_done` 强制满格并保持 `SCENE_HOLD_MS=200ms` 后再切页；新高优先级消息可提前结束保持。`ui_message_screen` 仅接收 `scene_step[4:0]` 绘制进度条。
- 显示链路：`ui_status_screen` / `ui_message_screen` → 显示列表（`main_active` 选择主/消息页写口）→ `gfx_list` → `gfx_engine` → `framebuffer_128x64` → `oled_ssd1309_spi`。
- 列表写入协议：引擎忙时 UI 不写；每帧从地址 0 逐条写，最后一条 `last=1`；无条目时写空哨兵。

### 12.4 `socket_ctrl` 与 `system_core`

- `socket_ctrl`：`relay_out <= socket_on` 寄存输出，上电默认 0。
- `system_core` 参数：`CLK_HZ`、`VOICE_DELAY_SCALE`、`VOICE_SCLK_HZ`、`OLED_CLK_DIV`、`I2C_SCL_HZ`。
- 集成：`tick_gen` + 键盘 + LD3320 + 仲裁 + 场景 + 灯/风扇/蜂鸣/插座 + UI/渲染/OLED + EEPROM/RTC + 双 `i2c_master` + `bus_arbiter`。
- I²C：客户端请求保持；`bus_arbiter GAP_CYCLES=32`；每次 `done` 后加 `e_block/r_block` 一拍门控，防止主机在 S_IDLE 对保持的 req 重复启动。
- EEPROM：`load_done` 上升沿锁存场景/静音/唤醒模式/语音模态/场景参数，下一拍 `preset_valid`；场景 `done` 后 200ms 后台保存。仅 `current_scene`、`wake_en`、`voice_mode` 变更触发保存（200ms 去抖，内容未变不重复写）；手动灯/风扇/插座/静音不落盘，上电按场景默认参数恢复（普通：1/1/0/可鸣；睡眠：0/1/0/静音；离家：0/0/0/静音）。
- RTC：启动读取 + 1s 轮询；装载完成前不记录/不提示读错（避免与 EEPROM 装载并行误报）；装载后持续读错则提示一次「外设超时」，恢复后自动回主页面。
- M9-RTC：新增 `rtc_scheduler`/`rtc_config_ctrl`，`cmd_arbiter` 增加 RTC 到点请求/接收握手，EEPROM 升级 v3（v2 兼容）；设置页 `*` 保存另触发一次 v3 记录写入（含时分秒字段），既有场景保存触发条件不变；接线与端口以 §13 为准。
- 时间同步扩展：新增 `uart_rx`/`uart_time_sync`，`pcf8563_rtc` 增加校时写序列；手动校时与串口授时共用一条写路径。
- `system_core` 不接物理 top/XDC，M6 再接入。

---

## 13. M9-RTC 接口冻结（WP01）

> 本节只冻结接口与握手，RTL 由 WP02/WP04/WP05 实施。除特别说明外，事件均为单周期脉冲，电平信号复位后为 0。
> 自 M9-RTC 起，本文件与 `command_dictionary.md` 为当前接口/语义权威；`m5_plan.md`、`m6_plan.md` 等历史阶段计划不作为实施依据。

### 13.1 `pcf8563_rtc` 增量

| 端口 | 方向 | 宽度 | 说明 |
|---|---|---:|---|
| `valid` | out | 1 | 当前时间有效（电平）；非法 BCD/VL/NACK 时为 0 |
| `sample_valid` | out | 1 | 一个合法 RTC 样本完成并锁存后拉高 1 个 `clk`；不得用 `valid` 上升沿代替，不得在非法样本上产生 |
| `hour_bcd/min_bcd/sec_bcd` | out | 8 | BCD 时分秒，`sample_valid` 同拍稳定 |
| `read_error` | out | 1 | 本次读取失败（沿用 r16 语义） |
| `set_req` | in | 1 | 校时写请求单周期；写控制 `0x00=0` 与 `0x02~0x04`（秒/分/时），写后 10ms 回读 |
| `set_hour/set_min/set_sec` | in | 8 | 待写入时间，二进制 0～23 / 0～59 / 0～59 |
| `set_done/set_error` | out | 1 | 写序列结束单周期；`set_error=1` 表示 NACK/失败 |
| `set_busy` | out | 1 | 写序列进行中 |

### 13.2 `rtc_scheduler`

| 端口 | 方向 | 宽度 | 说明 |
|---|---|---:|---|
| `clk/rst_n` | in | 1 | 50MHz，低有效复位 |
| `rtc_valid` | in | 1 | 接 `pcf8563_rtc.valid` |
| `sample_valid` | in | 1 | 合法新样本单周期 |
| `hour_bcd/min_bcd/sec_bcd` | in | 8 | BCD 时间 |
| `cfg_enable` | in | 1 | 定时使能 |
| `cfg_hour/cfg_min/cfg_sec` | in | 8 | 二进制 0～23 / 0～59 / 0～59 |
| `cfg_scene` | in | 2 | 0=普通、1=睡眠、2=离家 |
| `cfg_change` | in | 1 | 有效配置更新（保存提交/EEPROM 装载）单周期 |
| `time_set` | in | 1 | RTC 校时完成单周期；取消预告/倒计时并重建基线 |
| `schedule_inhibit` | in | 1 | 设置页打开等禁止任务条件，电平 |
| `cancel_req` | in | 1 | 倒计时 `#` 取消本次，单周期 |
| `scene_accept` | in | 1 | 仲裁器真正启动 RTC 场景时返回，单周期 |
| `prewarn_req` | out | 1 | 进入预告窗口时一次，单周期 |
| `countdown_active` | out | 1 | 倒计时有效（预告后至到点/取消/离开窗口） |
| `countdown_sec` | out | 4 | 10～0，由 RTC 样本计算 |
| `countdown_scene` | out | 2 | 倒计时目标场景 |
| `scene_req` | out | 1 | 到点请求，保持电平直到 `scene_accept` |
| `scene_id` | out | 2 | `scene_req` 期间稳定 |

握手与状态要求：

1. 状态机为 `ARMED/WARNED/CANCELLED/FIRED`；同一样本重复到达不得重复产生 `prewarn_req` 或 `scene_req`。
2. 活动窗口 `[F-10, F+2]` 模 86400，支持跨午夜；离开窗口自动回 `ARMED`。
3. `scene_req` 置位后只能由 `scene_accept`、复位、禁用任务（`cfg_enable=0`）或 `schedule_inhibit` 清除；`cfg_change` 只取消尚未到点的预告/倒计时，`rtc_valid=0` 不得清除已锁存的到点请求；不得只发单周期脉冲。
4. `countdown_sec = (F - now) mod 86400`，仅在 0～10 范围输出；不得使用独立自由运行秒计数器。
5. 首个有效样本只建基线：已在预告窗口内可继续等到点但不补发预告；已在迟到窗口内不补跑场景。
6. `rtc_valid=0` 清除预告/倒计时；已锁存 `scene_req` 保持到接收，除非复位/禁用/进入设置。
7. `cfg_change`、`schedule_inhibit` 上升沿取消尚未到点的预告/倒计时并重建基线；`schedule_inhibit` 同时清除未接收的场景请求；`schedule_inhibit` 下降沿后的首个有效样本重新建基线。
8. 大幅时间跳变不得补执行数小时前的任务；`00:00` 任务在前一日 `23:59:50` 预告。

### 13.3 `rtc_config_ctrl`

| 端口 | 方向 | 宽度 | 说明 |
|---|---|---:|---|
| `clk/rst_n` | in | 1 | 50MHz，低有效复位 |
| `key_event/key_id` | in | 1/4 | 键盘事件；仅设置页打开时由本模块解释 |
| `load_valid` | in | 1 | EEPROM v3 装载完成单周期 |
| `load_enable/load_hour/load_min/load_sec/load_scene` | in | 1/8/8/8/2 | 装载值；`load_valid` 同拍稳定 |
| `rtc_hour_bcd/rtc_min_bcd/rtc_sec_bcd` | in | 8 | 当前 RTC 时间，进入校时页时取样 |
| `save_done/save_error` | in | 1/1 | EEPROM 保存结果 |
| `settings_active` | out | 1 | 设置页打开，电平；供 UI 与按键路由 |
| `cal_active` | out | 1 | 校时子页打开（`settings_active && cal_mode`） |
| `schedule_inhibit` | out | 1 | 设置页打开期间为 1（通常等于 `settings_active`） |
| `cfg_enable/cfg_hour/cfg_min/cfg_sec/cfg_scene` | out | 1/8/8/8/2 | 当前有效配置 |
| `edit_enable/edit_hour/edit_min/edit_sec/edit_scene` | out | 1/8/8/8/2 | 影子值，供 UI 显示 |
| `cal_hour/cal_min/cal_sec` | out | 8 | 校时影子值，供 UI 显示 |
| `cfg_change` | out | 1 | 有效配置更新单周期 |
| `rtc_set_req` | out | 1 | 校时写 RTC 请求单周期 |
| `rtc_set_hour/rtc_set_min/rtc_set_sec` | out | 8 | 校时快照 |
| `save_req` | out | 1 | 请求 EEPROM 保存单周期 |
| `save_enable/save_hour/save_min/save_sec/save_scene` | out | 1/8/8/8/2 | 保存快照，保持到 `save_done/save_error` |

按键循环：

- 正常态 `C`（`key_id=11`）进入设置页；进入即拉高 `schedule_inhibit`，取消当前预告/未到点请求。
- 设置页 `1/2` 小时 ±、`3/A` 分钟 ±1、`6/B` 分钟 ±10、`4/5` 秒 ±、`7` 使能切换、`8` 场景循环、`*` 保存退出、`#/C` 放弃退出。
- 设置页内按 `0` 切换到校时子页：编辑当前 RTC 时分秒，`*` 写入 RTC 并退出，`#/C` 放弃；再按 `0` 返回定时子页。
- 设置页打开时按键不得送入 `cmd_arbiter`；只有 `*` 提交并触发 `cfg_change` 与 `save_req`；`#/C` 不写 EEPROM。
- EEPROM 保存失败时保留新配置供本次运行，但必须上报 `save_error`；重启后允许回退最后一份有效记录。

### 13.4 `cmd_arbiter` 增量

| 端口 | 方向 | 宽度 | 说明 |
|---|---|---:|---|
| `rtc_scene_req` | in | 1 | 接调度器保持电平请求 |
| `rtc_scene_id` | in | 2 | RTC 目标场景，请求期间稳定 |
| `rtc_prewarn` | in | 1 | 调度器预告单周期；用于退出旧确认态，不启动场景 |
| `rtc_scene_accept` | out | 1 | 真正启动 RTC 场景时返回单周期 |

行为要求：

1. `rtc_scene_req` 有效时：若空闲，立即以强制全对象启动；若旧场景忙，取消剩余步骤并重启；若确认态存在，清除确认且不执行候选；若手动锁存在，清除四锁且不跳过对象；语音静默期不阻止。
2. 启动后置 `scene_force_all=1`，复用 `scene_sequencer` 的 0/200/400ms 时序；返回 `rtc_scene_accept` 后调度器清请求。
3. RTC 场景完成前，残留语音直接/场景结果忽略，不得覆盖定时场景；键盘命令仍可按 A5/A6/A7 抢占。
4. RTC 请求不得被普通语音/键盘事件长期饿死；在有界仲裁周期内必须接收。
5. RTC 事件不得写 `last_voice_cmd`，不得产生 `ui_activity`。
6. `rtc_prewarn` 仅清除 `confirm_pending`，不改变设备状态、不启动场景、不产生蜂鸣（蜂鸣由 system_core 直接送 `beep_ctrl`）。

### 13.4.1 UART 授时（M9 扩展）

| 模块 | 端口 | 说明 |
|---|---|---|
| `uart_rx` | `rx` → `rx_valid/rx_data` | 9600 8N1，两级同步，停止位有效才输出 |
| `uart_time_sync` | `rx_valid/rx_data` → `set_req/set_hour/min/sec` | 帧 `"T"+HHMMSS+换行`；时分秒范围校验；1s 无字节复位帧 |

- 顶层 `uart_rxd` 使用板载 UART 引脚 U5，内部上拉；T6（TXD）本版未使用。
- 设置页打开时串口授时被门控，手动校时优先；串口帧写入后与手动校时走同一条 PCF8563 写序列。
- PC 端脚本：`99_script/sync_time.ps1 -Port COMx`，每 10s 发送一次当前时间。

### 13.4.2 JTAG/VIO 授时（M9 扩展）

- `vio_1` 调试核：`probe_out0/1/2` = 时/分/秒（8bit 二进制），`probe_out3` = commit。
- `vio_time_sync` 对 25 位 VIO 输出做两级同步，commit 上升沿产生单周期 `set_req`；时分秒范围由 `system_core` 校验。
- 电脑端脚本：`99_script/jtag_sync_time.tcl`，通过自带 JTAG 下载器连接 `hw_server`，写入 probe 后以 1→0 脉冲 commit；`-tclargs loop` 每 10s 同步一次。
- 该路径与手动/串口授时共用 `pcf8563_rtc.set_*` 写序列；设置页打开时被门控。

### 13.5 `ui_ctrl` 增量

| 端口 | 方向 | 宽度 | 说明 |
|---|---|---:|---|
| `rtc_countdown_active` | in | 1 | 倒计时页使能 |
| `rtc_countdown_sec` | in | 4 | 10～0 |
| `rtc_countdown_scene` | in | 2 | 目标场景 |
| `rtc_settings_active` | in | 1 | 设置页使能 |
| `rtc_edit_enable/edit_hour/edit_min/edit_sec/edit_scene` | in | 1/8/8/8/2 | 影子值显示 |
| `rtc_cal_active/cal_hour/cal_min/cal_sec` | in | 1/8/8/8 | 校时页使能与校时影子值 |

- 新增界面：`11=定时设置`、`12=定时倒计时`、`13=校时`；优先级 校时 > 定时设置 > 倒计时，打开时下层页面不显示。
- 倒计时页至少显示目标场景、剩余秒、`#` 取消提示；不得被普通 2s 临时消息或语音静默页长期遮盖。
- RTC 到点后由现有场景页接管；RTC 秒刷新不重置 UI 10s 无操作计时，不更新最近语音回显。
- UI 不保存配置真值，只显示 `rtc_config_ctrl` 的影子值/有效值。

### 13.6 顶层集成约定（WP07）

- `pcf8563_rtc.sample_valid` → `rtc_scheduler`；`rtc_scheduler.prewarn_req` → `beep_ctrl`（`beep_mode=3`）与 `cmd_arbiter.rtc_prewarn`。
- `rtc_scheduler.scene_req/scene_id` → `cmd_arbiter`；`cmd_arbiter.rtc_scene_accept` → `rtc_scheduler.scene_accept`。
- 手动校时 `rtc_config_ctrl.rtc_set_*` 与串口授时 `uart_time_sync.set_*` 合并后送 `pcf8563_rtc.set_*`；`set_done && !set_error` → `rtc_scheduler.time_set`。
- 顶层新增 `uart_rxd`（U5，LVCMOS33 上拉）；`uart_txd`（T6）本版未使用。
- 设置页打开时，键盘事件只送 `rtc_config_ctrl`；倒计时期间 `#` 送 `rtc_scheduler.cancel_req`，其余键仍送 `cmd_arbiter`。
- `beep_ctrl.busy` 必须接出；蜂鸣忙不得阻塞 RTC 场景启动或执行器。
- EEPROM 保存同时携带 v2 定时字段；保存快照由 `system_core` 用当前场景、唤醒模式、语音模态、三场景参数与 `rtc_config_ctrl` 的定时字段组合，确保既有字段不丢失。
- 不修改 `top.v`、XDC、LD3320 词条表。
