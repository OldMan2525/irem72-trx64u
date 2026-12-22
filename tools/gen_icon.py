#!/usr/bin/env python3
"""S10: the core's menu icon, cores/<id>/logo/icon.rgb565 (32 x 32, RGB565 little endian, 2048 bytes; pack_cfw_mc.sh / pack_large_cor.sh): the letters M72 drawn here, no artwork of anyone's.
   gen_icon.py <out file>"""
import os, struct, sys

GLYPH = {"M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
         "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
         "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"]}

def rgb(r, g, b):
    return (r >> 3) << 11 | (g >> 2) << 5 | b >> 3

def icon():
    px = [rgb(96, 0, 16)] * (32 * 32)
    for k, ch in enumerate("M72"):
        for y, row in enumerate(GLYPH[ch]):
            for x, bit in enumerate(row):
                if bit == "1":
                    for dy in (0, 1):
                        px[(9 + 2 * y + dy) * 32 + 1 + 11 * k + x] = rgb(255, 255, 255)
    return struct.pack("<1024H", *px)

if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    os.makedirs(os.path.dirname(os.path.abspath(sys.argv[1])), exist_ok=True)
    with open(sys.argv[1], "wb") as f:
        f.write(icon())
