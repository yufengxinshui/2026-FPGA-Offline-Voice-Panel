"""Patch the 12x12 'recent voice command' history icon (code 0x54)."""
import sys

ICON = [
    "....####....",
    "..##....##..",
    ".#........#.",
    ".#....#...#.",
    "#.....#....#",
    "#.....#....#",
    "#.....##...#",
    ".#........#.",
    ".#........#.",
    "..##....##..",
    "....####....",
    "............",
]


def rows():
    out = []
    for line in ICON:
        v = 0
        for c, ch in enumerate(line):
            if ch == '#':
                v |= 1 << c
        out.append(v)
    return out


def main():
    if len(ICON) != 12 or any(len(s) != 12 for s in ICON):
        print("icon must be 12x12")
        return 1
    vals = rows()
    if "--apply" in sys.argv:
        path = "01_rtl/font_rom_12x12.v"
        base = 0x54 * 12
        out = []
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                hit = False
                for r, v in enumerate(vals):
                    pat = "rom[11'h%X]" % (base + r)
                    if pat in line:
                        out.append("        rom[11'h%X] = 12'h%X;\n" % (base + r, v))
                        hit = True
                        break
                if not hit:
                    out.append(line)
        with open(path, "w", encoding="utf-8") as f:
            f.writelines(out)
        print("patched 0x54 (%d rows)" % len(vals))
    else:
        for s in ICON:
            print(s)
        for r, v in enumerate(vals):
            print("rom[11'h%X] = 12'h%X;" % (0x54 * 12 + r, v))
    return 0


if __name__ == "__main__":
    sys.exit(main())
