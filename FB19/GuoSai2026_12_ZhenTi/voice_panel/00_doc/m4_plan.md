# M4 实施计划：LD3320 语音控制器（E1）

| 项 | 内容 |
|---|---|
| 阶段 | M4（LD3320 语音控制器 + 器件模型 + 自检仿真） |
| 日期 | 2026-11-23 |
| 依据 | `handover.md` §8.4；`requirements_traceability.md` B1；`test_plan.md` TC-VOICE-01/02/03；`model_contract.md` §2；`interface.md` §3/§4 |
| 状态 | **已批准并执行（M4 r01 用户 2026-11-23 验收通过，M4 关闭）** |
| 证据上限 | **E1**（Vivado/xsim 行为仿真）；不综合、不生成 bit、不上板 |
| 同事资源 | `D:/1Desktop/FPGA/voice_interact_system/`（LD3320 参考实现，已核对） |

---

## 1. 目标与边界

### 1.1 本阶段目标（B1 全流程）

1. FPGA 控制 LD3320 **初始化**（复位 + 通用初始化 + ASR 初始化）。
2. FPGA 写入 **≥12 条词条**（本阶段 19 条，拼音串，含 ID）。
3. FPGA **读取识别结果**（2B/B2/BF/BA/C5）。
4. 每次结果执行 **回读校验**：读 BF/BA + C5，再读一次状态；不一致则自动重读。
5. **连续 3 次回读失败** → 输出“识别异常”事件并自动复位语音芯片，复位后重新初始化。
6. 无法识别时输出 `unrecog_event`（5s 静默由 M5 仲裁器实现）。
7. 识别成功后重新启动 ASR，保持连续监听。

### 1.2 明确不做（边界）

- 不做 M5 的仲裁、手动锁、10s、5s 静默、三场景、UI 异常界面。
- 不做执行器动作（灯/风扇/插座/蜂鸣）。
- 不实现 M9 数字词条与复合命令。
- 不综合、不生成 bit/ltx、不上板、不使用 ILA。
- 不修改 M1 基线、`top.v`、`top.xdc`、`build.tcl`。
- 不修改赛题/PDF/`_render/`。

---

## 2. 同事代码复用评估（已逐文件核对）

参考目录：`D:/1Desktop/FPGA/voice_interact_system/`

| 文件 | 可复用内容 | 结论 |
|---|---|---|
| `02_periph_drv/rtl/ld3320_ctrl.v` | 24 条初始化写序列、词条写入子阶段、ASR 启动序列、IRQ 结果读取顺序 | **作为参考，按本项目接口重写** |
| `02_periph_drv/rtl/ld3320_spi.v` | 24bit 事务结构、0x04/0x05 命令、CS 全程有效 | **重写**（SPI 模式错误，见 §2.2） |
| `02_periph_drv/tb/tb_ld3320.v` | 寄存器模型思路、IRQ 注入方法 | 参考；本项目另写自检模型 |
| `03_cmd_arb/rtl/voc_decoder.v` | 词条 ID→指令映射思路 | 不采用（ID 顺序与本项目不同） |
| `03_cmd_arb/rtl/cmd_defines.vh` | 无 | 不采用（本项目以 `command_dictionary.md` 为准） |

### 2.1 可直接借鉴的协议事实（已对照 LD3320 开发手册核对）

- 写：`0x04 + addr + data`；读：`0x05 + addr + 读 data`；CS 全程低有效。
- 复位：`RSTB=1 → 延时 → RSTB=0 → 延时 → RSTB=1 → 延时 → CS 低 → 延时 → CS 高`（手册 p.10-11）。
- 通用初始化 15 条 + ASR 初始化 9 条（手册 p.12-13），关键延时：`0x17=0x35` 后 10ms、`0x89=0x03`/`0xCF=0x43`/`0x17=0x4C`/`0x17=0x48` 后 5ms。
- 词条写入：等 `B2=0x21` → `C1=ID` → `C3=0` → `08=04` → 1ms → `08=00` → 1ms → 逐字符写 `0x05` → `B9=长度` → `B2=FF` → `37=04`（手册 p.16）。
- 启动识别：`35=MIC_VOL(0x43)` → `1C=09` → `BD=20` → `08=01` → 1ms → `08=00` → 1ms → 等 `B2=0x21` → `B2=FF` → `37=06` → 5ms → `1C=0B` → `29=10` → `BD=00`（手册 p.17，共 10 条写）。
- 中断处理：读 `2B`、`29`、`02`；写 `29=0`、`02=0`；检查 `2B[4]`、`BF=0x35`、`B2=0x21`；读 `BA`、`C5`；处理完写 `2B=0`、`1C=0`（手册 p.21）。
- 词条约束：最多 50 条；每条拼音串 ≤20 字符（参考代码缓冲）；小写拼音、空格分隔。

