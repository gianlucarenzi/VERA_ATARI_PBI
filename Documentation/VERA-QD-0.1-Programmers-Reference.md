# VERA qd-0.1 Programmer's Reference

This document describes **VERA qd-0.1**, a bitstream for the VERA board (Lattice iCE40 UP5K) of the
VeraX16 PBI card for the Atari 8-bit computers. It is the sibling of
[blit-0.1](VERA-BLIT-0.1-Programmers-Reference.md) and uses the same names where things are the same.

qd-0.1 is a **QuickDraw engine**: the CPU writes *commands* (a byte stream, like the QuickDraw calls of a
classic Macintosh) into one register, and a small processor inside the FPGA, the **QDE**, draws with the
blitter, keeps the graphics port (clip, pen, pattern, origin, font), measures text and rectangles and sends
back answers. A 6502 at 1 MHz needs about 10 to 20 microseconds to write a command; the drawing is done
while it goes on.

> **Status.** Verified in simulation only (RTL of the whole chip against a C reference of QuickDraw, the
> display against a model, the processor against its instruction set simulator, and the netlist of Yosys with
> the cell models through the bus pins). **It has not been tried on a real board yet.** Synthesis (Yosys 0.52 + nextpnr 0.7), with the pictures: 4427 of 5280 logic cells (83%), 23 of 30 block
> RAMs, 1 DSP, 4 of 4 SPRAM, 25.5-27.3 MHz for the 25.0 MHz clock over the 8 placements tried (27.27 MHz with
> the default seed 4 of `build.sh`; it closes the 25 MHz clock, and the 12 % margin of 28 MHz is not required by
> decision, see the README, "Area e timing"). See [Verification](#verification).

* VGA output 640x480@60 Hz, **1 bit per pixel** (the bitmap is 38400 bytes, 80 per row), two colours chosen
  from 4096, and a **16x16 cursor** with a mask whose shape the software can change.
* Embedded video RAM of 128 kB. The bitmap, the icons, the fonts and the saved windows live there.
* The QDE: 16 bit processor, program memory 4096 words, **the program (the firmware) is part of the
  bitstream and can also be loaded at run time** ($11-$14), so the set of commands can still grow.
* The blitter of blit-0.1 (see its reference: rectangle fill, copy with shift, 16 raster operations, lines,
  patterns), used by the QDE; the CPU can use it directly while the QDE is halted.
* Same 32 registers, same pins, same 25 MHz clock as the VERA. SPI to the SD card unchanged. No audio.
* **Power-on desktop**: the QDE paints a 50% gray 640x480 desktop at reset (BUSY until done, about 2.4 ms).

## Register map

| Address | Name | Description |
|---|---|---|
| $00 | ADDR_L | VRAM address bits 7:0 (as in the VERA; ADDR0/ADDR1 selected by CTRL bit 0) |
| $01 | ADDR_M | bits 15:8 |
| $02 | ADDR_H | increment (7:4), decrement (3), nibble increment (2), nibble (1), bit 16 (0) |
| $03 | DATA0 | read / write the VRAM at ADDR0, then step |
| $04 | DATA1 | the same for ADDR1 |
| $05 | CTRL | bit 7 reconfigure, bits 6:1 DCSEL, bit 0 ADDRSEL |
| $06 | IEN | bit 7 IRQLINE bit 8, bit 3 **QDE**, bit 1 line, bit 0 vsync |
| $07 | ISR | interrupt status (write 1 to clear): bit 3 QDE, bit 1 line, bit 0 vsync |
| $08 | IRQLINE_L / SCANLINE_L | line interrupt number (write), current line (read) |
| $09-$0C | DC_* | DCSEL 0: $09 = DC_VIDEO (bits 1:0 output mode: 1 = VGA, else off). DCSEL 61-63: discovery |
| $0D | QD_FIFO | **write: a byte of the command stream. read: the next byte of the answer** |
| $0E | QD_STATUS / QD_CTRL | read: status. write: control |
| $0F | QD_FREE | read: free bytes of the command FIFO (255 at most) |
| $10 | QD_RCOUNT | read: bytes waiting in the answer FIFO (255 at most) |
| $11 | FW_ADDR_L | program memory address, low byte |
| $12 | FW_ADDR_H | bits 11:8 |
| $13 | FW_DATA_L | write the low byte of a program word |
| $14 | FW_DATA_H | write the high byte: the word is stored and FW_ADDR steps |
| $15 | CUR_CTRL | bit 0: cursor on |
| $16 | CUR_X_L | cursor x, low byte |
| $17 | CUR_X_H | bits 10:8 (two's complement: the cursor can hang over the left edge) |
| $18 | CUR_Y_L | cursor y, low byte |
| $19 | CUR_Y_H | bits 10:8 |
| $1A | | reserved |
| $1B | BLT_INDEX | raw blitter window, **valid while the QDE is halted** (see blit-0.1) |
| $1C | BLT_DATA | |
| $1D | BLT_CTRL | |
| $1E | SPI_DATA | SD card, as in the VERA |
| $1F | SPI_CTRL | |

**QD_STATUS** (read $0E): bit 7 **BUSY** (a command is queued or running, the blitter is working, or the
desktop is being painted), bit 6 HALTED, bit 5 RESULT (an answer byte is waiting), bit 4 CMD_FULL,
bit 3 CMD_EMPTY, bit 2 RES_FULL, bit 1 BLITTER busy, bit 0 0.

**QD_CTRL** (write $0E): bit 0 HALT (the QDE stops; $1B-$1D become the CPU's), bit 1 RESTART (the QDE
starts again at address 0, both FIFOs are emptied; its reset routine runs again), bit 2 CLEAR_RESULT
(empties the answer FIFO).

**Interrupt.** ISR bit 3 is set when the QDE becomes idle (the queue is empty and nothing is running) and by
the IRQ command. Clear it with a write of 1 before you enable it (IEN bit 3), otherwise an old idle edge
interrupts at once.

### Discovery

Write CTRL = DCSEL << 1, then read $09-$0C:

| DCSEL | $09 | $0A | $0B | $0C |
|---|---|---|---|---|
| 63 | `V` | major (0) | minor (1) | build (1) |
| 62 | `Q` | `D` | `R` | `W` |
| 61 | interface version (1) | capability bits ($FF) | 0 | 0 |

Capabilities: bit 0 QuickDraw engine, 1 cursor, 2 640x480 1 bpp display, 3 engine interrupt, 4 power-on desktop,
5 firmware loader, 6 raw blitter window, 7 programmable.

## Talking to the engine

1. Wait until `QD_FREE` is not 0 (or, for a long command, until it is at least the length of the command).
2. Write the command bytes to $0D, opcode first. All 16 bit values are little endian. Coordinates are signed.
3. A command that has an answer puts bytes in the answer FIFO. Read $0D while `QD_RCOUNT` (or status bit 5)
   says there is one. Wait for the answer of a command before you depend on it; commands run in order.
4. To wait for everything (before you read the VRAM, for example) poll BUSY until it is 0.
   `SYNC` ($7E) answers $55: write it and wait for the answer when you want a marker in the stream.

Do not write more than `QD_FREE` bytes; a byte written to a full FIFO is lost. The command FIFO holds 512
bytes, the answer FIFO 512. If the answer FIFO fills the engine waits, so read answers while you send.

A command is not atomic on the bus: the engine starts it when its first byte is there and waits for the
others. Never leave a command half written.

### Data types

* **Rect**: 8 bytes, `top, left, bottom, right`, each a 16 bit signed number. The pixels are `left <= h < right`,
  `top <= v < bottom`.
* **Point** (h, v): two 16 bit signed numbers.
* **Pattern**: 8 bytes, row 0 first, bit 7 = leftmost pixel. 1 = pen colour (black).
* **VRAM address**: 24 bits, `lo16` then `hi8` (only bit 16 matters). Bitmaps start at an even address.
* **Bitmap** (`BitMap`): VRAM address of its row 0, `rowBytes` (16 bit), `bounds` Rect: the point
  (`bounds.left`, `bounds.top`) is the first pixel of the first row, bit 7 of the first byte.

### The port

The QDE keeps one **GrafPort**: the bitmap it draws into (VRAM address, row bytes, `bounds`), a **clip** (up to 8
disjoint rectangles), the pen (location, size, mode, pattern), the background pattern and the text state (font,
face, mode). Everything you draw is in the coordinates of `bounds`: the pixel at the top left of the bitmap is
(`bounds.left`, `bounds.top`), and `SET_ORIGIN` moves `bounds` (as QuickDraw's SetOrigin) so that a window can have
its own coordinates. `INIT_PORT` makes a default port; `SET_PORT` / `SAVE_PORT` keep several ports in the VRAM and
switch between them (a window manager switches ports for every window).

Pen / text modes: 0 COPY, 1 OR, 2 XOR, 3 BIC (clear where the source is black), and 4-7 the same with the source
inverted. Faces: 1 bold, 2 italic, 4 underline (OR them).

## Commands

Parameters are in the order they are written. `-> n` is what the answer holds.

### The port

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $00 | NOP | | |
| $01 | INIT_PORT | vram lo16, hi8, rowBytes16, Rect bounds | a default port on that bitmap: clip = bounds, pen at the top left of the bounds, 1x1, black, COPY; white background; text mode OR, plain face, no font |
| $02 | SET_ORIGIN | h16, v16 | `bounds` is moved (size kept) so that its top left is (h, v); the clip and the pen are *not* moved |
| $03 | CLIP_RECT | Rect | one clip rectangle |
| $04 | CLIP_RECTS | n8, n Rects | up to 8 disjoint rectangles; more are ignored |
| $05 | PEN_SIZE | w16, h16 | |
| $06 | PEN_MODE | mode8 | 0-7 |
| $07 | PEN_PAT | 8 bytes | |
| $08 | BACK_PAT | 8 bytes | |
| $09 | PEN_NORMAL | | size 1x1, COPY, black |
| $0A | MOVE_TO | h16, v16 | |
| $0B | MOVE | dh16, dv16 | |
| $0C | SET_PORT | vram lo16, hi8 | keeps the current port at its home (if `SAVE_PORT` gave it one) and loads the port saved at that address |
| $0D | SAVE_PORT | vram lo16, hi8 | writes the port there (68 words, 136 bytes, low byte first) and makes that its home |
| $0E | SET_SCRATCH | vram lo16, hi8 | where the engine builds glyphs and pattern tables: **1 KB, default $1F800** |
| $0F | SET_BUFFER | vram lo16, hi8 | where `COPY_BITS_RAM` parks its data: **2 KB, default $1F000** |

The default scratch area ($1F000-$1FFFF) is the engine's: keep your own data below $1F000.

### Drawing

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $10 | FRAME_RECT | Rect | the pen size inside the rectangle, pen pattern and mode |
| $11 | PAINT_RECT | Rect | pen pattern and mode |
| $12 | ERASE_RECT | Rect | background pattern, COPY |
| $13 | INVERT_RECT | Rect | XOR with black |
| $14 | FILL_RECT | Rect, 8 bytes | that pattern, COPY |
| $15 | FRAME_ROUNDRECT | Rect, ow8, oh8 | corner oval of ow x oh pixels |
| $16 | PAINT_ROUNDRECT | Rect, ow8, oh8 | |
| $17 | ERASE_ROUNDRECT | Rect, ow8, oh8 | |
| $18 | INVERT_ROUNDRECT | Rect, ow8, oh8 | |
| $19 | FRAME_OVAL | Rect | |
| $1A | PAINT_OVAL | Rect | |
| $1B | ERASE_OVAL | Rect | |
| $1C | INVERT_OVAL | Rect | |
| $1D | LINE_TO | h16, v16 | the pen moves from its location to (h, v), drawing; the pen size is honoured |
| $1E | LINE | dh16, dv16 | the same, relative |
| $1F | GET_PIXEL | h16, v16 | -> 1 byte: 1 black, 0 white or outside the bitmap |

Every drawing command is clipped to the clip rectangles and to the bitmap. FRAME is the pen size wide, inside.
A line with a 1x1 pen and a solid pattern that lies inside the bitmap and one clip rectangle uses the blitter's
line mode (one blitter run, whatever its length); any other line is drawn pixel by pixel as pen-sized rectangles.

### Copying

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $20 | COPY_BITS | src vram lo16, hi8, rowBytes16, Rect srcBounds, Rect srcRect, Rect dstRect, mode8 | from a bitmap in the VRAM to the port. **No scaling**: the size is dstRect's, the right and bottom of srcRect are ignored; source pixels outside srcBounds are not drawn; mode 0-7 as the pen modes |
| $21 | COPY_BITS_RAM | rowBytes16, Rect srcBounds, Rect srcRect, Rect dstRect, mode8, then rowBytes x height bytes | the source pixels follow in the stream (2048 bytes at most) |
| $22 | SCROLL_RECT | Rect, dh16, dv16 | moves the pixels, fills the uncovered area with the background pattern |
| $23 | MOVE_RECT | Rect, dh16, dv16 | moves the pixels, the uncovered area keeps what it had |
| $24 | COPY_MASK | src vram lo16, hi8, rowBytes16, Rect srcBounds, mask vram lo16, hi8, rowBytes16, Rect maskBounds, Rect srcRect, Rect maskRect, Rect dstRect | CopyMask: where the mask pixel is black the source pixel replaces the port's pixel; elsewhere the port is untouched. No scaling: the size is dstRect's, srcRect and maskRect give the top left corners. Only pixels that exist in the source **and** the mask are touched. Both bitmaps are in the VRAM; the 2 KB buffer of `COPY_BITS_RAM` is the engine's work area (it works in bands of rows, four blitter copies each) |

`COPY_BITS` and `COPY_MASK` are clipped like a drawing command; the source and the destination may be the same bitmap and
overlap, in any direction (the engine picks the order).

### Polygons

`n8`, then `n` points (`h16`, `v16`), and for `FILL_POLY` 8 pattern bytes after the points. Coordinates must stay inside
-16384 .. 16383. The engine keeps the first 125 points and drops the rest (they are read, not drawn).

| Op | Name | Notes |
|---|---|---|
| $28 | FRAME_POLY | the lines p0 -> p1 -> ... -> p(n-1) with the pen (size, pattern, mode); **not closed** (repeat the first point to close it, as QuickDraw's open polygon does); fewer than 2 points draw nothing; the pen location does not change |
| $29 | PAINT_POLY | filled with the pen pattern and mode (nothing if the pen size is 0) |
| $2A | ERASE_POLY | background pattern |
| $2B | INVERT_POLY | XOR with black |
| $2C | FILL_POLY | the 8 bytes that follow, COPY |

The fill is **even-odd** on pixel centres: a pixel is inside when its centre is inside, the polygon is closed
implicitly, self-intersections leave holes. On the row `y` an edge from `a` to `b` (`a.y < b.y`, `a.y <= y < b.y`; horizontal
edges are skipped) crosses at `x = a.x + ceil(((2t+1) dx - dy) / (2 dy))`, `t = y - a.y`; the pixels from the
first to the second crossing, from the third to the fourth and so on are painted. At most 32 crossings of a row are used.

### Arcs

`Rect`, `start16`, `arc16` (and 8 pattern bytes for `FILL_ARC`). Angles are in degrees, **0 is up and they grow clockwise**
(as QuickDraw: the angle of the stretched square). The arc runs from `start` by `arc` degrees; a negative `arc` runs
counter-clockwise; `arc` is clamped to +-360; 0 draws nothing.

| Op | Name | Notes |
|---|---|---|
| $50 | FRAME_ARC | the curve alone (no radii) with the pen, which hangs inside the rectangle |
| $51 | PAINT_ARC | the wedge (the centre and the curve) with the pen pattern and mode |
| $52 | ERASE_ARC | background pattern |
| $53 | INVERT_ARC | XOR with black |
| $54 | FILL_ARC | 8 pattern bytes after the angles |

An arc is drawn as the polygon of the points of the ellipse every 6 degrees (the chord is less than half a pixel off for
a radius up to 320). **A whole ellipse (`|arc| >= 360`) of at most 255 x 255 pixels, for any command but `FILL_ARC`, is
exactly the oval of `FRAME_OVAL` / `PAINT_OVAL` / `ERASE_OVAL` / `INVERT_OVAL`.**

### Regions (simplified)

A simplified region is a list of rectangles in the command stream (`n8`, then `n` rectangles `Rect`, up to 255; no
storage in the engine and no `OpenRgn` / `CloseRgn`). Each rectangle is drawn in order as its own rectangle command
would be, clipped to the clip of the port and the bounds; two rectangles that overlap are drawn twice (with
`INVERT_RGN` the overlap is inverted twice). `PT_IN_RGN` tests a point against the list (half-open rectangles, as
`PT_IN_RECT`).

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $58 | FRAME_RGN | n8, n Rect | frames each rectangle with the pen (as `FRAME_RECT`) |
| $59 | PAINT_RGN | n8, n Rect | paints each rectangle with the pen pattern and mode (as `PAINT_RECT`; nothing if the pen size is less than 1) |
| $5A | ERASE_RGN | n8, n Rect | erases each rectangle with the background pattern (as `ERASE_RECT`) |
| $5B | INVERT_RGN | n8, n Rect | inverts each rectangle (as `INVERT_RECT`) |
| $5C | FILL_RGN | 8 pattern bytes, n8, n Rect | fills each rectangle with that pattern, COPY (as `FILL_RECT`; **the pattern comes before the rectangles**) |
| $5D | PT_IN_RGN | h16, v16, n8, n Rect | -> 1 byte: 1 when the point is in any rectangle, else 0 |

### Text

A **font** is a block in the VRAM:

```
+0 height   +1 ascent   +2 first char   +3 last char   +4 bytes per glyph row (1 or 2)   +5..+7 0
+8 the advance width of each character first..last (n = last - first + 1 bytes)
+8+n the glyphs: n bitmaps of height * rowBytes bytes, leftmost pixel = bit 7
```

The glyph of the first character is the first. Fonts up to 24 pixels high; the block is read, never written,
so one block can be shared by every port.

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $30 | TEXT_FONT | vram lo16, hi8 | the font block (hi8 = 255: no font) |
| $31 | TEXT_FACE | face8 | |
| $32 | TEXT_MODE | mode8 | |
| $33 | DRAW_CHAR | char8 | a character outside the font's first..last, or with no font, draws nothing and does not move the pen |
| $34 | DRAW_STRING | n8, n chars | |
| $35 | CHAR_WIDTH | char8 | -> 2 bytes (little endian): the advance, bold included |
| $36 | STRING_WIDTH | n8, n chars | -> 2 bytes (little endian) |
| $37 | GET_FONT_INFO | | -> 4 bytes: ascent, descent (height - ascent), the widest advance of the font, leading (0); all 0 without a font |
| $38 | TEXT_BOX | box, n8, n chars | erases the box with the background pattern, frames it with the pen, then draws the text wrapped inside the frame (see below) |

The pen location is the **baseline** origin: the glyph is drawn `ascent` rows above it, and the pen moves right by the
advance. Bold smears the glyph one pixel to the right and adds one pixel to the advance; italic shifts each row
above the baseline one pixel to the right for every 4 rows it is higher (the cell grows by `(ascent-1)/4`
pixels, 24 at most); underline draws one row below the baseline, as wide as the advance. The glyph is combined
with the bitmap by the text mode (default OR: the black pixels of the glyph are painted).

**TEXT_BOX** draws a box and its text: the box is erased with the background pattern (mode COPY), then framed with the
pen (as FRAME_RECT), then the text is drawn inside the frame, clipped to the inside of the frame (the box inset by
the pen size, 0 when the pen is less than 1) and to the clip of the port. The text is in the font, face and mode of
the port, left justified. Words wrap at spaces; a carriage return (13) ends the line; a word longer than the line is
broken between characters. The first baseline is `inside top + ascent`, each line advances by the font height, and
the text stops when the top of a line (baseline - ascent) is at or below the inside bottom. The pen ends where the
last character moved it (or unchanged when nothing is drawn). The text is buffered in the VRAM scratch at `SCR + 128`
(up to 255 characters), and the clip is cut to the inside of the frame for the text and restored after it; the
ellipse inset tables are used as work memory, so the next oval or round rectangle builds its table again.

### Rectangles (no drawing)

| Op | Name | Parameters | Answer |
|---|---|---|---|
| $40 | SECT_RECT | Rect a, Rect b | flag8 (1: they intersect), then the 8 bytes of the intersection (all 0 when they do not) |
| $41 | UNION_RECT | a, b | 8 bytes |
| $42 | PT_IN_RECT | h16, v16, Rect | 1 byte |
| $43 | EMPTY_RECT | Rect | 1 byte |
| $44 | EQUAL_RECT | a, b | 1 byte |
| $45 | SUBTRACT_RECT | a, b | n8 then n Rects: `a` minus `b` as up to 4 disjoint rectangles |
| $46 | OFFSET_RECT | Rect, dh16, dv16 | 8 bytes |
| $47 | INSET_RECT | Rect, dh16, dv16 | 8 bytes (a negative amount grows the rectangle) |

These work on the engine's side so that the CPU can ask without doing the arithmetic; they do not touch the
port.

### Cursor and display

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $68 | CURSOR_POS | x16, y16 | top left corner of the 16x16 cursor on the screen (two's complement) |
| $69 | CURSOR_SHAPE | vram lo16, hi8 | the image: **64 bytes at an address multiple of 64**: 32 bytes of data (16 rows of 2 bytes, left 8 pixels first, bit 7 = leftmost), then 32 bytes of mask |
| $6A | CURSOR_SHOW | on8 | |
| $6B | VIDEO_COLORS | col0_16, col1_16 | the colour of pixel value 0 and 1, `$0RGB` (4 bits each) |
| $6C | VIDEO_BASE | vram lo16, hi8 | the displayed bitmap (a multiple of 4): page flipping; takes effect at the next frame |
| $6D | VIDEO_ENABLE | on8 | 1: VGA on; 0: off (the same as DC_VIDEO) |
| $6E | IRQ | | raises ISR bit 3 |
| $6F | GET_VERSION | | -> 2 bytes: the interface version in the low byte (1); **bit 8: pictures** (REC_BEGIN, REC_END, EXEC_LIST); bit 15 is set only in the simulation build without desktop |
| $7E | SYNC | | -> $55 |
| $7F | ECHO | b8 | -> b8 |

The cursor is drawn over the bitmap: where the **mask** bit is 1 the pixel is the **data** bit (1 = black); where
the mask is 0 and the data is 1 the pixel under the cursor is inverted; where both are 0 the cursor is
transparent. The cursor registers $15-$19 do the same as `CURSOR_POS` and `CURSOR_SHOW` but at once, without going
through the queue: use them for the mouse so that it never waits for a drawing.

### Pictures: record a drawing once, run it again from the VRAM

A drawing the CPU repeats (the frame of a window, its contents, an icon, a menu) can be written to the VRAM by the engine while it is drawn, and later
run again by one command that is a few bytes long, whatever the size of the drawing. The CPU does not write the commands again.

| Op | Name | Parameters | Notes |
|---|---|---|---|
| $70 | REC_BEGIN | vram lo16, hi8, max16 | from the next command on, every byte of the command stream is **also** written to the VRAM from this address, at most `max` bytes; the commands run as usual (the picture is drawn while it is recorded) |
| $71 | REC_END | | stops the record; -> 2 bytes: how many bytes were written (REC_END itself not counted), or **0 when the record did not fit** in `max` |
| $72 | EXEC_LIST | vram lo16, hi8, len16 | the next `len` bytes of the command stream are read from the VRAM from this address instead of the FIFO: the commands in them run as if the CPU had sent them; then the FIFO again |

* A list is the bytes of whole commands, exactly as they were sent (the opcode, its parameters, the data a command carries, such as the pixels of
  `COPY_BITS_RAM`). It lives anywhere in the VRAM that is not the bitmap, a font, the engine's scratch ($1F800, 1 KB) or its copy buffer
  ($1F000, 2 KB): for example the end of the 128 KB, $1FC00-$1FFFF. A list is at most 65535 bytes.
* **The list runs on the port as it is when `EXEC_LIST` arrives**: the pen, pattern, mode, font, face, origin and clip are the caller's, and a list
  may change them (they stay changed when it ends). A list that must not depend on that begins with the commands that set what it needs; a list
  that is drawn under a clip (the visible part of a window) leaves the clip alone: **do not record `CLIP_RECT(S)`** into it.
* The answers a command gives (`GET_PIXEL`, `CHAR_WIDTH`, ...) are given each time the list runs.
* `EXEC_LIST` inside a list is a **jump**: the rest of the outer list is dropped. Lists do not nest or return. `REC_BEGIN` inside a list is not
  recorded and does nothing useful (the record sees only what comes from the FIFO).
* A list that stops in the middle of a command (a `len` that is too short) leaves the engine waiting for the rest in the FIFO: write whole commands.
* **The limit.** `max` counts the bytes of the record including the opcode of `REC_END`, so a list of up to `max - 1` bytes fits. At the first byte that would be
  the `max + 1`th the record stops (nothing past the limit is written, so a runaway record cannot overwrite a font or the bitmap) and `REC_END` answers 0 instead of
  the length: the drawing was done all the same, the list is incomplete and must not be run. The next `REC_BEGIN` starts clean. Give `max` the room that is there.
* The record uses the VRAM, so the blitter is waited for before each byte (about 4-6 clocks a byte more for the engine; the CPU does not notice).
  Reading from the VRAM costs the engine the same per byte: a list of `PAINT_RECT` runs about 2 us a rectangle slower than the same commands from
  the FIFO, but the CPU is free: it needs about 100 cycles for the one command instead of the hundreds it needs to write the list.

### Opcodes that do nothing

Any other opcode is skipped as a NOP **without** its parameters: do not send undefined opcodes.

## The display

* The bitmap shown starts at the word address `VIDEO_BASE` (default 0) and has 80 bytes a row, 480 rows
  (38400 bytes). Byte 0 of a row holds the leftmost 8 pixels, bit 7 the leftmost pixel. 1 = pen colour.
* Pixel value 0 is `col0` (default white $FFF), value 1 is `col1` (black $000). Output is on only when
  DC_VIDEO bit 1:0 = 1; the engine's reset turns it on once the desktop is painted.
* The display reads the RAM 20 words a line (a few percent of the bandwidth). 3 bitmaps fit in the 128 KB
  (VIDEO_BASE changes between them for flipping); keep the engine's scratch ($1F000-$1FFFF) and your fonts clear
  of them.

## Performance

Engine time is two clocks for an instruction without waits (average 2.5 clocks including waits for the blitter
and the RAM, in the simulations), 25 MHz. Instruction counts from the instruction set simulator
(`test/qd_bench.c`), the cost of the command alone; **add the blitter time** (blit-0.1 reference: a fill of the
whole screen takes 2.3 ms, a 200x100 XOR 0.64 ms, a glyph 13 us). One instruction is about 0.1 us.

| Command | QDE instructions | Blitter runs |
|---|---:|---:|
| NOP | 9 | 0 |
| PAINT_RECT (any size) | 166 | 1 |
| FRAME_RECT | 616 | 4 |
| FILL_RECT with a pattern | 203 | 1 |
| INVERT_RECT | 161 | 1 |
| LINE (any slope, 1x1 pen) | 190-211 | 1 |
| COPY_BITS (any size) | 239 | 1 |
| SCROLL_RECT | 533 | 2 |
| MOVE_RECT | 266 | 1 |
| DRAW_CHAR (font already selected) | 231 | 1 |
| DRAW_STRING, 20 characters | 2028 | 20 |
| the same in bold | 17661 | 20 |
| PAINT_OVAL 200x200 | 38348 | 200 |
| FRAME_OVAL 200x100 | 41347 | 198 |
| PAINT_ROUNDRECT 200x100, corners 16 | 14854 | 100 |
| 8 clip rectangles, PAINT_RECT of the screen | 804 | 8 |
| COPY_MASK 32x32 | 1750 | 4 |
| GET_FONT_INFO | about 90 | 0 |
| REC_BEGIN + REC_END (around one command) | 29 | 0 |
| EXEC_LIST (the commands it runs not counted) | 16 | 0 |
| FRAME_POLY, 4 lines | 942 | 4 |
| PAINT_POLY, triangle 150 rows high | 72822 | 149 |
| PAINT_POLY, 8 vertices, 250 rows high | 141684 | 250 |
| PAINT_ARC 200x200, 90 degrees | 67293 | 100 |
| PAINT_ARC 200x200, whole ellipse (= PAINT_OVAL) | 38362 | 200 |
| FRAME_ARC 200x200, 200 degrees | 9989 | 34 |

A plain character (no bold, no italic) goes straight to the blitter when the port has one clip rectangle and the character lies
inside it and inside the bounds: about 100 instructions a character, plus about 70 once per DRAW_CHAR / DRAW_STRING. Any other case
(several clip rectangles, a character cut by the clip, bold or italic, a font stored below the bitmap in the VRAM) takes the general
CopyBits path, about 320 instructions a character, 880 in bold; the result is the same pixel for pixel.

So a window can be painted, framed and titled in well under a millisecond; the cost of a command is mostly
the time the CPU needs to write it. Polygons and arcs are the slow ones (about 50 us a row: one division per edge crossing, and
the loop visits every edge on every row); they are meant for shapes that are not drawn all the time.

## Loading the program

While the QDE is halted (QD_CTRL bit 0), write the address to FW_ADDR ($11, $12), then the words: low byte to
$13, high byte to $14 (this stores it and steps the address). `tools/qdasm.py` assembles `fw/qd.s` into
`src/qd_fw.hex`, which is also what the bitstream starts with. Then write QD_CTRL = 2 (RESTART). The program
memory holds 4096 words; the supplied firmware uses 4058.

## Verification

All of it runs in simulation (Icarus Verilog), `test/run.sh`:

* the firmware against a C port of the OpenGEOS QuickDraw (`test/qd_ref.h`; polygons, arcs and CopyMask are specified there pixel by
  pixel, without the engine's algorithm): random scenes, every command, hundreds of seeds, with mutation checks that the test
  notices a wrong clip, overlap, shift, shape or text, and a wrong rounding, angle, sort or band in the level 2 commands;
* the QDE core against its instruction set simulator, random programs in lockstep, with random I/O waits;
* the whole chip through the bus registers, scene by scene, against the same reference (VRAM and answers); with `QD_PIC=1` every scene is recorded
  (`REC_BEGIN` .. `REC_END`: the same picture as the reference, the list equal to the bytes sent) and then run again from the VRAM on a fresh engine (`EXEC_LIST`:
  the same picture again), in the instruction set simulator and in the RTL;
* the display against a model in the testbench: every visible pixel of 16 frames (bitmap, cursor at the edges
  and partly outside, colours, page flip), the sync widths, the vblank pulse;
* the power-on desktop, the discovery, the FIFOs and their counters, the system commands, halt / restart and
  the firmware loader;
* the blitter and `addr_data` as in blit-0.1;
* the whole chip through the bus pins, first on the RTL and then on the netlist of Yosys (`out/qd.json` from
  `./build.sh` seed 4, with the cell models): the two runs give the same 71 bus reads and the same checksum of
  the VGA pins, 6ac07422 (`test/gatelevel.sh`, 21 minutes for the netlist). It is the netlist, not the placement
  of nextpnr.

Not done: nothing has run on a real board yet.
