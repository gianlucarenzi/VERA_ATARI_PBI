#!/usr/bin/env python3
"""Stream of typical operations to time the blitter (tb_blitter +BENCH=1).
The stream checks nothing (no C lines): it only measures clocks per blit."""
import sys

def regs(dst=0, dbit=0, src=0, sbit=0, dpitch=80, spitch=80, w=8, h=1, rop=0xC, mode=0, rev=0, k=0xFF, pat=0, phase=0):
    v = [dst & 255, (dst >> 8) & 255, (dst >> 16) & 1, dbit,
         src & 255, (src >> 8) & 255, (src >> 16) & 1, sbit,
         dpitch & 255, (dpitch >> 8) & 255, spitch & 255, (spitch >> 8) & 255,
         (w - 1) & 255, ((w - 1) >> 8) & 15, (h - 1) & 255, ((h - 1) >> 8) & 15,
         rop, (rev << 2) | mode, k, pat & 0xF8, (pat >> 8) & 255, (pat >> 16) & 1, phase]
    return "".join("R %d %d\n" % (i, x) for i, x in enumerate(v)) + "G\n"

out = ["Z 0 32768 12345\n"]
out.append(regs(dst=0, w=640, h=480, mode=0, k=0xFF, rop=0xC))                       # 1 fill screen, solid
out.append(regs(dst=0, w=640, h=480, mode=1, pat=0x1FF00, rop=0xC))                  # 2 fill screen, 8x8 pattern
out.append(regs(dst=0, w=640, h=480, mode=0, k=0xFF, rop=0x6))                       # 3 invert screen (XOR)
out.append(regs(dst=38400, src=0, w=640, h=400, mode=2, rop=0xC))                    # 4 copy 640x400, aligned
out.append(regs(dst=38400, dbit=0, src=0, sbit=3, w=640, h=400, mode=2, rop=0xC))    # 5 copy 640x400, shifted by 3 bits
out.append(regs(dst=1000, w=200, h=100, mode=0, k=0xFF, rop=0x6))                    # 6 invert a 200x100 rectangle
out.append(regs(dst=1000 + 80 * 100, dbit=3, src=0x10000, sbit=0, spitch=100, w=8, h=16, mode=2, rop=0xE))   # 7 glyph 8x16, OR
out.append(regs(dst=1000, w=16, h=16, dbit=5, src=0x10000, sbit=0, spitch=2, mode=2, rop=0xE))               # 8 icon 16x16
out.append(regs(dst=80 * 40, src=80 * 40 + 160, dpitch=80, spitch=80, w=600, h=300, mode=2, rop=0xC))        # 9 scroll up 4 rows (forward)
out.append("E\n")
sys.stdout.write("".join(out))