### 2.2 同事代码必须修正的问题

| # | 问题 | 证据 | M4 处理 |
|---|---|---|---|
| 1 | **SPI 模式错误**：同事用 `SCK` 空闲高（CPOL=1）、下降沿采样 | 手册图 3/图 4 明确 `SDCK` 空闲低、标注“下降沿有效” = SPI Mode 1（CPOL=0/CPHA=1） | 重写 SPI 主机：空闲低，上升沿更新 MOSI，下降沿采样 MISO |
| 2 | 无回读校验、无 3 次失败复位；`init_error`/`S_FAIL` 未使用 | 代码全文 | 新增校验/重试/复位状态机 |
| 3 | 结果处理未清中断：未写 `29=0`、`02=0`、`2B=0`、`1C=0` | 手册 p.21 | 结果处理末尾按手册清零 |
| 4 | 结果后未重新启动 ASR，实际芯片可能只识别一次 | 手册 p.18 主循环 `RunASR` | 每次结果后重发启动序列；`B2` 不空闲则整芯片复位重初始化 |
| 5 | 仅 13 词，且 ID 顺序不同（睡眠=11/普通=12/离家=13） | 同事 `ld3320_ctrl.v` | 按本项目 `command_dictionary.md` 用 19 词、ID=0x01~0x13 |
| 6 | 加词前不检查 `B2=0x21`，无 1ms/5ms/10ms 延时 | 手册 p.15-17 | 加 `B2` 空闲检查（10 次×10ms）与手册延时 |
| 7 | 无初始化超时/重试、无 SPI 超时 | 代码全文 | 初始化 3 次重试；SPI 单事务超时；失败置 `init_error` |
| 8 | 同事 testbench 无统一自检汇总、无回读失败注入 | `tb_ld3320.v` | 另写自检 TB + 可注入模型 |

> 结论：**复用协议序列与寄存器地址，不直接拷贝代码**；最终 RTL 按本项目接口与验证标准重写。

---

## 3. M4 协议冻结（实现值）

| 项 | 实现值 | 依据 |
|---|---|---|
| SPI 模式 | Mode 1：`SCLK` 空闲低；主机上升沿更新 MOSI、下降沿采样 MISO | 手册图 3/图 4 |
| SCLK 频率 | 默认 **1MHz**（50MHz/50），参数 `SCLK_HZ` 可调 | `model_contract.md` §2；手册未给上限，取保守值 |
| 事务 | 24 个 SCLK；CS 全程低；事务间 CS 高 ≥1 个 SCLK | 手册 §二 |
| 写/读命令 | `0x04` / `0x05`，MSB first | 手册 §二 |
| 复位 | RSTB 低 ≥1ms；随后 CS 低 ≥1ms→高；再等 1ms | 手册 p.10-11 |
| 初始化 | 15 条通用 + 9 条 ASR，共 24 条；关键延时按手册 | 手册 p.12-13 |
| 词条数 | **19 条**（≤50） | `command_dictionary.md` §2 |
| 单条长度 | ≤20 字符 | 手册参考代码 |
| 回读校验 | 读 `2B/29/02/BF/B2/BA/C5`，再读 `BF/BA`；两次状态一致且 `C5∈1..19` 才通过 | `handover.md` §6.2；手册 p.21 |
| 失败重试 | 单次结果最多重读 3 次；第 3 次失败 → `voice_abnormal` + 复位芯片 | B1；TC-VOICE-02 |
| 失败计数 | `readback_fail_cnt[1:0]`；成功或复位清零 | `interface.md` §5 |
| 无法识别 | `2B[4]=0` 或 `BA=0` → `unrecog_event` 单周期；不计回读失败 | 手册 p.19-21 |
| 重新监听 | 结果处理完清中断后重发 ASR 启动序列 | 手册 p.18 |
| 初始化失败 | `B2` 连续 10 次≠0x21 或 SPI 超时 → 复位重试 3 次 → `init_error` | 手册 p.15；工程约定 |

