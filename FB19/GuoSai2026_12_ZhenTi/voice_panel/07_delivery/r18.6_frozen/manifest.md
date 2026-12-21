# r18.6 冻结版说明（基于 r18.5）

| 项 | 值 |
|---|---|
| 版本 | **r18.6（冻结）** |
| 基线 | r18.5（风扇低速档 20%，`f187375`） |
| 冻结日期 | 2026-12-18 |
| Git | 分支 `r18`，冻结 tag `r18.6`（worktree：`output/r17_19_fan_duty`） |
| Build ID | **B20261218_232234**（2026-12-18 23:22） |
| 时序 | WNS **+6.035378 ns** / WHS **+0.055958 ns** |
| DRC | 0 Error / 43 Warning |
| 资源 | 沿用 r18 结构（仅 fan_ctrl 常数改动） |
| 词表 | 28 条，**WORDSET_CRC = 0xDB54**（未变） |
| ESP 固件 | 沿用 r18.4（`esp/wp1_voice_baseline.bin` 0xC10D0，790736 B，未重新构建） |
| 上板验证 | 低速档 25% 提升启动稳定性；JTAG 下载 PASS；QSPI 固化 `FLASH_RESULT: PASS`（B20261218_232234，mt25ql128 16MB，擦除→写入→校验） |

## 1. 相对 r18.5 修改

1. **风扇低速档占空比提高（`fan_ctrl.v`）**：`DUTY_1` 由 20%（400）调整为 **25%（500）**，解决低速档偶发不起转（只晃动一下）；高速档 45%（900）、PWM 25 kHz（周期 2000）、100 ms 软启动、停止安全态均不变。
2. **仿真期望同步（`tb_fan_ctrl.v`）**：低速档检查值 400→500（25%），注释同步。
3. **文档同步**：`00_doc/command_dictionary.md`、`00_doc/interface.md` 风扇低速档更新为 25%。
4. **ESP 侧无改动**：沿用 r18.4 固件（0xC10D0，790736 B）。

## 2. 验证

- 构建：`B20261218_232234`，WNS +6.035378 ns / WHS +0.055958 ns，DRC 0 Error / 43 Warning。
- 烧录：JTAG 下载新 bit PASS（`PROGRAM_DONE`）；QSPI 固化 `FLASH_RESULT: PASS`（mt25ql128-spi-x1_x2_x4，16MB）。
- 上板（2026-12-18 用户实测）：低速档 25% 启动稳定性测试。

## 3. 已知限制 / 风险

1. 低速 25% 起转依赖当前电机与供电，更换电机/供电后需重新确认起转余量。
2. ESP 固件沿用 r18.4，未重新构建；与 r18 系列 FPGA bit 配对，词表 CRC `0xDB54` 未变。
3. 外壳遮挡与指令模式长词漏识别问题未在本版处理。

## 4. 烧录

1. FPGA：JTAG 下载本目录 `top.bit` + `top.ltx`（已验证）；或使用 QSPI 固化（本版已执行，`FLASH_RESULT: PASS`）。固化过程会先载入 SPI 编程桥 bit，完成后建议断电重启验证自动加载。
2. ESP：沿用 r18.4 `esp/` 四件套与 `flash_args.txt`（未重新构建），COM @115200 烧录，烧录前断开 ESP RXD 与 FPGA。
3. 上电顺序：FPGA 核心板 → 扩展板 → ESP32；断电反序。

## 5. 配对校验（SHA256）

| 端 | 文件 | SHA256 |
|---|---|---|
| FPGA | `top.bit` | `0e9e62e33708d7877bc71894ce082848dbd9e16d2922e3e0e5f974af814620f2` |
| FPGA | `top.ltx` | `4eaa15188c6d3bd3baf195d7bbfeaeee595f92c54c6a3444c7f1a8691f923ced` |
| ESP | `esp/wp1_voice_baseline.bin` | `f66bd5b87327b15cb88bc3915caee2156650b2d10dfc995e39083b9831fd0896` |
| ESP | `esp/bootloader.bin` | `59027cd9cfc2056956f7941b027aaeaa9bedfc90e6358c09d8ed58c65ac75d1e` |
| ESP | `esp/partition-table.bin` | `b3af0150c50d3b5b14dd2b8508506715553843f60289391fa830fc2b9503ca90` |
| ESP | `esp/srmodels.bin` | `d22a1e06114f9115c2355e9835603bcda59ab46231de39f0f900062187a59e73` |

完整清单见 `SHA256SUMS.txt`。
