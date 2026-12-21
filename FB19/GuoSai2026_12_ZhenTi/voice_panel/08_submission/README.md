# 比赛提交资料包（FPGA 设计与应用模块）

> 依据：`refs/作品提交指引_BRICS2026-ST-153.pdf`（2026-12-15）。
> 本目录随 `r17.15` 分支入库：**git clone 即同时拿到可直烧固件与参赛提交素材**。
>
> **注意**：本仓库当前只上传 `r18.6_frozen/`，未上传 `r17.15_frozen/`，也未建立 `r17.15` 分支。下文第 3 节的 clone 命令与路径需按 [`../07_delivery/r18.6_frozen/`](../07_delivery/r18.6_frozen/) 调整。

## 1. 指引要求 → 本仓库对应物

指引「三、各模块所需提交的答辩资料明细 → FPGA设计与应用模块」：

| 指引要求 | 仓库内路径 | 状态 |
|---|---|---|
| 1. 答辩 PPT（使用组委会 PPT 模板） | `08_submission/答辩PPT/答辩演示稿_v80.pptx`（参考模板：同目录 `组委会答辩模板.pptx`） | ✅ 已放（最终版以答辩当天版本为准） |
| 2. 项目设计资料压缩包（标准 ZIP/TAR）：① 全套赛题设计说明书 | `08_submission/设计说明书_r17.15.md`（及 `.docx`，如有） | ✅ 已编写 |
| ② 项目功能完成情况演示视频 | `08_submission/演示视频/`（放入 `.mp4` 后脚本自动收入） | ⚠️ **待录制** |
| ③ 全套 RTL 代码及仿真脚本、约束文件 | `01_rtl/`、`02_sim/`、`03_constr/top.xdc` | ✅ 入库 |
| 打包工具 | `99_script/make_submission_pack.py` → `08_submission/dist/r17.15_项目设计资料.zip` | ✅ |

其他要点（指引原文）：
- 提交时间 2026-12-15 09:00–15 23:50，截止后系统锁定；
- 只能由各参赛队**队长**提交，队员无需提交；
- 只交最终版；上传多份导致不一致时以系统导出为准；**提交后不可修改**；
- 上传支持格式：ZIP、MP4、DOC、DOCX、PPT、PPTX、XLS、XLSX、JPEG、JPG、PNG，单文件 ≤ 2GB；
- 压缩**必须使用标准 Zip 或 TAR**；若担心 PPT 乱码可转图片贴回 PPT。

## 2. 打包命令

```bash
cd GuoSai2026_12_ZhenTi/voice_panel
python 99_script/make_submission_pack.py
# 产物：08_submission/dist/r17.15_项目设计资料.zip
```

要补视频：把 `*.mp4` 放进 `08_submission/演示视频/` 再执行；没有视频时脚本会继续打包并给出警告（提交前务必补上）。

## 3. 代码改废后的恢复与直烧（从 GitHub 拉取）

```bash
git clone --depth 1 --branch r17.15 https://github.com/yufengxinshui/2026-FPGA-Offline-Voice-Panel.git
cd FPGA/GuoSai2026_12_ZhenTi/voice_panel/07_delivery/r17.15_frozen
sha256sum -c SHA256SUMS.txt        # 13/13 OK
```

| 端 | 文件 | 操作 |
|---|---|---|
| FPGA | `top.bit` + `top.ltx` | Vivado Hardware Manager → Auto Connect → Program Device（或 `99_script/hw_program_bit.tcl`）；QSPI 已固化，断电重上电也自动加载本版本 |
| ESP32-S3 | `esp/{bootloader,partition-table,wp1_voice_baseline,srmodels}.bin` | **先断开 ESP RXD ↔ FPGA**；`esptool --chip esp32s3 -p COM10 -b 921600 write_flash --flash_mode dio --flash_freq 80m --flash_size 16MB 0x0 esp/bootloader.bin 0x8000 esp/partition-table.bin 0x10000 esp/wp1_voice_baseline.bin 0x210000 esp/srmodels.bin`；失败回退 460800 / 115200 |

恢复后日志应为 `INIT_BEGIN count=28 crc=0xDB54` → `COMMIT ok active=28 crc=0xDB54`。
两端必须同版本成对烧录（跨端协议 + 词表 CRC 耦合）；接线：`esp_uart_tx=M13 / esp_uart_rx=R17 / esp_en=M16`（见 `00_doc/interface.md`、`GuoSai2026_12_ZhenTi/语音模块接线.md`）。

## 4. 目录说明

```
08_submission/
├── README.md                 # 本文件：清单对照 + 打包 + 恢复烧录
├── 设计说明书_r17.15.md      # 全套赛题设计说明书（Markdown 原稿）
├── 设计说明书_r17.15.docx    # 同名 Word 版（如有）
├── 答辩PPT/
│   ├── 答辩演示稿_v80.pptx
│   └── 组委会答辩模板.pptx
├── 演示视频/                 # 待放入 *.mp4
├── refs/作品提交指引_BRICS2026-ST-153.pdf
└── dist/                     # 打包产物（不入库）
```
