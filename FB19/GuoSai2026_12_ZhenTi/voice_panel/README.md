# FPGA 国赛 26-12：离线语音交互式设备控制面板

## 环境

- Windows + Vivado 2020.2
- 器件 `xc7a35tfgg484-2`
- 开发板 ATK-DF7A35

## 快速开始

### 直接烧录

1. 进入 `GuoSai2026_12_ZhenTi/voice_panel/07_delivery/`，选最新版本（当前 **r18.6 冻结版**，Build B20261218_232234，见 `r18.6_frozen/manifest.md`；r18.5 保留在 `r18.5_frozen/`）
2. Vivado Hardware Manager → Auto Connect → Program Device
3. 选择该版本的 `top.bit` 与 `top.ltx`
4. ESP32-S3 侧烧录同版本 `esp/` 下的固件四件套，按 `esp/flash_args.txt` 偏移执行；**烧录前必须断开 ESP 的 RXD 与 FPGA 的连接**

烧录步骤与硬件前提见对应目录的 `manifest.md`；最新 Release 下载见 [07_delivery/README.md](GuoSai2026_12_ZhenTi/voice_panel/07_delivery/README.md)。

> FPGA 与 ESP 两端必须同版本烧录：跨端 UART 帧协议、词表 CRC（r17.15~r18.6 为 `0xDB54`，r17.13~r17.14 为 `0x694C`，r17.10~r17.12 为 `0x2A25`，r17.7 为 `0x09BE`，r17.3~r17.5 为 `0x2AD5`）、唤醒窗口代次强耦合，禁止混烧。
> r18.6（当前冻结版）变更：风扇低速档占空比 20%→25%（提升低速启动稳定性）；高速 45%、25kHz、100ms 软启动不变；ESP 沿用 r18.4；Build B20261218_232234，已 QSPI 固化。推荐使用 `07_delivery/r18.6_frozen/`。

### 从源码重建

在 `GuoSai2026_12_ZhenTi/voice_panel/` 下执行：

```powershell
vivado -mode batch -notrace -source 99_script/build.tcl
```

不提供 `.xpr`。在 Vivado GUI 中编辑前，先执行上述命令生成 `04_prj` 工程。

## 目录

| 目录 | 内容 |
|---|---|
| `00_doc/` | 方案、接口、引脚、计划、交接文档 |
| `01_rtl/` | Verilog 源码与 IP `.xci` |
| `02_sim/` | testbench 与行为模型 |
| `03_constr/` | 约束文件 |
| `06_evidence/` | 阶段证据与报告 |
| `07_delivery/` | 发布包（bit/ltx/报告 + `esp/` 固件四件套） |
| `08_esp32_src/` | r17.7 起的 ESP32-S3 完整源码（与同版本 ESP 固件配套） |

| `99_script/` | 构建、仿真、烧录脚本 |

## 文档入口

- 赛题：[赛题26-12.md](GuoSai2026_12_ZhenTi/赛题26-12.md)
- 引脚与接口：[引脚划分与外设接口表.md](GuoSai2026_12_ZhenTi/引脚划分与外设接口表.md)
- 交接手册：[handover.md](GuoSai2026_12_ZhenTi/voice_panel/00_doc/handover.md)
- 发布规范：[代码上传与发布规范.md](GuoSai2026_12_ZhenTi/代码上传与发布规范.md)
- 最新发布：[07_delivery/README.md](GuoSai2026_12_ZhenTi/voice_panel/07_delivery/README.md)
