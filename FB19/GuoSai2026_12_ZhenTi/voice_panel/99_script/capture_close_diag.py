#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
「关闭」0x10 识别失败归类诊断脚本（只旁听 COM10，不发数据）
------------------------------------------------------------
把每次发音的结果分成 5 类，判定失败到底卡在哪一层：
  1. HIT_0X10   出 0x10（附带 p0，若 p0<0.35/0.30 标 LOW_P0）
  2. MISRECOG   出成别的词条（前缀冲突/混淆）—— 看 cmd 与 text
  3. NO_TEXT    无 WP5_PROB，只有 WP1_UNRECOGNIZED（听得到但解码不出）
  4. SILENCE    WP1_SILENCE（VAD 都判不够语音，声学过短）
  5. (空)       连 WP1 超时日志都没有 → 静默期/唤醒窗/麦克风问题

用法：
    python 99_script/capture_close_diag.py                 # 采 10 次后退出
    python 99_script/capture_close_diag.py --attempts 10
    Ctrl+C 也会先打印已采到的归类统计。
"""
import argparse
import os
import re
import sys
import time

try:
    import serial
except ImportError:
    print("[ERR] 缺少 pyserial")
    sys.exit(2)

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

WORD = {
    0x01: "开灯", 0x02: "关灯", 0x03: "灯调亮", 0x04: "灯调暗",
    0x05: "开风扇", 0x06: "关风扇", 0x07: "风扇加速", 0x08: "风扇减速",
    0x09: "开插座", 0x0A: "关插座", 0x0B: "普通模式", 0x0C: "睡眠模式",
    0x0D: "离家模式", 0x0E: "静音", 0x0F: "响铃", 0x10: "关闭",
    0x11: "打开", 0x12: "确认", 0x13: "取消", 0x14: "晓歌你好",
    0x15: "风扇设为", 0x16: "灯光设为", 0x21: "一档", 0x22: "二档",
    0x31: "一号", 0x32: "二号", 0x33: "三号", 0x34: "四号",
}

RE_PROB = re.compile(
    r"WP5_PROB\s+mode=(\d+)\s+cmd=0x([0-9A-Fa-f]{2})\s+p0=([0-9.]+)\s+p1=([0-9.]+)")
RE_DROP = re.compile(
    r"WP5_DROP\s+reason=(\w+)\s+cmd=0x([0-9A-Fa-f]{2})\s+p0=([0-9.]+)")
RE_UNREC = re.compile(r"WP1_UNRECOGNIZED(?:\s+text=(.*))?")
RE_SIL = re.compile(r"WP1_SILENCE\s+reason=(\w+)")


def clean(s):
    return "".join(ch for ch in s if 32 <= ord(ch) < 127)


def ts():
    return time.strftime("%H:%M:%S")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM10")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--attempts", type=int, default=10, help="采满多少次发音后退出")
    ap.add_argument("--gap", type=float, default=1.5,
                    help="两次事件间隔超过该秒数视为新的一次发音")
    ap.add_argument("--threshold", type=float, default=0.35,
                    help="当前板上 k_th_short 值（用于标注 LOW_P0）")
    ap.add_argument("--out-dir", default=None)
    args = ap.parse_args()

    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = args.out_dir or os.path.join(base, "06_evidence", "r17.14_test")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, time.strftime("close_diag_%m%d_%H%M%S.txt"))

    ser = serial.Serial(args.port, args.baud, timeout=0.2)
    f = open(out_path, "w", encoding="utf-8")

    attempts = []        # finalized attempts
    counts = {"idle": 0}  # 空闲 no_speech 超时计数（不计入 attempts）
    cur = None           # current open attempt
    last_event_t = 0.0
    t0 = time.time()

    print("=" * 68)
    print("「关闭」诊断  %s @ %d  目标 %d 次  日志 -> %s"
          % (args.port, args.baud, args.attempts, out_path))
    print("请正前方 1m、正常音量正常语速，说「关闭」；每次说完等 2~3 秒。")
    print("=" * 68, flush=True)

    def finalize(att):
        if att is None:
            return
        if att["prob"] is not None:
            cmd, p0 = att["prob"]
            if cmd == 0x10:
                kind = "HIT_0X10" if p0 >= args.threshold else "HIT_0X10_LOW_P0"
            else:
                kind = "MISRECOG"
        elif att["unrec"]:
            kind = "NO_TEXT"
        elif att["sil"] == "no_speech":
            # VAD 完全没看到语音：多为空闲超时（没人说话 6s 一次）。
            # 不能算作一次“发音”，单独计数，不占 attempts 次数配额。
            counts["idle"] += 1
            print("  · 空闲超时 no_speech x%d（不计入次数）" % counts["idle"], flush=True)
            return
        elif att["sil"]:
            kind = "SILENCE"
        else:
            kind = "OTHER"
        att["kind"] = kind
        attempts.append(att)
        n = len(attempts)
        if kind == "HIT_0X10":
            tag = "✅ 命中关闭 p0=%.3f" % att["prob"][1]
        elif kind == "HIT_0X10_LOW_P0":
            tag = "⚠ 出0x10但被门槛拦 p0=%.3f" % att["prob"][1]
        elif kind == "MISRECOG":
            c, p = att["prob"]
            tag = "❌ 识别成 0x%02X(%s) p0=%.3f text=%s" % (
                c, WORD.get(c, "?"), p, att["text"])
        elif kind == "NO_TEXT":
            tag = "❌ 无出词 NO_TEXT (WP1_UNRECOGNIZED)"
        elif kind == "SILENCE":
            tag = "❌ 声学不足 SILENCE (%s)" % att["sil"]
        else:
            tag = "❓ 其它"
        print("  [%d/%d] %s  %s" % (n, args.attempts, ts(), tag), flush=True)

    print("等待说话...", flush=True)
    try:
        while True:
            raw = ser.readline()
            if not raw:
                if attempts and len(attempts) >= args.attempts and \
                        time.time() - last_event_t > 2.0:
                    break
                if cur is not None and time.time() - last_event_t > args.gap:
                    finalize(cur)
                    cur = None
                continue
            line = clean(raw.decode("utf-8", errors="ignore")).strip()
            if not line:
                continue
            if "WP" in line:
                f.write("%s %s\n" % (ts(), line))
                f.flush()
            t = time.time()
            interesting = False

            m = RE_PROB.search(line)
            if m and "WP5_PROB" in line:
                interesting = True
                mode, ch, p0s, _p1 = m.groups()
                cmd = int(ch, 16)
                p0 = float(p0s)
                tm = re.search(r"text=(.*)$", line)
                text = tm.group(1).strip() if tm else ""
                if cur is not None and t - last_event_t > args.gap:
                    finalize(cur)
                    cur = None
                if cur is None:
                    cur = {"t": t, "prob": None, "text": "", "unrec": False,
                           "sil": None, "drop": None, "events": []}
                cur["prob"] = (cmd, p0) if cur["prob"] is None else cur["prob"]
                cur["text"] = text
                cur["events"].append("PROB cmd=0x%02X p0=%.3f text=%s" % (cmd, p0, text))
            elif "WP5_DROP" in line and RE_DROP.search(line):
                interesting = True
                if cur is None:
                    cur = {"t": t, "prob": None, "text": "", "unrec": False,
                           "sil": None, "drop": None, "events": []}
                r = RE_DROP.search(line)
                cur["drop"] = "%s(cmd=0x%02X p0=%s)" % (r.group(1), int(r.group(2), 16), r.group(3))
                cur["events"].append("DROP " + cur["drop"])
            elif "WP1_UNRECOGNIZED" in line:
                interesting = True
                if cur is not None and t - last_event_t > args.gap:
                    finalize(cur)
                    cur = None
                if cur is None:
                    cur = {"t": t, "prob": None, "text": "", "unrec": True,
                           "sil": None, "drop": None, "events": []}
                cur["unrec"] = True
                cur["events"].append("UNREC")
            elif "WP1_SILENCE" in line and RE_SIL.search(line):
                interesting = True
                r = RE_SIL.search(line)
                if cur is not None and t - last_event_t > args.gap:
                    finalize(cur)
                    cur = None
                if cur is None:
                    cur = {"t": t, "prob": None, "text": "", "unrec": False,
                           "sil": r.group(1), "drop": None, "events": []}
                cur["sil"] = r.group(1)
                cur["events"].append("SILENCE(%s)" % r.group(1))
            elif "WP5_DETECTED_EMPTY" in line:
                interesting = True
                if cur is not None and t - last_event_t > args.gap:
                    finalize(cur)
                    cur = None
                if cur is None:
                    cur = {"t": t, "prob": None, "text": "", "unrec": False,
                           "sil": None, "drop": None, "events": []}
                cur["events"].append("DETECTED_EMPTY")

            if interesting:
                last_event_t = t

            if cur is not None and t - last_event_t > args.gap:
                finalize(cur)
                cur = None
            if len(attempts) >= args.attempts:
                if cur is not None:
                    finalize(cur)
                    cur = None
                break
    except KeyboardInterrupt:
        print("\n[中断] 输出已采结果")
    finally:
        if cur is not None:
            finalize(cur)
        f.close()
        ser.close()

    print("\n" + "=" * 68)
    print("归类统计（%d 次）" % len(attempts))
    print("-" * 68)
    kinds = {}
    for a in attempts:
        kinds.setdefault(a["kind"], []).append(a)
    for k in ("HIT_0X10", "HIT_0X10_LOW_P0", "MISRECOG", "NO_TEXT", "SILENCE", "OTHER"):
        if k in kinds:
            print("  %-16s x%d" % (k, len(kinds[k])))
    if counts["idle"]:
        print("  空闲 no_speech 超时（不计入）: x%d" % counts["idle"])
    hit = len(kinds.get("HIT_0X10", [])) + len(kinds.get("HIT_0X10_LOW_P0", []))
    print("-" * 68)
    print("  出的 0x10（含低 p0）: %d / %d  = %.0f%%"
          % (hit, len(attempts), 100.0 * hit / max(1, len(attempts))))
    if "MISRECOG" in kinds:
        cnt = {}
        for a in kinds["MISRECOG"]:
            cnt[a["prob"][0]] = cnt.get(a["prob"][0], 0) + 1
        print("  MISRECOG 明细: " + ", ".join(
            "0x%02X(%s)x%d" % (c, WORD.get(c, "?"), n) for c, n in sorted(cnt.items())))
    if "HIT_0X10_LOW_P0" in kinds:
        ps = [a["prob"][1] for a in kinds["HIT_0X10_LOW_P0"]]
        print("  LOW_P0 的 p0: " + " ".join("%.3f" % x for x in ps))
    print("-" * 68)
    if attempts:
        hit_only = kinds.get("HIT_0X10", [])
        if hit_only:
            ps = [a["prob"][1] for a in hit_only]
            print("  命中 0x10 的 p0: %s (min %.3f)" % (
                " ".join("%.3f" % x for x in ps), min(ps)))
        if "MISRECOG" in kinds:
            print("  → 若 MISRECOG 多：前缀冲突，调门槛无用，必须改词形")
        elif "NO_TEXT" in kinds or "SILENCE" in kinds:
            print("  → 无词条输出多：声学/时长问题，调门槛无用")
        else:
            print("  → 若 HIT_0X10_LOW_P0 多：门槛太低，提高/降低 k_th_short 才有效")
    print("原始日志: %s" % out_path)
    print("=" * 68, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
