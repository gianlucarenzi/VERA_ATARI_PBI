#!/usr/bin/env python3
"""qd_demo.py - the example of the README: a System 6 style window drawn by QuickDraw commands.

    tools/qd_demo.py stream OUT.bin       the command stream, the bytes a CPU writes to QD_FIFO ($0D)
    tools/qd_demo.py listing              the same, one command a line, as in the README
    tools/qd_demo.py png IN.pbm OUT.png   a bitmap of the engine (test/qd_demo) as a PNG

The listing is what a program sends after the power-on: the bitstream's reset routine has painted the gray desktop and made
a default port on the screen (bitmap at VRAM $0000, 80 bytes a row, 640 x 480).  The simulator that test/qd_demo uses starts
without that routine (its version register says "no desktop", the tests compare whole VRAMs), so `stream` puts the same two
commands in front: INIT_PORT and a FILL_RECT of the screen with the checkerboard.  Rect is top, left, bottom, right.
test/qd_demo runs the stream on the firmware of the bitstream (the instruction set simulator, equal to the RTL in
lockstep) and writes the screen; this file turns it into the picture.  test/qd_demo.sh does the three steps.
"""
import math
import struct
import sys

OPS = {}


class Stream:
    def __init__(self):
        self.cmds = []                      # (name, bytes)

    def cmd(self, name, op, *fields):
        b = bytearray([op])
        for f in fields:
            if isinstance(f, tuple):        # a Rect
                for v in f:
                    b += struct.pack('<h', v)
            elif isinstance(f, (bytes, bytearray)):
                b += f
            else:
                b.append(f & 255)
        self.cmds.append((name, bytes(b)))

    def h16(self, v):
        return struct.pack('<h', v)


def power_on():
    """what the reset routine of the engine does by itself: the default port and the 50 % gray desktop"""
    s = Stream()
    s.cmd('INIT_PORT', 0x01, s.h16(0), 0, s.h16(80), (0, 0, 480, 640))
    s.cmd('FILL_RECT   desktop', 0x14, (0, 0, 480, 640), bytes([0xAA, 0x55] * 4))
    return s


def scene():
    s = Stream()
    c = s.cmd
    p16 = s.h16
    # the window: shadow, body, frame
    c('PAINT_RECT  shadow', 0x11, (56, 72, 276, 412))
    c('ERASE_RECT  body', 0x12, (48, 64, 268, 404))
    c('FRAME_RECT  frame', 0x10, (48, 64, 268, 404))
    # the title bar: horizontal stripes (a pattern of one black row in two), a white notch for the close box
    c('FILL_RECT   title bar stripes', 0x14, (49, 65, 67, 403), bytes([0xFF, 0x00] * 4))
    c('ERASE_RECT  close box', 0x12, (52, 72, 64, 84))
    c('FRAME_RECT  close box', 0x10, (52, 72, 64, 84))
    c('ERASE_RECT  zoom box', 0x12, (52, 384, 64, 396))
    c('FRAME_RECT  zoom box', 0x10, (52, 384, 64, 396))
    c('FRAME_RECT  zoom box, inner', 0x10, (55, 387, 61, 393))
    c('MOVE_TO     under the title bar', 0x0A, p16(65), p16(67))
    c('LINE_TO', 0x1D, p16(403), p16(67))
    # the scroll bar: a gray track with two arrows
    c('FRAME_RECT  scroll bar', 0x10, (68, 387, 268, 404))
    c('FILL_RECT   track', 0x14, (84, 388, 252, 403), bytes([0xAA, 0x55] * 4))
    c('PAINT_POLY  arrow up', 0x29, 3, p16(395) + p16(72) + p16(390) + p16(80) + p16(400) + p16(80))
    c('PAINT_POLY  arrow down', 0x29, 3, p16(395) + p16(262) + p16(390) + p16(254) + p16(400) + p16(254))
    # the content: shapes
    c('FRAME_OVAL', 0x19, (84, 84, 164, 164))
    c('PAINT_ARC   a quarter (0 up, clockwise)', 0x51, (84, 84, 164, 164), p16(0), p16(90))
    c('PEN_SIZE    2 x 2', 0x05, p16(2), p16(2))
    c('FRAME_ROUNDRECT', 0x15, (84, 184, 164, 304), 16, 16)
    c('PEN_NORMAL', 0x09)
    c('PAINT_ROUNDRECT', 0x16, (104, 204, 144, 284), 12, 12)
    pts = []
    for k in range(6):                      # a five-point star: every second vertex of a pentagon, back to the first
        a = math.radians(-90 + 144 * k)
        pts.append((round(346 + 38 * math.cos(a)), round(124 + 38 * math.sin(a))))
    c('FRAME_POLY  a five-point star', 0x28, 6, b''.join(p16(x) + p16(y) for x, y in pts))
    c('FILL_RECT   a brick pattern', 0x14, (184, 84, 244, 224), bytes([0xFF, 0x80, 0x80, 0x80, 0xFF, 0x08, 0x08, 0x08]))
    c('PAINT_OVAL', 0x1A, (190, 250, 238, 330))
    c('INVERT_RECT a selection', 0x13, (200, 150, 230, 290))
    c('MOVE_TO     a line', 0x0A, p16(240), p16(236))
    c('LINE_TO', 0x1D, p16(360), p16(180))
    return s


def listing(s):
    out = []
    for name, b in s.cmds:
        out.append('%-38s %s' % (name, ' '.join('%02X' % x for x in b)))
    return out


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == 'stream' and len(sys.argv) == 3:
        s = scene()
        open(sys.argv[2], 'wb').write(b''.join(b for _, b in power_on().cmds + s.cmds))
        print('%d commands, %d bytes (and the 2 of the power-on)' % (len(s.cmds), sum(len(b) for _, b in s.cmds)))
    elif len(sys.argv) == 2 and sys.argv[1] == 'listing':
        print('\n'.join(listing(scene())))
    elif len(sys.argv) == 4 and sys.argv[1] == 'png':
        from PIL import Image
        data = open(sys.argv[2], 'rb').read()
        # PBM P4: "P4\n640 480\n" then 80 bytes a row, bit 7 the leftmost pixel, 1 = black
        img = Image.frombytes('1', (640, 480), data[-80 * 480:], 'raw', '1;I')
        img.convert('RGB').save(sys.argv[3])
    else:
        print(__doc__)
        sys.exit(2)


if __name__ == '__main__':
    main()
