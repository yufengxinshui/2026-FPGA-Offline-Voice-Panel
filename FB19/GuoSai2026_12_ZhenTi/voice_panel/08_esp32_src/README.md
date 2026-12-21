# wp1_voice_baseline（r18.4 ESP32-S3 源码）

- 板型：ESP32-S3-Korvo-2 V3.0
- ESP-IDF：v5.5.1
- 组件：espressif/esp-sr ~2.4.7、espressif/led_strip ^3.0.0
- 识别：MultiNet7 中文动态命令词，词表由 FPGA 下发（28 条，`WORDSET_CRC=0xDB54`）
- 唤醒：MultiNet 命令词 0x14「晓歌你好」；WakeNet 未启用
- 本版变更（r18.4）：在 r18.3 基础上降噪指令模式新增后置数字增益 1.1x（wake_en=0 且 mode=1）；降噪唤醒等待态窗关时活动词表切为 0x14 + 2 变体（`xiao ge nin hao`、`xiao ge ni hao a`），命中 0x14 或开窗即恢复 28 词全表；降噪唤醒等待态后置数字增益 1.2x，开窗回 1.0x（灵敏 2.0x 不变）；0x14 命中乐观开窗，800ms 未确认自动回退；不改 `s_active_count/s_active_crc`

## 构建

```powershell
idf.py set-target esp32s3
idf.py build
```

`main/` 包含 `main.c`、`voice_proto.c`、`voice_proto.h`。`srmodels.bin` 是本版配套模型分区文件，可直接使用；词表由 FPGA 下发，跨端需保持 `WORDSET_CRC=0xDB54` 一致。

## 烧录

优先使用 `07_delivery/r18.4_frozen/esp/` 的同批次四件套和 `flash_args.txt`；使用 115200 波特率，烧录前必须断开 ESP RXD 与 FPGA 的连接，烧录完成后按核心板 → 扩展板 → ESP 的顺序上电。
