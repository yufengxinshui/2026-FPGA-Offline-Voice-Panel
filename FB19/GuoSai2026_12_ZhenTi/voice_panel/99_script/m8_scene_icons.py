"""Generate 32x32 scene icon bitmaps (codes 11-13) for font_rom_32x32."""
import math


def blank():
    return [[0] * 32 for _ in range(32)]


def house():
    g = blank()
    for y in range(2, 15):
        half = int((y - 1) * 0.95)
        for x in range(16 - half, 16 + half):
            if 0 <= x < 32:
                g[y][x] = 1
    for y in range(14, 30):
        for x in range(6, 26):
            g[y][x] = 1
    for y in range(21, 30):
        for x in range(13, 19):
            g[y][x] = 0
    return g


def moon():
    g = blank()
    for y in range(32):
        for x in range(32):
            if (x - 14) ** 2 + (y - 16) ** 2 <= 12 ** 2:
                g[y][x] = 1
            if (x - 20) ** 2 + (y - 12) ** 2 <= 10 ** 2:
                g[y][x] = 0
    # one 5px star (plus shape) at upper right
    (cx, cy) = (25, 7)
    for d in range(-2, 3):
        if 0 <= cy + d < 32:
            g[cy + d][cx] = 1
        if 0 <= cx + d < 32:
            g[cy][cx + d] = 1
    return g


def leave():
    g = blank()
    # doorway (open bottom)
    for y in range(5, 30):
        for x in range(3, 17):
            g[y][x] = 1
    for y in range(8, 30):
        for x in range(6, 14):
            g[y][x] = 0
    # arrow shaft
    for y in range(15, 18):
        for x in range(19, 26):
            g[y][x] = 1
    # arrow head
    for x in range(23, 31):
        half = 30 - x
        for y in range(16 - half, 17 + half):
            if 0 <= y < 32:
                g[y][x] = 1
    return g


def verilog(g, code):
    lines = []
    for r in range(32):
        v = 0
        for c in range(32):
            if g[r][c]:
                v |= 1 << c
        lines.append("        rom[9'h%X] = 32'h%X;" % (code * 32 + r, v))
    return lines


def show(name, g):
    print("=== %s ===" % name)
    for row in g:
        print("".join("#" if b else "." for b in row))


if __name__ == "__main__":
    import sys

    icons = [("house", house()), ("moon", moon()), ("leave", leave())]
    if "--apply" in sys.argv:
        path = "01_rtl/font_rom_32x32.v"
        new = {}
        for i, (name, g) in enumerate(icons):
            for line in verilog(g, 11 + i):
                addr = int(line.split("9'h")[1].split("]")[0], 16)
                new[addr] = line
        out = []
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                hit = False
                for addr, repl in new.items():
                    if ("rom[9'h%X]" % addr) in line:
                        out.append(repl + "\n")
                        hit = True
                        break
                if not hit:
                    out.append(line)
        with open(path, "w", encoding="utf-8") as f:
            f.writelines(out)
        print("patched %s (%d rows)" % (path, len(new)))
    else:
        for name, g in icons:
            show(name, g)
        print()
        for i, (name, g) in enumerate(icons):
            for line in verilog(g, 11 + i):
                print(line)
