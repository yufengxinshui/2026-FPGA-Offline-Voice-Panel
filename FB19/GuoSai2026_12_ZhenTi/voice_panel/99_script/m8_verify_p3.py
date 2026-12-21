"""M8 P3 offline verifier.

Reads the displayed-list and frame dumps from 06_evidence/M8_r15/P3/sim and
re-renders each page with an independent Python model of gfx_engine, then
compares the 1024 framebuffer bytes exactly.
"""
import os
import re
import sys
from PIL import Image, ImageDraw

EV = "06_evidence/M8_r15/P3/sim"
FONT_DIR = "01_rtl"

ROMS = {
    0: ("font_rom_5x7.v",   5,  7),
    1: ("font_rom_10x10.v", 10, 10),
    2: ("font_rom_12x12.v", 12, 12),
    3: ("font_rom_16x16.v", 16, 16),
    4: ("font_rom_20x20.v", 20, 20),
    5: ("font_rom_32x32.v", 32, 32),
}


def parse_rom(path):
    vals = {}
    pat = re.compile(r"rom\[\s*\d*'h([0-9A-Fa-f]+)\s*\]\s*=\s*\d*'h([0-9A-Fa-f]+)\s*;")
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            m = pat.search(line)
            if m:
                vals[int(m.group(1), 16)] = int(m.group(2), 16)
    return vals


def load_hex(path, width):
    vals = []
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line:
                vals.append(int(line, 16))
    return vals


def read_list(gpath, rpath):
    glyphs = load_hex(gpath, 24) if os.path.exists(gpath) else []
    rects = load_hex(rpath, 27) if os.path.exists(rpath) else []
    # cut at first last-flag, like the engine
    g = []
    for v in glyphs:
        g.append(v)
        if (v >> 23) & 1:
            break
    r = []
    for v in rects:
        r.append(v)
        if (v >> 26) & 1:
            break
    return g, r


def render(glyphs, rects, roms):
    fb = [0] * 1024

    # rectangles
    for v in rects:
        x = (v >> 19) & 0x7F
        y = (v >> 13) & 0x3F
        w = (v >> 6) & 0x7F
        h = v & 0x3F
        if w == 0 or h == 0:
            continue
        for yy in range(y, y + h):
            page = yy >> 3
            bit = 1 << (yy & 7)
            for xx in range(x, min(x + w, 128)):
                fb[page * 128 + xx] |= bit

    # glyphs (transparent OR)
    for v in glyphs:
        size = (v >> 7) & 0x7
        if size == 7:
            continue
        x = (v >> 16) & 0x7F
        y = (v >> 10) & 0x3F
        code = v & 0x7F
        fname, gw, gh = ROMS[size]
        rom = roms[size]
        for yy in range(y, y + gh):
            page = yy >> 3
            k = yy & 7
            row = rom.get(code * gh + (yy - y), 0)
            for col in range(gw):
                if (row >> col) & 1:
                    xx = x + col
                    if xx < 128:
                        fb[page * 128 + xx] |= 1 << k
    return fb


def save_png(fb, path, label):
    scale = 6
    img = Image.new("RGB", (128 * scale, 64 * scale + 18), (255, 255, 255))
    dr = ImageDraw.Draw(img)
    for p in range(8):
        for x in range(128):
            byte = fb[p * 128 + x]
            for b in range(8):
                if (byte >> b) & 1:
                    px = x * scale
                    py = (p * 8 + b) * scale
                    dr.rectangle([px, py, px + scale - 1, py + scale - 1], fill=(0, 0, 0))
    dr.text((4, 64 * scale + 3), label, fill=(180, 0, 0))
    img.save(path)


def main():
    roms = {k: parse_rom(os.path.join(FONT_DIR, v[0])) for k, v in ROMS.items()}
    pages = [
        ("p1_manual", "P1 手动模式"),
        ("p2_voice", "P2 语音执行成功"),
        ("p3_confirm", "P3 歧义确认"),
        ("p4_silent5", "P4 静默 5s"),
        ("p4_silent3", "P4 静默 3s"),
        ("p5_scene_early", "P5 场景执行中(早)"),
        ("p5_scene_full", "P5 场景执行中(满)"),
        ("p6_abnormal", "P6 识别异常"),
        ("p7_unrecog", "P7 无法识别"),
        ("p8_storage", "P8 存储异常"),
        ("p9_cancel", "P9 已取消"),
        ("p9_rtc", "P9 外设超时"),
    ]
    list_suffix = {
        "p1_manual": "p1", "p2_voice": "p2", "p3_confirm": "p3",
        "p4_silent5": "p4", "p4_silent3": "p4b", "p5_scene_full": "p5", "p6_abnormal": "p6",
        "p7_unrecog": "p7", "p8_storage": "p8", "p9_cancel": "p9c",
        "p9_rtc": "p9r",
    }
    errors = 0
    checked = 0
    for name, label in pages:
        fpath = os.path.join(EV, name + ".hex")
        fb = load_hex(fpath, 8)
        save_png(fb, os.path.join(EV, name + ".png"), label)
        if name in list_suffix:
            s = list_suffix[name]
            g, r = read_list(os.path.join(EV, s + "_g.hex"),
                             os.path.join(EV, s + "_r.hex"))
            model = render(g, r, roms)
            diff = sum(1 for a, b in zip(fb, model) if a != b)
            checked += 1
            if diff:
                errors += 1
                print("P3_VERIFY: %s FAIL diff=%d glyphs=%d rects=%d" % (name, diff, len(g), len(r)))
            else:
                print("P3_VERIFY: %s PASS glyphs=%d rects=%d" % (name, len(g), len(r)))
        else:
            print("P3_VERIFY: %s frame-only" % name)

    # 主页面帧（tb_m8_main 导出到 regress）
    regress = "06_evidence/M8_r15/P3/regress"
    for name in ("main_scene1", "main_scene2"):
        p = os.path.join(regress, name + ".hex")
        if os.path.exists(p):
            fb = load_hex(p, 8)
            save_png(fb, os.path.join(regress, name + ".png"), name)
            print("P3_VERIFY: %s main-frame rendered" % name)
    print("P3_VERIFY: %s errors=%d" % ("PASS" if errors == 0 else "FAIL", errors))
    return 0 if errors == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
