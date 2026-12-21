"""Render a font ROM Verilog file into a labeled PNG atlas for visual inspection."""
import re
import sys
from PIL import Image, ImageDraw

ROMS = {
    "5x7":    ("01_rtl/font_rom_5x7.v",    5, 7,   32,  "font_atlas_5x7.png",    8),
    "10x10":  ("01_rtl/font_rom_10x10.v",  10, 10, 128, "font_atlas_10x10.png",  6),
    "12x12":  ("01_rtl/font_rom_12x12.v",  12, 12, 128, "font_atlas_12x12.png",  5),
    "16x16":  ("01_rtl/font_rom_16x16.v",  16, 16, 128, "font_atlas_16x16.png",  4),
    "20x20":  ("01_rtl/font_rom_20x20.v",  20, 20,   8,  "font_atlas_20x20.png",  6),
    "32x32":  ("01_rtl/font_rom_32x32.v",  32, 32,  16,  "font_atlas_32x32.png",  3),
}


def parse(path):
    vals = {}
    pat = re.compile(r"rom\[\s*\d*'h([0-9A-Fa-f]+)\s*\]\s*=\s*\d*'h([0-9A-Fa-f]+)\s*;")
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            m = pat.search(line)
            if m:
                vals[int(m.group(1), 16)] = int(m.group(2), 16)
    return vals


def render(key, out_dir):
    path, w, h, n, name, scale = ROMS[key]
    vals = parse(path)
    cols = 16
    cell_w = w * scale
    cell_h = h * scale
    pad = 6
    label_h = 14
    rows = (n + cols - 1) // cols
    img = Image.new("RGB", (cols * (cell_w + pad) + pad,
                            rows * (cell_h + label_h + pad) + pad), (255, 255, 255))
    dr = ImageDraw.Draw(img)
    for code in range(n):
        gx = pad + (code % cols) * (cell_w + pad)
        gy = pad + (code // cols) * (cell_h + label_h + pad)
        for r in range(h):
            bits = vals.get(code * h + r, 0)
            for c in range(w):
                if (bits >> c) & 1:
                    dr.rectangle([gx + c * scale, gy + r * scale,
                                  gx + c * scale + scale - 1, gy + r * scale + scale - 1],
                                 fill=(0, 0, 0))
        dr.rectangle([gx, gy, gx + cell_w - 1, gy + cell_h - 1], outline=(200, 200, 200))
        dr.text((gx, gy + cell_h + 1), "0x%02X" % code, fill=(180, 0, 0))
    out = out_dir + "/" + name
    img.save(out)
    print(out)


if __name__ == "__main__":
    keys = sys.argv[1:] if len(sys.argv) > 1 else list(ROMS)
    for k in keys:
        render(k, "06_evidence/M8_r15/P3/fonts")