### 3.1 词条表（19 条，ID 与命令字典一致）

| ID | 文本 | 拼音串（≤20 字符） |
|---|---|---|
| 0x01 | 打开灯 | `da kai deng` |
| 0x02 | 关闭灯 | `guan bi deng` |
| 0x03 | 灯调亮一点 | `deng liang yi dian` |
| 0x04 | 灯调暗一点 | `deng an yi dian` |
| 0x05 | 打开风扇 | `da kai feng shan` |
| 0x06 | 关闭风扇 | `guan bi feng shan` |
| 0x07 | 风扇加速 | `feng shan jia su` |
| 0x08 | 风扇减速 | `feng shan jian su` |
| 0x09 | 打开插座 | `da kai cha zuo` |
| 0x0A | 关闭插座 | `guan bi cha zuo` |
| 0x0B | 回到普通模式 | `pu tong mo shi` |
| 0x0C | 进入睡眠模式 | `shui mian mo shi` |
| 0x0D | 进入离家模式 | `jin ru li jia mo shi` |
| 0x0E | 静音 | `jing yin` |
| 0x0F | 取消静音 | `qu xiao jing yin` |
| 0x10 | 关闭（未指明对象） | `guan bi` |
| 0x11 | 打开（未指明对象） | `da kai` |
| 0x12 | 确认 | `que ren` |
| 0x13 | 取消 | `qu xiao` |

> 前缀风险：`guan bi`/`da kai`/`qu xiao` 分别是部分长词的前缀，可能影响实物识别率；M4 只冻结表，M7 实测后可只改词表 ROM，不改状态机。数字词条（M9）不在本阶段。

---

## 4. 模块划分与接口

### 4.1 `01_rtl/ld3320_spi.v`（SPI 主机）

```verilog
module ld3320_spi #(
    parameter CLK_HZ  = 50_000_000,
    parameter SCLK_HZ = 1_000_000
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,      // 单周期
    input  wire       rw,         // 0=写 1=读
    input  wire [7:0] addr,
    input  wire [7:0] wdata,
    output reg        busy,
    output reg        done,       // 单周期
    output reg  [7:0] rdata,
    output reg        sclk,
    output reg        cs_n,
    output reg        mosi,
    input  wire       miso
);
```

- Mode 1：`sclk` 空闲低；上升沿更新 MOSI；下降沿采样 MISO。
- 事务固定 24 bit：`{cmd, addr, wdata}` 或 `{cmd, addr, 8'h00}`。
- 事务间 `cs_n=1`，空闲 `sclk=0`；单事务超时（如 100us）置 `done` + 错误标志（由 ctrl 判定）。

### 4.2 `01_rtl/ld3320_ctrl.v`（控制器）

```verilog
module ld3320_ctrl #(
    parameter CLK_HZ       = 50_000_000,
    parameter SCLK_HZ      = 1_000_000,
    parameter DELAY_SCALE  = 1,          // 1=真实 ms；仿真可放大
    parameter RESET_MS     = 1,
    parameter CS_GAP_MS    = 1,
    parameter WORD_NUM     = 19,
    parameter VERIFY_RETRY = 3
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       init_req,          // 单周期；上电自动一次
    input  wire       chip_reset_req,    // 单周期

    output wire       voice_cs_n,
    output wire       voice_sclk,
    output wire       voice_mosi,
    input  wire       voice_miso,
    output reg        voice_rst_n,
    input  wire       voice_int_n,

    output reg  [7:0] voice_cmd_id,
    output reg        voice_event,            // 单周期
    output reg        voice_result_confirmed, // 单周期（T0）
    output reg        unrecog_event,          // 单周期
    output reg  [1:0] readback_fail_cnt,
    output reg        voice_abnormal,         // 单周期（第3次失败）
    output reg        init_done,
    output reg        init_error,
    output reg        busy,
    output reg  [3:0] state
);
```

状态机（建议编码）：

```text
IDLE(0) → RESET(1) → INIT(2) → ADD_WORD(3) → RUN(4) → WAIT_IRQ(5)
→ READ_RESULT(6) → VERIFY(7) → CLEAR(8) → REARM(9) → WAIT_IRQ
异常：INIT 重试 3 次失败 → ERROR(10)；回读 3 次失败 → 复位并重走 RESET
```

