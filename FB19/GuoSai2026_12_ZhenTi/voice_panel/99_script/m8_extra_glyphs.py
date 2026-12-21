"""Render 12x12 extra glyphs (唤/醒) and optionally patch font_rom_12x12."""
import sys
from PIL import Image, ImageDraw, ImageFont

CHARS = [("唤", 0x55), ("醒", 0x56)]
FONT_CANDIDATES = [
    "C:/Windows/Fonts/simsun.ttc",
    "C:/Windows/Fonts/msyh.ttc",
    "C:/Windows/Fonts/simhei.ttf",
]


def render(ch, size=12, dx=0, dy=0):
    for path in FONT_CANDIDATES:
        try:
            font = ImageFont.truetype(path, size)
            break
        except Exception:
            font = None
    if font is None:
        raise SystemExit("no CJK font found")
    img = Image.new("L", (16, 16), 0)
    dr = ImageDraw.Draw(img)
    dr.text((dx, dy), ch, font=font, fill=255)
    grid = [[0] * 12 for _ in range(12)]
    for y in range(12):
        for x in range(12):
            grid[y][x] = 1 if img.getpixel((x, y)) > 96 else 0
    return grid


def show(ch, grid):
    print("=== %s ===" % ch)
    for row in grid:
        print("".join("#" if b else "." for b in row))


def to_rows(grid):
    out = []
    for row in grid:
        v = 0
        for c, b in enumerate(row):
            if b:
                v |= 1 << c
        out.append(v)
    return out


def main():
    grids = {}
    for ch, code in CHARS:
        g = render(ch)
        show(ch, g)
        grids[code] = g
    if "--apply" in sys.argv:
        path = "01_rtl/font_rom_12x12.v"
        out = []
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                hit = False
                for code, g in grids.items():
                    base = code * 12
                    for r, v in enumerate(to_rows(g)):
                        pat = "rom[11'h%X]" % (base + r)
                        if pat in line:
                            out.append("        rom[11'h%X] = 12'h%X;\n" % (base + r, v))
                            hit = True
                            break
                    if hit:
                        break
                if not hit:
                    out.append(line)
        with open(path, "w", encoding="utf-8") as f:
            f.writelines(out)
        print("patched codes 0x55/0x56")


if __name__ == "__main__":
    main()
