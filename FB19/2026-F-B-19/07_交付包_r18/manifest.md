# r18 冻结版说明（基于 r17.18）

| 项 | 值 |
|---|---|
| 版本 | **r18（冻结）** |
| 基线 | r17.18（RTC 定时任务/系统时间两页改版，`713e25a`） |
| 冻结日期 | 2026-12-15 16:45 |
| Git | 分支 `r18`，功能提交 `601d4dc`（worktree：`output/r17_19_fan_duty`） |
| Build ID | **B20261215_163717**（2026-12-15 16:37） |
| 时序 | WNS **+4.952785 ns** / WHS **+0.058958 ns** |
| DRC | 0 Error / 43 Warning（与 r17.18 相同） |
| 资源 | LUT 8310 / FF 7348 / BRAM 19.5（r17.18：8311 / 7348 / 19.5） |
| 词表 | 28 条，**WORDSET_CRC = 0xDB54**（与 r17.18 相同，未变） |
| ESP 固件 | 沿用 r17.15（`esp/wp1_voice_baseline.bin` 0xC0AB0，未重新构建） |
| QSPI 固化 | 2026-12-15 16:44 `FLASH_RESULT: PASS`（B20261215_163717，mt25ql128 16MB，擦除→写入→校验）；固化后已用 JTAG 15 MHz 重新加载同一 bit |

## 1. 相对 r17.18 修改

1. **风扇 PWM 两档占空比降噪调优（`fan_ctrl.v`）**
   - 低速档：50%（1000）→ **15%（300）**；高速档：80%（1600）→ **45%（900）**。
   - PWM 频率保持 25 kHz（周期 2000 拍），100 ms 软启动（每 1 ms +1%，高速 45 ms 到位）、降档/停止立即生效、停止安全态（PWM=0、AIN1=AIN2=0）均不变。
   - 调参过程：低速 5% 上板无法起转 → 10% 未采用 → **15% 起转正常**；高速 45% 噪音较 80% 明显降低，低速/高速档位差异可辨。
2. **仿真（`tb_fan_ctrl.v`）**
   - 期望值同步：2 ms 约 2%（40）、20 ms 约 20%（400）、45 ms 到高速 45%（900）、切低速 15%（300）、停止 0；PWM 周期 2000 拍（25 kHz）不变。注释同步清理。
3. **文档同步**
   - `00_doc/command_dictionary.md`：风扇 `fan_level` 更新为 0=停、1=低速（15%）、2=高速（45%）。
   - `00_doc/interface.md` §10.3：`fan_ctrl` 更新为 PWM 周期 2000（25 kHz）、档位 0/15%/45%（同步修正旧文案的 20 kHz / 50% / 100%）。

## 2. 验证

- 构建：`B20261215_163717`，WNS +4.953 ns / WHS +0.059 ns；DRC 0 Error / 43 Warning；LUT 8310，FF 7348，BRAM 19.5 不变。
- 仿真：`tb_fan_ctrl` **SELFCHECK: PASS checks=9 errors=0**（40 → 400 → 900 → 300 → 0，周期 2000 拍 / 25 kHz）。
- 上板（2026-12-15 用户实测）：低速 15% 正常起转，高速 45% 噪音效果可接受。
- 烧录：JTAG 15 MHz 下载 PASS；QSPI 固化 `FLASH_RESULT: PASS`；固化后 JTAG 15 MHz 重载同一 bit PASS。

## 3. 已知限制 / 风险

1. `tb_m8_p3` FAIL[2] / `tb_system_core` 既有失败未修复（与本版无关，继承 r17.18）。
2. 词表 CRC `0xDB54` 与 r17.15~r17.18 相同：ESP 固件沿用 r17.15，已烧录 r17.15~r17.18 固件者无需重烧。
3. 低速 15% 起转依赖当前电机与供电，更换电机/供电后需重新确认起转余量。

## 4. 烧录

1. FPGA：JTAG 下载本目录 `top.bit` + `top.ltx`（15 MHz JTAG 已验证）；或 QSPI 固化（`99_script/hw_program_flash.tcl`，本版已固化）。
2. ESP：沿用 r17.15 `esp/` 四件套（未重新构建），COM10 @ 921600（烧录可回退）；烧录前断开 ESP RXD 与 FPGA。
3. 配对校验：两端同版本，词表 CRC 0xDB54。

## 5. 配对校验（SHA256）

| 端 | 文件 | SHA256 |
|---|---|---|
| FPGA | `top.bit` | `64e3c4e1c980b60af1f384ab1994a2ab17c58e473c021dfb8dd21ef342e4d97a` |
| FPGA | `top.ltx` | `4eaa15188c6d3bd3baf195d7bbfeaeee595f92c54c6a3444c7f1a8691f923ced` |
| ESP | `esp/wp1_voice_baseline.bin` | `15ef518b655a3be41ec81aa9e110a633342bb385bbfa38e42a3ad6b4ec105991` |
| ESP | `esp/bootloader.bin` | `59027cd9cfc2056956f7941b027aaeaa9bedfc90e6358c09d8ed58c65ac75d1e` |
| ESP | `esp/partition-table.bin` | `b3af0150c50d3b5b14dd2b8508506715553843f60289391fa830fc2b9503ca90` |
| ESP | `esp/srmodels.bin` | `d22a1e06114f9115c2355e9835603bcda59ab46231de39f0f900062187a59e73` |

完整清单见 `SHA256SUMS.txt`。