- `state` 输出供 testbench/ILA 观测。
- 所有输出寄存化；复位期间 `voice_rst_n=0`、`voice_cs_n=1`、`voice_sclk=0`、`voice_mosi=0`。
- `voice_int_n` 两级同步 + 下降沿检测。
- 内部 ms 延时计数器由 `CLK_HZ/1000` 分频；`DELAY_SCALE` 仅用于仿真缩短，默认 1。

---

## 5. 模型与 testbench

### 5.1 `02_sim/models/model_ld3320.v`

| 项 | 契约 |
|---|---|
| SPI 从机 | Mode 1；下降沿采样 MOSI，上升沿驱动 MISO；24 bit/事务；检查 CS 全程低 |
| 寄存器 | 256×8 寄存器堆；实现 `0x05/0x06/0x08/0x11/0x17/0x19/0x1B/0x1C/0x1D/0x1E/0x29/0x2B/0x37/0x38/0x3A/0x3C/0x3E/0x40/0x42/0x44/0x46/0x6F/0x89/0xB2/0xB9/0xBA/0xBD/0xBF/0xC1/0xC3/0xC5/0xCB/0xCD/0xCF` |
| 初始化 | `0x17=0x35` 清状态、`B2=0x21`；`0x17=0x48` 置 DSP 活跃 |
| 词条 | 记录 `C1`、`FIFO_EXT` 字符串、`B9` 长度、`37=0x04` 提交；统计 `word_count`/`last_word_id`；>50 条置错误 |
| 识别 | `37=0x06` 后按注入延时拉低 `irq_n`；`2B[4]`、`BF=0x35`、`B2=0x21`、`BA=N`、`C5=ID` |
| 回读 | 支持“第二次读 BF/BA 返回不同值”注入；支持 C5 非法 ID 注入 |
| 异常注入 | `inject_unrecog`（BA=0）、`inject_status_mismatch`（次数可配）、`inject_illegal_id`、`inject_no_irq`、`inject_spi_dead`、`inject_reset_stuck` |
| 观测 | `word_count`、`last_word_id`、`reset_count`、`trans_count`、`protocol_error` |
| 检查 | SCLK 空闲低、每事务 24 拍、命令仅 0x04/0x05、CS 全程低；违反置 `protocol_error` |

### 5.2 `02_sim/tb/tb_ld3320_ctrl.v`（自检）

| 组 | 用例 | 检查点 |
|---|---|---|
| T1 复位 | 上电/`chip_reset_req` | RSTB 低脉冲宽度、CS 低→高、复位后 `init_done` |
| T2 初始化 | 24 条写序列 | 地址/数据/顺序逐条比对；关键延时计数 |
| T3 词条 | 19 条 | `C1=1..19`、拼音串、`B9` 长度、`B2=FF`、`37=04`；每条 ≤20 字符 |
| T4 启动 | ASR 启动序列 | 10 条写序列、`B2` 空闲检查、`init_done` |
| T5 有效结果 | ID=5 | `voice_event`+`voice_result_confirmed` 单周期、ID 正确、`fail_cnt=0` |
| T6 回读失败 1 次 | 注入第二次状态不一致 | 自动重读后成功；无 `voice_abnormal`；`fail_cnt` 清零 |
| T7 回读失败 2 次 | 连续两次不一致 | 第三次成功；无异常 |
| T8 回读失败 3 次 | 连续三次不一致 | `voice_abnormal` 脉冲、`reset_count+1`、重新初始化、`fail_cnt=0` |
| T9 复位恢复 | T8 后注入有效结果 | 可正常识别 |
| T10 无法识别 | BA=0 / `2B[4]=0` | `unrecog_event` 单周期；无 `voice_event` |
| T11 非法 ID | C5=0x00/0x14 | 按回读失败处理；3 次后复位 |
| T12 初始化失败 | `inject_spi_dead`/`inject_reset_stuck` | 重试 3 次后 `init_error=1`、`busy=0`、不死锁 |
| T13 复位请求 | WAIT_IRQ 时 `chip_reset_req` | 复位并重新初始化；`reset_count+1` |
| T14 重新监听 | 一次结果后再注入结果 | 第二次仍可识别（验证 REARM） |
| T15 SPI 时序 | 默认 1MHz 实例 | SCLK 周期 1000ns±5%；空闲低；24 拍/事务；CS 全程低 |
| T16 协议监控 | 全流程 | `protocol_error=0`；事务总数与预期一致 |

