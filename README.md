# 2026 FPGA 离线语音操纵面板

本仓库收录 2026 年 FPGA 赛道「离线语音交互式设备控制系统」的两套**独立实现**。两者功能目标相近（离线语音 + 手动双通道控制灯、风扇、插座，支持场景模式与 RTC 定时），但**代码完全不同**，请勿混用。

| | FB19（主代码） | FB20（副代码） |
| --- | --- | --- |
| 定位 | **主代码**，含完整文档与冻结交付包 | **副代码**，独立实现，无历史交付版本 |
| 目录 | [`FB19/`](FB19/) | [`FB20/`](FB20/) |
| 详细说明 | [`FB19/README.md`](FB19/README.md) | [`FB20/README.md`](FB20/README.md) |
| 硬件语言 | Verilog-2001（`.v`） | SystemVerilog（`.sv` / `.svh`） |
| 语音方案 | ESP32-S3-Korvo-2（乐鑫 ESP-SR 离线语音），UART 帧协议 | LD3320 语音芯片（SPI 寄存器事务），可选 ASR-PRO 后端 |
| 显示 | SSD1309 128×64 OLED | SSD1309 128×64 OLED（同一套逻辑可切 ST7920） |
| 器件 | `xc7a35tfgg484-2`（正点原子 ATK-DF7A35） | `xc7a35tfgg484-2`（达芬奇 DaVinci Lite 1V0） |
| 工具链 | Vivado 2020.2 | Vivado 2023.1 |
| 规模 | 44 个 Verilog 模块 + 27 个 testbench | 44 个 `.sv` 模块 + 19 个 `.svh` 头文件 + 52 个 testbench |
| 版本管理 | 有完整版本历史，最新冻结版 **r18.6** | 无版本历史，单一快照 |
| 文档 | 完整（设计说明书、交接手册、命令字典、接口时序） | 仅设计说明书与仿真脚本 |

## 目录结构

```text
.
├── FB19/                              主代码（完整文档 + 冻结交付包）
│   ├── README.md                      ← FB19 完整说明（先看这个）
│   ├── 2026-F-B-19/                   竞赛提交材料归档（8 个编号目录）
│   ├── GuoSai2026_12_ZhenTi/          工程工作目录
│   │   └── voice_panel/               RTL、仿真、约束、交付包、提交材料
│   └── docs/readme/                   README 配图
└── FB20/                              副代码（独立实现）
    ├── README.md                      ← FB20 说明
    ├── 01_完整工程/fpga/              rtl / sim / tests / tools / constraints
    ├── 02_设计说明书/
    ├── 03_仿真脚本/
    └── 04_项目功能演示视频/
```

## 上传范围说明

为控制仓库体积，以下内容**未上传**：

- **FB19 历史交付版本**：`07_delivery/` 下除最新冻结版 `r18.6_frozen/` 外的 26 个历史版本（`r16` ~ `r18.5_frozen`）。版本变更记录仍保留在 `07_delivery/README.md`。
- **FB19 过程证据**：`06_evidence/` 整个目录（112 MB 截图与全部构建日志）。
- **各类日志文件**：`*.log`。

## 关于历史 Release 资产

FB19 的文档中保留了指向本仓库的 Release / tag 链接（如 `r18.6` 烧录包、`submission-2026-F-B-19` 演示视频）。**这些资产尚未上传到本仓库**，相关链接暂时无法访问，后续通过 GitHub Release 补传。

## 大文件

演示视频、答辩 PPT、设计说明书 PDF/DOCX 均已压缩后**直接入库**（未使用 Git LFS），普通 `git clone` 即可完整获取，无需安装 `git-lfs`：

```bash
git clone https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel.git
```

压缩处理：

| 文件 | 原始 | 压缩后 | 方式 |
| --- | --- | --- | --- |
| `FB20/2026-F-B-20.pptx` | 109.5 MB | 38.7 MB | 27 张 4K 截图（3840×2160）降为 1080p 并量化调色板 |
| `FB20/04_项目功能演示视频/2026-F-B-20.mp4` | 130.3 MB | 见下 | H.264 重新编码，码率 1285 → 780 kb/s |

未压缩的原件备份在本地 `D:\rm\github\2026-12 FPGA_originals_backup\`。
