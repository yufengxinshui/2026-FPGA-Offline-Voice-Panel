#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
实时抓 ESP 语音日志（COM10），只旁听。打印所有判决/门控/窗口相关行。
用法: python 99_script/capture_live.py --seconds 90
"""
import argparse
import os
import sys
import time

import serial

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

KEYS = ("WP5_PROB", "WP5_DROP", "WP5_UNREC", "WP1_DROPPED", "NUMPAD_WIN",
        "WP1_UNRECOGNIZED", "WP1_SILENCE", "UNREC_QUIET", "RESULT ev",
        "INIT_BEGIN", "COMMIT", "WP1_READY", "WP5_AFE_CFG")


def ts():
    return time.strftime("%H:%M:%S")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM10")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--seconds", type=float, default=90)
    args = ap.parse_args()

    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = os.path.join(base, "06_evidence", "r17.14_test")
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, time.strftime("live_%m%d_%H%M%S.txt"))

    ser = serial.Serial(args.port, args.baud, timeout=0.2)
    f = open(out, "w", encoding="utf-8")
    print("LIVE 抓包 %s @ %d  持续 %.0fs  -> %s" % (args.port, args.baud, args.seconds, out), flush=True)
    print("=" * 60, flush=True)
    t0 = time.time()
    try:
        while time.time() - t0 < args.seconds:
            raw = ser.readline()
            if not raw:
                continue
            line = "".join(ch for ch in raw.decode("utf-8", errors="ignore") if 32 <= ord(ch) < 127)
            if any(k in line for k in KEYS):
                i = min([line.find(k) for k in KEYS if k in line])
                msg = line[i:].strip()
                print("%s  %s" % (ts(), msg), flush=True)
                f.write("%s %s\n" % (ts(), msg))
                f.flush()
    except KeyboardInterrupt:
        print("\n[中断]")
    finally:
        f.close()
        ser.close()
    print("结束，日志: %s" % out, flush=True)


if __name__ == "__main__":
    main()