- 每个 testbench 末尾输出 `SELFCHECK: PASS/FAIL, checks=N, fails=M`；失败保留日志。
- 全局超时；超时判 FAIL。
- 仿真通过 `DELAY_SCALE` 缩短 ms 延时，但 T2 同时断言延时计数等于参数换算值。

---

## 6. 交付物

| 文件 | 作用 |
|---|---|
| `01_rtl/ld3320_spi.v` | SPI Mode 1 主机 |
| `01_rtl/ld3320_ctrl.v` | 复位/初始化/写词/启动/结果/回读/重试/复位 |
| `02_sim/models/model_ld3320.v` | LD3320 行为模型（可注入） |
| `02_sim/tb/tb_ld3320_ctrl.v` | 自检 testbench |
| `99_script/run_sim_m4.tcl` | M4 全量回归（M1 3 + M3 7 + M4 1） |
| `00_doc/manifest_M4.md` | 阶段清单 |
| `00_doc/interface.md` §11 | M4 接口补充 |
| `00_doc/model_contract.md` §2 | 回写“已实现” |
| `00_doc/requirements_traceability.md` B1 | 状态更新为 E1 |
| `00_doc/risk_register.md` | R02/R24/R32/R15 更新 |
| `00_doc/handover.md` | 状态与 §8 更新 |
| `06_evidence/M4_r01/` | `result.md`、`environment.txt`、`metrics.csv`、`sim/*.log` |

---

## 7. 测试与验收门槛

### 7.1 回归命令

```powershell
vivado -mode batch -notrace -source "99_script\run_sim_m4.tcl" -log "05_out\m4_sim_console.log" -nojournal
```

预期：`SIM_SUMMARY: total=11 pass=11 fail=0`（M1 3 + M3 7 + M4 1）。

### 7.2 四关验收（与 M3 相同）

| 关 | 内容 | 通过条件 |
|---|---|---|
| G1 范围与边界 | 是否越界 M5/M7；是否改 M1 基线 | 无越界、无新 bit/ltx |
| G2 证据完整性 | 日志、environment、metrics、result | 全部落盘；自检 PASS |
| G3 独立复跑 | 干净副本复跑 + 哈希 | 结果一致；哈希一致 |
| G4 内容抽查 | 初始化序列、19 词、回读 1/2/3 次、复位恢复 | 逐项与计划一致 |

四关全过 → 提交 `manifest_M4.md` 待用户验收；任一不过 → 开 M4 r02 并保留 r01 失败记录。

---

## 8. 风险与限制（M4 阶段）

| 编号 | 风险/限制 | 处理 |
|---|---|---|
| M4-L1 | 手册未明确 `C5` 读后是否清零 | 默认采用“BF/BA 状态重读”校验；M7 实测后可切 C5 双读 |
| M4-L2 | 拼音前缀混淆（打开/打开灯、关闭/关闭灯、取消/取消静音） | M7 识别率实测；只改词表 ROM，不改状态机 |
| M4-L3 | 实物 SPI 时序/IRQ 电平/复位宽度未验证 | M7 单模块 E3；M4 只到 E1 |
| M4-L4 | 手工复位后需重新写词 | 复位流程固定为“复位→24 条初始化→19 词→启动” |
| M4-L5 | M4 未综合，资源/时序未知 | M5/M6 构建门槛 |
| M4-L6 | `DELAY_SCALE` 为仿真参数，默认 1 | 综合默认值即真实 ms；TB 断言换算值 |
| M4-L7 | 语音识别率/噪声未测 | M7/M10 统计；不达标评估备选方案 |
| M4-L8 | 继电器/插座仍未实现 | 保留词条 ID，执行器 M5/M8 |

> `PENDING_HW` 项不得写成通过；M4 结论只写 E1。

---

## 9. 需要用户确认

1. **M4 计划是否批准**（批准后开始写 RTL）。
2. 19 词表是否按本计划冻结（尤其 0x10/0x11 用 `guan bi`/`da kai`，0x12/0x13 用 `que ren`/`qu xiao`）。
3. 是否同意“同事代码仅作参考、按本项目接口重写”，而不是直接拷贝。

> 批准后执行顺序：SPI 主机 → 控制器 → 模型 → TB → 回归 → 证据 → manifest；每步自检，阶段末提交验收。
