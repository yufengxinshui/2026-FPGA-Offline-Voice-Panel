# FPGA 项目文件框架笔记

> 环境：Vivado 2020.2 / Artix-7 `xc7a35tfgg484-2`（正点原子达芬奇）
> 原则：**源码与工程分离**。手写的进版本库，工具生成的随时可删可重建。

---

## 1. 目录骨架

```
项目名/
├── 00_doc/                 设计文档（框图、接口约定、引脚表）
│   ├── pinmap.md           引脚分配表（与 xdc 一一对应）
│   └── interface.md        顶层端口定义与时序约定
├── 01_rtl/                 设计源码，只放可综合代码
│   ├── top.v               顶层
│   ├── <module>.v          子模块，一文件一模块
│   └── ip/                 .xci / .coe / .bd
├── 02_sim/
│   ├── tb/                 tb_<module>.v，不可综合
│   └── wave/               波形配置 .wcfg
├── 03_constr/
│   └── top.xdc             管脚 + 时钟 + 时序例外
├── 04_prj/                 Vivado 工程（生成物，不入库）
├── 05_out/                 .bit / .bin / .mcs / .ltx（交付物）
└── 99_script/
    └── build.tcl           一条命令重建工程并出比特流
```

与官方例程的对应：`01_rtl` ≈ `rtl/`，`02_sim` ≈ `sim/`，`04_prj` ≈ `prj/`，`00_doc` ≈ `doc/`。

---

## 2. 文件清单

### 必需（缺一个都算项目不完整）

| 文件 | 作用 | 缺失后果 |
|---|---|---|
| `01_rtl/*.v` | 设计源码 | 无法综合 |
| `03_constr/*.xdc` | 管脚 + 时钟约束 | 能生成 bit，但上板不亮或随机出错 |
| `02_sim/tb/*.v` | 测试平台 | 只能上板试错，调试成本翻倍 |
| `99_script/build.tcl` | 重建脚本 | 换机器/换版本工程打不开 |
| `00_doc/pinmap.md` | 引脚分配表 | 改板或交接时对不上硬件 |
| `00_doc/interface.md` | 顶层端口与时序约定 | 多人协作时端口对不上 |

### 可选但最常忘

| 文件 | 何时需要 |
|---|---|
| `.xci` | 用了 IP 核（PLL/RAM/FIFO）。**必须跟源码走**，否则 IP 丢失 |
| `.coe` | BRAM / ROM 有初值 |
| `.bd` | 用了 Block Design |
| `.ltx` | 用 ILA 抓波形，**必须与 .bit 同批次**，换 bit 即失效 |
| `.bin` / `.mcs` | 要烧 QSPI Flash 掉电保存（.bit 只活在断电前） |

---

## 3. 命名与代码约定

- 文件名 = 顶层模块名，全小写 + 下划线。Vivado 按文件名排综合顺序，不一致会出怪问题。
- 时钟统一 `sys_clk`，复位统一 `sys_rst_n`（**低有效**，与开发板按键一致）。
- 参数、宏全大写（`DATA_WIDTH`）；跨时钟域已同步的信号加 `_sync` 后缀。
- 一个文件一个模块，禁止多模块塞一个 `.v`。
- 组合逻辑用 `assign`，时序逻辑用 `always @(posedge clk)`，不混写。

---

## 4. 版本库规则

**入库**：`01_rtl/` `02_sim/tb/` `03_constr/` `99_script/` `00_doc/` `*.xci` `*.coe` `*.bd` `*.xpr`

**不入库**（`.gitignore`）：

```gitignore
04_prj/
05_out/*.bit
.Xil/
*.jou
*.log
*.dcp
*.rpt
*.rpx
*.wdb
*.wlf
*.str
*.cache/
*.runs/
*.hw/
*.sim/
*.ip_user_files/
```

`.xpr` 是纯文本、体积小，可入库；但它记录绝对路径，跨机器直接用会失效——以 `build.tcl` 重建为准。

---

## 5. 检查清单

### 开工前

- [ ] 器件型号与板卡一致：`xc7a35tfgg484-2`
- [ ] 顶层端口与 `pinmap.md` 逐条核对过
- [ ] xdc 里写了 `create_clock`，不是只写 `PACKAGE_PIN`
- [ ] 所有输入时钟都约束了（PLL 输出会自动派生）
- [ ] 源码目录不在 `04_prj` 里面

### 提交 / 交接前

- [ ] 空目录下跑 `build.tcl` 能重建并生成 bit
- [ ] `report_timing_summary` 的 **WNS ≥ 0**，且实际看过关键路径
- [ ] 资源利用率 < 80%（LUT / FF / BRAM / DSP 都要看）
- [ ] `.bit` 与 `.ltx` 同一批次
- [ ] 工程内无绝对路径
- [ ] 引脚表与实际接线一致

---

## 6. 一条命令建骨架

```bash
cd /d/项目目录
mkdir -p 项目名/{00_doc,01_rtl/ip,02_sim/tb,02_sim/wave,03_constr,05_out,99_script}
touch 项目名/00_doc/{pinmap.md,interface.md} 项目名/03_constr/top.xdc
```

`build.tcl` 最小可用版本（改三处路径即可）：

```tcl
set root [file normalize [file join [file dirname [info script]] ..]]
create_project prj "$root/04_prj" -part xc7a35tfgg484-2 -force
add_files -norecurse [glob "$root/01_rtl/*.v"]
add_files -fileset constrs_1 -norecurse "$root/03_constr/top.xdc"
set_property top top [current_fileset]
launch_runs synth_1 -jobs 8
wait_on_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
open_run impl_1
report_timing_summary -file "$root/05_out/timing.rpt" -warn_on_violation
report_utilization   -file "$root/05_out/util.rpt"
```

> 只有在 `impl_1` 状态为 `write_bitstream Complete` 且 WNS ≥ 0 时，才算真正成功。
