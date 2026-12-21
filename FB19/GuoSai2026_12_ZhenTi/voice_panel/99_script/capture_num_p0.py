#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
r17.14 数字词 p0 标定采集脚本（只旁听，不发任何数据）
--------------------------------------------------
用途：采集 0x31 一号 / 0x32 二号 / 0x33 三号 / 0x34 四号 的真实识别概率 p0。
原理：WP5_PROB 日志在 ESP 门控之前打印，因此不需要进确认页、不需要开数字词窗口，
      任意界面念词即可采到 p0。

用法（默认 COM10 / 115200 / 每词 3 次）：
    python 99_script/capture_num_p0.py
    python 99_script/capture_num_p0.py --port COM3 --per-word 3
    念完 Ctrl+C 也可提前出结果。

输出：控制台实时进度 + 结束时每个词的 p0 列表 / min / median / max；
      原始日志落盘 06_evidence/r17.14_test/num_p0_<时间>.txt
"""
import argparse
import os
import re
import statistics
import sys
import time

try:
    import serial
except ImportError:
    print("[ERR] 缺少 pyserial，先执行: pip install pyserial")
    sys.exit(2)

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

WORDS = {
    0x10: "关闭", 0x11: "打开", 0x12: "确认执行", 0x13: "取消操作",
    0x14: "晓歌你好", 0x15: "风扇设为", 0x16: "灯光设为",
    0x21: "一档", 0x22: "二档",
    0x31: "一号", 0x32: "二号", 0x33: "三号", 0x34: "四号",
}

# WP5_PROB mode=1 cmd=0x31 p0=0.812 p1=0.051 text=一号
RE_PROB = re.compile(
    r"WP5_PROB\s+mode=(\d+)\s+cmd=0x([0-9A-Fa-f]{2})\s+p0=([0-9.]+)\s+p1=([0-9.]+)"
)


def now_str():
    return time.strftime("%H:%M:%S")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM10")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--per-word", type=int, default=3, help="每个词需要采集的有效次数")
    ap.add_argument("--dedup", type=float, default=1.2,
                    help="同一个词在该秒数内的重复上报视为同一次发音，不重复计数")
    ap.add_argument("--out-dir", default=None, help="原始日志目录，默认 06_evidence/r17.14_test")
    ap.add_argument("--keep-going", action="store_true", help="采满后不退出，继续记录")
    ap.add_argument("--words", default="31,32,33,34",
                    help="只采这些词条（十六进制逗号分隔），例如 33,34")
    args = ap.parse_args()

    active = []
    for tok in args.words.split(","):
        tok = tok.strip().lower().replace("0x", "")
        if not tok:
            continue
        c = int(tok, 16)
        if c not in WORDS:
            print("[ERR] 不认识的词条 0x%02X" % c)
            return 2
        active.append(c)
    if not active:
        print("[ERR] --words 为空")
        return 2

    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = args.out_dir or os.path.join(base, "06_evidence", "r17.14_test")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, time.strftime("num_p0_%m%d_%H%M%S.txt"))

    try:
        ser = serial.Serial(args.port, args.baud, timeout=0.2)
    except Exception as e:
        print("[ERR] 打不开 %s: %s" % (args.port, e))
        return 2

    hits = {c: [] for c in WORDS}
    last_seen = {c: 0.0 for c in WORDS}
    dup_cnt = {c: 0 for c in WORDS}
    other_cmd = {}
    total_lines = 0

    print("=" * 68)
    print("端口 %s @ %d  每词目标 %d 次  原始日志 -> %s"
          % (args.port, args.baud, args.per_word, out_path))
    print("说话要求：正常音量、正常语速、正前方约 1m；词间停 1.5s 以上。")
    print("顺序建议：%s" % " -> ".join(
        "%s x%d" % (WORDS[c], args.per_word) for c in active))
    print("任意界面均可，不必进确认页；Ctrl+C 结束并出统计。")
    print("=" * 68)

    f = open(out_path, "w", encoding="utf-8")
    try:
        while True:
            raw = ser.readline()
            if not raw:
                continue
            line = raw.decode("utf-8", errors="ignore").strip()
            if not line:
                continue
            total_lines += 1
            if "WP5_PROB" in line:
                f.write("%s CFRAME %s\n" % (now_str(), line))
                f.flush()
                m = RE_PROB.search(line)
                if not m:
                    continue
                mode, cmd_hex, p0_s, _p1 = m.groups()
                cmd = int(cmd_hex, 16)
                p0 = float(p0_s)

                if cmd not in active:
                    other_cmd[cmd] = other_cmd.get(cmd, 0) + 1
                    continue

                t = time.time()
                if t - last_seen[cmd] < args.dedup:
                    dup_cnt[cmd] += 1
                    print("  %s %s 重复上报 p0=%.3f（不计）" % (now_str(), WORDS[cmd], p0))
                    continue
                last_seen[cmd] = t
                hits[cmd].append(p0)
                n = len(hits[cmd])
                print("%s %s 第 %d/%d 次  p0=%.3f  mode=%s  %s"
                      % (now_str(), WORDS[cmd], n, args.per_word, p0, mode,
                         "  << 已满" if n >= args.per_word else ""))

                if not args.keep_going and all(len(hits[c]) >= args.per_word for c in active):
                    break
    except KeyboardInterrupt:
        print("\n[中断] 提前结束，输出已有结果")
    finally:
        f.close()
        ser.close()

    print("\n" + "=" * 68)
    print("p0 采集结果（mode 与值均已写入 %s）" % os.path.basename(out_path))
    print("-" * 68)
    print("%-6s %-10s %4s  %-28s %6s %6s %6s" %
          ("cmd", "词", "次数", "p0 序列", "min", "中位", "max"))
    all_missing = []
    for cmd in active:
        v = hits[cmd]
        name = WORDS[cmd]
        if not v:
            print("%-6s %-10s %4d  %-28s %6s %6s %6s" %
                  ("0x%02X" % cmd, name, 0, "-", "-", "-", "-"))
            all_missing.append(name)
            continue
        seq = " ".join("%.3f" % x for x in v)
        print("%-6s %-10s %4d  %-28s %6.3f %6.3f %6.3f" %
              ("0x%02X" % cmd, name, len(v), seq,
               min(v), statistics.median(v), max(v)))
    if all_missing:
        print("\n[注意] 未采到: %s（确认词在 28 条词表内、麦克风未静音）"
              % "、".join(all_missing))
    if other_cmd:
        conf = ", ".join("0x%02X x%d" % (c, n) for c, n in sorted(other_cmd.items()))
        print("[参考] 同期被识别为其它词条（可能是词间混淆）: %s" % conf)
    if any(dup_cnt.values()):
        print("[参考] 重复上报去重: %s" %
              ", ".join("%s x%d" % (WORDS[c], dup_cnt[c]) for c in WORDS if dup_cnt[c]))
    print("[参考] 共扫描日志行 %d 条" % total_lines)
    print("=" * 68)
    return 0


if __name__ == "__main__":
    sys.exit(main())
