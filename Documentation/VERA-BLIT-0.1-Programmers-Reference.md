# VERA blit-0.1 Programmer's Reference

This document describes **VERA blit-0.1**, a bitstream for the VERA board (Lattice iCE40 UP5K) of the
VeraX16 PBI card for the Atari 8-bit computers. It is written in the style of the official
[VERA Programmer's Reference](X16%20Reference%20-%2009%20-%20VERA%20Programmer's%20Reference.md) (Chapter 9)
and uses the same names for everything that is the same. The VERA was originally written and conceived by
Frank van den Hoef.

blit-0.1 is **not** a game video chip: it is a 2D accelerator for a 640x480, 1 bit per pixel desktop
(openGEOS and other window systems on 6502-class CPUs). It starts from the sources of the VERA 48.0.1
(`fpga-vera/48.0.1`), keeps the video generator, the layers, the sprites, the palette and the SPI
controller, takes out the audio, the composite output and the FX helpers, and puts a **blitter** in the
register space that the audio used.

> **Status.** The bitstream has been verified in simulation (RTL, and the netlist after synthesis) against a
> C reference model, but **it has not been tried on a real board yet**. Timing: 25.0 MHz required, 31.8 MHz in the standard build
> and 29.6-32.1 MHz over 24 placement seeds. See [Verification](#verification).

The VERA blit-0.1 consists of:

* Video generator featuring:
  * VGA output at a fixed resolution of 640x480@60Hz (59.94 Hz, 25 MHz pixel clock).
  * Support for 2 layers, both supporting either tile or bitmap mode.
  * Support for up to 128 sprites.
  * Embedded video RAM of 128kB.
  * Palette with 256 colors selected from a total range of 4096 colors.
* **Power-on desktop**: after reset the screen shows a 50% gray (Macintosh System 6/7 style) 640x480 1 bpp desktop, without any software.
* **2D blitter** for 1 bpp bitmaps (the 640x480 bitmap uses 38400 bytes, 80 per row):
  * rectangle fill with a constant byte or an 8x8 pattern,
  * rectangle copy with bit shift, any of the 16 raster operations (ROP), overlapping rectangles,
  * oblique lines (Bresenham),
  * command lists played from VRAM,
  * completion interrupt.
* SPI controller for SecureDigital storage.

Taken out compared with the VERA 48.0.1: the 16-channel PSG and the PCM audio (the registers `$D11B-$D11D` are now the blitter; the audio pins are driven, silent), the NTSC/RGB 15 kHz output,
and the VERA FX line draw, polygon filler, affine helper, 32-bit cache and multiplier/accumulator.
See [Differences from the VERA 48.0.1](#differences-from-the-vera-4801).

**The hardware does not change.** Same board, same pins, same 25 MHz crystal as the only clock, the same
32 registers at the same addresses. Only the bitstream is different.

# Accessing the card from the Atari

The card is a PBI device. Its 32 registers are at `$D100-$D11F` (register *n* of this document is `$D100+n`;
on the Commander X16 the same registers are `$9F20+n`). The card answers only while its bit (`$80`) is set in
the PBI select latch `$D1FF`, and while it is selected its ROM replaces the Math Pack at `$D800-$DFFF`.
`vera-tests/vera_detect.h` has the helpers that select the card and tell which bitstream is on it
(see [Discovery](#discovery)).

| Item | Value |
| --- | --- |
| Registers | `$D100-$D11F`, 32 bytes |
| Select | bit `$80` of `$D1FF` (and of its OS shadow `SHPDVS` `$0248`, mask `PDVMSK` `$0247`) |
| Interrupt | `IRQ` line of the PBI, level triggered. The output of the FPGA is push-pull: the board needs the open-drain stage described in `Documentation/VERA-IRQ.md` before any VERA interrupt is enabled |
| Access latency | 40 ns more than the VERA 48.0.1 (one pipeline stage on the bus); two CPU accesses are at least 2 us apart at 1.79 MHz, so it is invisible |

# Registers

## \$D100-\$D108

<table>
	<tr>
		<th>Addr</th>
		<th>Name</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>$D100</td>
		<td>ADDRx_L (x=ADDRSEL)</td>
		<td colspan="8" align="center">VRAM Address (7:0)</td>
	</tr>
	<tr>
		<td>$D101</td>
		<td>ADDRx_M (x=ADDRSEL)</td>
		<td colspan="8" align="center">VRAM Address (15:8)</td>
	</tr>
	<tr>
		<td>$D102</td>
		<td>ADDRx_H (x=ADDRSEL)</td>
		<td colspan="4" align="center">Address Increment</td>
		<td align="center">DECR</td>
		<td align="center">Nibble Increment</td>
		<td align="center">Nibble Address</td>
		<td align="center">VRAM Address (16)</td>
	</tr>
	<tr>
		<td>$D103</td>
		<td>DATA0</td>
		<td colspan="8" align="center">VRAM Data port 0</td>
	</tr>
	<tr>
		<td>$D104</td>
		<td>DATA1</td>
		<td colspan="8" align="center">VRAM Data port 1</td>
	</tr>
	<tr>
		<td>$D105</td>
		<td>CTRL</td>
		<td align="center">Reset</td>
		<td colspan="6" align="center">DCSEL</td>
		<td align="center">ADDRSEL</td>
	</tr>
	<tr>
		<td>$D106</td>
		<td>IEN</td>
		<td align="center">IRQ line (8)</td>
		<td align="center">Scan line (8)</td>
		<td colspan="2" align="center">-</td>
		<td align="center">BLIT</td>
		<td align="center">SPRCOL</td>
		<td align="center">LINE</td>
		<td align="center">VSYNC</td>
	</tr>
	<tr>
		<td>$D107</td>
		<td>ISR</td>
		<td colspan="4" align="center">Sprite collisions</td>
		<td align="center">BLIT</td>
		<td align="center">SPRCOL</td>
		<td align="center">LINE</td>
		<td align="center">VSYNC</td>
	</tr>
	<tr>
		<td>$D108</td>
		<td>IRQLINE_L (Write only)</td>
		<td colspan="8" align="center">IRQ line (7:0)</td>
	</tr>
	<tr>
		<td>$D108</td>
		<td>SCANLINE_L (Read only)</td>
		<td colspan="8" align="center">Scan line (7:0)</td>
	</tr>
</table>

**ADDRx**: ADDR0 or ADDR1, selected by ADDRSEL in CTRL (see [Video RAM access](#video-ram-access)).
**CTRL**: writing **Reset** = 1 makes the FPGA reload its bitstream (like a power-up: all registers go to their
reset values and the desktop is painted again); there is no soft reset. **DCSEL** selects what `$D109-$D10C` show.
**IEN**/**ISR**: see [Interrupts](#interrupts); bit 3 is the blitter's (it was AFLOW, the audio FIFO, in the VERA 48.0.1).

## \$D109-\$D10C

These four registers show different things according to DCSEL (bits 6:1 of CTRL, `CTRL = DCSEL << 1`).

<details open>
	<summary>DCSEL=0</summary>
	<table>
		<tr>
			<th>Addr</th>
			<th>Name</th>
			<th>Bit&nbsp;7</th>
			<th>Bit&nbsp;6</th>
			<th>Bit&nbsp;5</th>
			<th>Bit&nbsp;4</th>
			<th>Bit&nbsp;3</th>
			<th>Bit&nbsp;2</th>
			<th>Bit&nbsp;1</th>
			<th>Bit&nbsp;0</th>
		</tr>
		<tr>
			<td>$D109</td>
			<td>DC_VIDEO</td>
			<td align="center">0</td>
			<td align="center">Sprites Enable</td>
			<td align="center">Layer1 Enable</td>
			<td align="center">Layer0 Enable</td>
			<td colspan="2" align="center">-</td>
			<td colspan="2" align="center">Output Mode</td>
		</tr>
		<tr>
			<td>$D10A</td>
			<td>DC_HSCALE</td>
			<td colspan="8" align="center">Active Display H-Scale</td>
		</tr>
		<tr>
			<td>$D10B</td>
			<td>DC_VSCALE</td>
			<td colspan="8" align="center">Active Display V-Scale</td>
		</tr>
		<tr>
			<td>$D10C</td>
			<td>DC_BORDER</td>
			<td colspan="8" align="center">Border Color</td>
		</tr>
	</table>
</details>

<details open>
	<summary>DCSEL=1</summary>
	<table>
		<tr>
			<th>Addr</th>
			<th>Name</th>
			<th>Bit&nbsp;7</th>
			<th>Bit&nbsp;6</th>
			<th>Bit&nbsp;5</th>
			<th>Bit&nbsp;4</th>
			<th>Bit&nbsp;3</th>
			<th>Bit&nbsp;2</th>
			<th>Bit&nbsp;1</th>
			<th>Bit&nbsp;0</th>
		</tr>
		<tr>
			<td>$D109</td>
			<td>DC_HSTART</td>
			<td colspan="8" align="center">Active Display H-Start (9:2)</td>
		</tr>
		<tr>
			<td>$D10A</td>
			<td>DC_HSTOP</td>
			<td colspan="8" align="center">Active Display H-Stop (9:2)</td>
		</tr>
		<tr>
			<td>$D10B</td>
			<td>DC_VSTART</td>
			<td colspan="8" align="center">Active Display V-Start (8:1)</td>
		</tr>
		<tr>
			<td>$D10C</td>
			<td>DC_VSTOP</td>
			<td colspan="8" align="center">Active Display V-Stop (8:1)</td>
		</tr>
	</table>
</details>

<details open>
	<summary>DCSEL=2</summary>
	<table>
		<tr>
			<th>Addr</th>
			<th>Name</th>
			<th>Bit&nbsp;7</th>
			<th>Bit&nbsp;6</th>
			<th>Bit&nbsp;5</th>
			<th>Bit&nbsp;4</th>
			<th>Bit&nbsp;3</th>
			<th>Bit&nbsp;2</th>
			<th>Bit&nbsp;1</th>
			<th>Bit&nbsp;0</th>
		</tr>
		<tr>
			<td>$D109</td>
			<td>FX_CTRL</td>
			<td align="center">Transp. Writes</td>
			<td colspan="3" align="center">0</td>
			<td align="center">16-bit Hop</td>
			<td align="center">4-bit Mode</td>
			<td colspan="2" align="center">0</td>
		</tr>
		<tr>
			<td>$D10A</td>
			<td>DC_VER1</td>
			<td colspan="8" align="center">Major version</td>
		</tr>
		<tr>
			<td>$D10B</td>
			<td>DC_VER2</td>
			<td colspan="8" align="center">Minor version</td>
		</tr>
		<tr>
			<td>$D10C</td>
			<td>DC_VER3</td>
			<td colspan="8" align="center">Build number</td>
		</tr>
	</table>
</details>

<details open>
	<summary>DCSEL=61 (CTRL = $7A): the blitter interface</summary>
	<table>
		<tr>
			<th>Addr</th>
			<th>Name</th>
			<th>Bit&nbsp;7</th>
			<th>Bit&nbsp;6</th>
			<th>Bit&nbsp;5</th>
			<th>Bit&nbsp;4</th>
			<th>Bit&nbsp;3</th>
			<th>Bit&nbsp;2</th>
			<th>Bit&nbsp;1</th>
			<th>Bit&nbsp;0</th>
		</tr>
		<tr>
			<td>$D109</td>
			<td>BLT_IFACE</td>
			<td colspan="8" align="center">Blitter interface version</td>
		</tr>
		<tr>
			<td>$D10A</td>
			<td>BLT_CAPS</td>
			<td align="center">-</td>
			<td align="center">LINE</td>
			<td align="center">LIST</td>
			<td align="center">DESKTOP</td>
			<td align="center">IRQ</td>
			<td align="center">COPY</td>
			<td align="center">PATTERN</td>
			<td align="center">BLIT</td>
		</tr>
		<tr>
			<td>$D10B</td>
			<td>BLT_NREGS</td>
			<td colspan="8" align="center">Number of blitter registers</td>
		</tr>
		<tr>
			<td>$D10C</td>
			<td>-</td>
			<td colspan="8" align="center">0</td>
		</tr>
	</table>
</details>

<details open>
	<summary>DCSEL=62 (CTRL = $7C): the family</summary>
	<table>
		<tr>
			<th>Addr</th>
			<th>Name</th>
			<th>Bit&nbsp;7</th>
			<th>Bit&nbsp;6</th>
			<th>Bit&nbsp;5</th>
			<th>Bit&nbsp;4</th>
			<th>Bit&nbsp;3</th>
			<th>Bit&nbsp;2</th>
			<th>Bit&nbsp;1</th>
			<th>Bit&nbsp;0</th>
		</tr>
		<tr>
			<td>$D109</td>
			<td>BLIT_ID0</td>
			<td colspan="8" align="center">'B' = $42</td>
		</tr>
		<tr>
			<td>$D10A</td>
			<td>BLIT_ID1</td>
			<td colspan="8" align="center">'L' = $4C</td>
		</tr>
		<tr>
			<td>$D10B</td>
			<td>BLIT_ID2</td>
			<td colspan="8" align="center">'I' = $49</td>
		</tr>
		<tr>
			<td>$D10C</td>
			<td>BLIT_ID3</td>
			<td colspan="8" align="center">'T' = $54</td>
		</tr>
	</table>
</details>

<details open>
	<summary>DCSEL=63 (CTRL = $7E), and every other DCSEL from 3 to 60: the release</summary>
	<table>
		<tr>
			<th>Addr</th>
			<th>Name</th>
			<th>Bit&nbsp;7</th>
			<th>Bit&nbsp;6</th>
			<th>Bit&nbsp;5</th>
			<th>Bit&nbsp;4</th>
			<th>Bit&nbsp;3</th>
			<th>Bit&nbsp;2</th>
			<th>Bit&nbsp;1</th>
			<th>Bit&nbsp;0</th>
		</tr>
		<tr>
			<td>$D109</td>
			<td>DC_VER0</td>
			<td colspan="8" align="center">'V' = $56</td>
		</tr>
		<tr>
			<td>$D10A</td>
			<td>DC_VER1</td>
			<td colspan="8" align="center">Major version (0)</td>
		</tr>
		<tr>
			<td>$D10B</td>
			<td>DC_VER2</td>
			<td colspan="8" align="center">Minor version (1)</td>
		</tr>
		<tr>
			<td>$D10C</td>
			<td>DC_VER3</td>
			<td colspan="8" align="center">Build number (2)</td>
		</tr>
	</table>
</details>

Writes with DCSEL = 3 to 63 have no effect. `FX_CTRL` (DCSEL=2) keeps only three bits of the VERA FX control register: **Transp. Writes**,
**16-bit Hop** and **4-bit Mode** (see [Video RAM access](#video-ram-access)). The cache, the cache fill and cycling, and the Addr1 Mode bits
are ignored and read as 0: ADDR1 is always in normal mode. At DCSEL=2 `$D10A-$D10C` return the release, like DCSEL=63.

## \$D10D-\$D11A

Layer 0 and layer 1. Identical to the VERA 48.0.1 (see [Layer 0/1 registers](#layer-01-registers)).

<table>
	<tr>
		<th>Addr</th>
		<th>Name</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>$D10D</td>
		<td>L0_CONFIG</td>
		<td colspan="2" align="center">Map Height</td>
		<td colspan="2" align="center">Map Width</td>
		<td align="center">T256C</td>
		<td align="center">Bitmap Mode</td>
		<td colspan="2" align="center">Color Depth</td>
	</tr>
	<tr>
		<td>$D10E</td>
		<td>L0_MAPBASE</td>
		<td colspan="8" align="center">Map Base Address (16:9)</td>
	</tr>
	<tr>
		<td>$D10F</td>
		<td>L0_TILEBASE</td>
		<td colspan="6" align="center">Tile Base Address (16:11)</td>
		<td align="center">Tile Height</td>
		<td align="center">Tile Width</td>
	</tr>
	<tr>
		<td>$D110</td>
		<td>L0_HSCROLL_L</td>
		<td colspan="8" align="center">H-Scroll (7:0)</td>
	</tr>
	<tr>
		<td>$D111</td>
		<td>L0_HSCROLL_H</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">H-Scroll (11:8)</td>
	</tr>
	<tr>
		<td>$D112</td>
		<td>L0_VSCROLL_L</td>
		<td colspan="8" align="center">V-Scroll (7:0)</td>
	</tr>
	<tr>
		<td>$D113</td>
		<td>L0_VSCROLL_H</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">V-Scroll (11:8)</td>
	</tr>
	<tr>
		<td>$D114</td>
		<td>L1_CONFIG</td>
		<td colspan="2" align="center">Map Height</td>
		<td colspan="2" align="center">Map Width</td>
		<td align="center">T256C</td>
		<td align="center">Bitmap Mode</td>
		<td colspan="2" align="center">Color Depth</td>
	</tr>
	<tr>
		<td>$D115</td>
		<td>L1_MAPBASE</td>
		<td colspan="8" align="center">Map Base Address (16:9)</td>
	</tr>
	<tr>
		<td>$D116</td>
		<td>L1_TILEBASE</td>
		<td colspan="6" align="center">Tile Base Address (16:11)</td>
		<td align="center">Tile Height</td>
		<td align="center">Tile Width</td>
	</tr>
	<tr>
		<td>$D117</td>
		<td>L1_HSCROLL_L</td>
		<td colspan="8" align="center">H-Scroll (7:0)</td>
	</tr>
	<tr>
		<td>$D118</td>
		<td>L1_HSCROLL_H</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">H-Scroll (11:8)</td>
	</tr>
	<tr>
		<td>$D119</td>
		<td>L1_VSCROLL_L</td>
		<td colspan="8" align="center">V-Scroll (7:0)</td>
	</tr>
	<tr>
		<td>$D11A</td>
		<td>L1_VSCROLL_H</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">V-Scroll (11:8)</td>
	</tr>
</table>

## \$D11B-\$D11F

<table>
	<tr>
		<th>Addr</th>
		<th>Name</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>$D11B</td>
		<td>BLT_INDEX</td>
		<td colspan="2" align="center">-</td>
		<td colspan="6" align="center">Blitter register index (5:0)</td>
	</tr>
	<tr>
		<td>$D11C</td>
		<td>BLT_DATA</td>
		<td colspan="8" align="center">Data of the indexed blitter register</td>
	</tr>
	<tr>
		<td>$D11D</td>
		<td>BLT_CTRL (Write only)</td>
		<td colspan="5" align="center">-</td>
		<td align="center">LISTGO</td>
		<td align="center">ABORT</td>
		<td align="center">GO</td>
	</tr>
	<tr>
		<td>$D11D</td>
		<td>BLT_STATUS (Read only)</td>
		<td align="center">BUSY</td>
		<td colspan="7" align="center">0</td>
	</tr>
	<tr>
		<td>$D11E</td>
		<td>SPI_DATA</td>
		<td colspan="8" align="center">Data</td>
	</tr>
	<tr>
		<td>$D11F</td>
		<td>SPI_CTRL</td>
		<td align="center">Busy</td>
		<td colspan="4" align="center">-</td>
		<td align="center">Auto-TX</td>
		<td align="center">Slow clock</td>
		<td align="center">Select</td>
	</tr>
</table>

`$D11B-$D11D` are the blitter window (they were AUDIO_CTRL, AUDIO_RATE and AUDIO_DATA), described in [Blitter](#blitter).
`SPI_DATA` and `SPI_CTRL` are as in the VERA 48.0.1 (see [SPI controller](#spi-controller)).

# Discovery

Software can ask which bitstream is on the card and what it can do, in the same style as the version frame of the stock VERA.
Select a frame with DCSEL (write `CTRL`), read `$D109-$D10C`, write `CTRL = 0`.

| DCSEL (CTRL) | `$D109`, `$D10A`, `$D10B`, `$D10C` | Meaning |
| --- | --- | --- |
| 63 (`$7E`) | `'V'`, major, minor, build | Release of the bitstream. blit-0.1 reads `'V', 0, 1, 2`. The stock firmware reads 47 or 48 as major. |
| 62 (`$7C`) | `'B'`, `'L'`, `'I'`, `'T'` | The family. A stock VERA reads its own `'V'`, major, minor, build here: the first byte tells the two apart. |
| 61 (`$7A`) | iface, caps, nregs, 0 | `iface` = version of the blitter interface (it grows at every incompatible change of the blitter registers: a driver written for iface 1 must refuse iface 2). `caps` = what is built in. `nregs` = number of blitter registers (indexes `0..nregs-1`). |

blit-0.1 reads: `iface` = 1, `caps` = `$7F`, `nregs` = 23.

| caps bit | Value | Name (`vera_detect.h`) | Meaning |
| ---: | ---: | --- | --- |
| 0 | `$01` | `VERA_BLIT_CAP_BLIT` | blitter at `$D11B-$D11D` |
| 1 | `$02` | `VERA_BLIT_CAP_PATTERN` | 8x8 pattern source |
| 2 | `$04` | `VERA_BLIT_CAP_COPY` | copy with shift, ROP and REVX |
| 3 | `$08` | `VERA_BLIT_CAP_IRQ` | blit-done interrupt (IEN/ISR bit 3) |
| 4 | `$10` | `VERA_BLIT_CAP_DESKTOP` | the power-on desktop; BUSY until it is painted |
| 5 | `$20` | `VERA_BLIT_CAP_LIST` | command lists (`LISTGO`) |
| 6 | `$40` | `VERA_BLIT_CAP_LINE` | oblique lines (`MODE` bits 3 and 4) |

Rules for whoever changes the bitstream: every build with a different behavior raises *build* (or *minor*), an incompatible change of the
blitter registers raises *iface*, a new function adds a caps bit (and raises *nregs* if it adds registers).

From C (`vera-tests/vera_detect.h`):

```c
#include "vera_detect.h"

vera_ident_t id;
if (vera_detect_blit(&id)) {                      /* selects the card; only the BLIT family */
    if (id.iface != 1) { /* a newer interface: do not touch the blitter */ }
    if (id.caps & VERA_BLIT_CAP_LINE) { /* oblique lines are available */ }
}
```

`vera_identify()` fills a `vera_ident_t` (family, release, iface, caps, nregs), `vera_detect_blit()` accepts only the BLIT family and
`vera_detect_any()` tells the stock VERA from this one. The original `vera_detect()` refuses blit-0.1 (major < 47): the programs that use it want the FX.

# VRAM address space layout

| Address range      | Description                 |
| ------------------ | --------------------------- |
| \$0:0000 - \$1:F9FF | Video RAM                  |
| \$1:FA00 - \$1:FBFF | Palette                    |
| \$1:FC00 - \$1:FFFF | Sprite attributes          |

The area `$1:F9C0-$1:F9FF` held the PSG registers in the VERA 48.0.1. Here it is **normal video RAM**, and nibble writes,
4-bit mode and transparent writes work there too.

After reset the VRAM holds the power-on desktop in `$0:0000-$0:95FF` (38400 bytes: 640x480 at 1 bpp, 80 bytes per row);
everything else is undefined until it is written. The palette and the sprite attribute RAM are separate memories that are written **only** through DATA0/DATA1:
the blitter works on the video RAM and does not change them (do not aim a blit above `$1:F9FF`).
As in the VERA 48.0.1, the registers in `$1:FA00-$1:FFFF` are actually write-only; reading back the same addresses returns the last value sent by the host,
so initialize them before use.

# Video RAM access

The video RAM (VRAM) isn't directly accessible on the CPU bus. VERA only exposes an address space of 32 bytes to the CPU as described in the section [Registers](#registers). To access the VRAM (which is 128kB in size) an indirection mechanism is used. First the address to be accessed needs to be set (ADDRx_L/ADDRx_M/ADDRx_H) and then the data on that VRAM address can be read from or written to via the DATA0/1 register. To make accessing the VRAM more efficient an auto-increment mechanism is present.

There are 2 data ports to the VRAM, DATA0 and DATA1. The address and increment associated with the data port is specified in ADDRx_L/ADDRx_M/ADDRx_H. These 3 registers are multiplexed using the ADDRSEL bit in the CTRL register. When ADDRSEL = 0, ADDRx_L/ADDRx_M/ADDRx_H become ADDR0_L/ADDR0_M/ADDR0_H. When ADDRSEL = 1, they become ADDR1_L/ADDR1_M/ADDR1_H.

By setting the 'Address Increment' field in ADDRx_H, the address will be incremented after each access to the data register. The increment register values and corresponding increment amounts are shown in the following table:

| Register value | Increment amount |
| -------------: | ---------------: |
| 0              | 0                |
| 1              | 1                |
| 2              | 2                |
| 3              | 4                |
| 4              | 8                |
| 5              | 16               |
| 6              | 32               |
| 7              | 64               |
| 8              | 128              |
| 9              | 256              |
| 10             | 512              |
| 11             | 40               |
| 12             | 80               |
| 13             | 160              |
| 14             | 320              |
| 15             | 640              |

Setting the **DECR** bit will decrement instead of increment by the value set by the 'Address Increment' field.
The increments 40 and 80 are the bytes of a row of a 1 bpp bitmap 320 and 640 pixels wide: with an
increment of 80, `DATA0` walks down a column of bytes of the desktop.

Three small features of the VERA FX remain; they are enabled by `FX_CTRL` (DCSEL=2, `$D109`) and behave as in [Chapter 10](X16%20Reference%20-%2010%20-%20VERA%20FX%20Reference.md#chapter-10-vera-fx-reference):

* **Transparent writes** (bit 7): a write of zero through DATA0/DATA1 leaves the byte (the nibble in 4-bit mode) intact. It applies to the video RAM, not to the palette or the sprite attributes.
* **4-bit mode** (bit 2) with the **Nibble Address** and **Nibble Increment** bits of ADDRx_H: writes address a nibble, and with an Address Increment of 0 the address can step by half a byte (and by half a byte backwards with DECR).
* **16-bit hop** (bit 3): with ADDR1's increment set to 4 the address alternates +1 and +3; with 320, +1 and +319. Writing ADDRx_L restarts the alternation. Other increments, and negative ones, do not hop.

The address logic (`addr_data.v`) is compared cycle by cycle with the one of the VERA 48.0.1 on 600,000 random accesses.

# Reset

* A power-up, or writing 1 to **Reset** in **CTRL**, makes the FPGA configure itself again. All registers get their reset values and the palette RAM its default values.
  For about 100 ms after that the bus is not driven.
* The Atari RESET does not reach the VERA.

State after the reset, once the desktop has been painted (see [Power-on desktop](#power-on-desktop)):

| What | Value |
| --- | --- |
| `DC_VIDEO` | `$11`: layer 0 on, VGA output on (layer 1 and sprites off). It reads 0 until the desktop has been painted, unless the CPU wrote it. |
| `L0_CONFIG`, `L0_TILEBASE` | `$04`, `$01`: bitmap mode, 1 bpp, 640 pixels wide, bitmap at VRAM 0 |
| scroll, palette offset | 0 |
| layer 1 | all registers 0 (disabled) |
| `DC_HSCALE`, `DC_VSCALE` | 128 (1:1) |
| `DC_BORDER` | 0 |
| `DC_HSTART`, `DC_HSTOP`, `DC_VSTART`, `DC_VSTOP` | 0, 640, 0, 480: the whole screen |
| `IEN`, `ISR` | 0 |
| palette | the default palette of the VERA: 0 black, 1 white, 2 red... (16 colors like the C64, a gray ramp, then hues) |
| VRAM `$0:0000-$0:95FF` | the gray desktop |
| the blitter registers | the values left by the desktop (see below): **always write all the registers a blit uses** |

# Power-on desktop

After the reset the card shows, without any software, the gray screen of the Macintosh System 6/7: a **50% checkerboard** (the pixel at x, y is on when x + y is even), white and black, at 640x480 and 1 bpp, in `$0:0000-$0:95FF`. The resolution does not change: it is the one of the 1 bpp bitmap of GEOS, and
the gray lives in the same VRAM where GEOS draws windows and icons over it.

It is painted by the blitter itself: a small state machine (`boot_desktop.v`) makes the same writes a CPU would make to the blitter window and starts two constant fills,
`$AA` on the even rows (DST 0, DPITCH 160, 240 rows) and `$55` on the odd rows (DST 80). It takes about **2.4 ms**, less than a frame. Only then layer 0 and the VGA output are
turned on, so the screen never shows the random memory of the power-up.

* While the desktop is painted, **BUSY** (bit 7 of `$D11D`) reads 1, including between the two fills, and CPU writes to the blitter window are ignored. Software that uses the blitter, or writes the VRAM `$0:0000-$0:95FF`, waits for BUSY = 0 as it does before every blit.
* The two fills raise **no** blit-done interrupt.
* If the CPU writes `DC_VIDEO` (DCSEL=0, `$D109`) before the desktop is finished, the desktop turns nothing on any more: what the CPU wrote stays.
* A program that changes mode (text, tiles, sprites) can leave the desktop in VRAM or overwrite it; it uses nothing but those 38400 bytes.

# Interrupts

Interrupts are generated for the interrupt sources set in the lower 4 bits of **IEN**. **ISR** indicates the interrupts that have occurred. Writing a 1 to one of the lower 4 bits in **ISR** clears that interrupt status.

| Bit | Name | When |
| ---: | --- | --- |
| 0 | VSYNC | start of the vertical blank (line 480), 59.94 Hz |
| 1 | LINE | the raster reaches the line in **IRQ_LINE** |
| 2 | SPRCOL | sprites collided (the bits 7:4 of **ISR** tell which groups) |
| 3 | **BLIT** | a blit or a list has finished. It was **AFLOW** (audio FIFO) in the VERA 48.0.1 |

**IRQ_LINE** (write only) specifies at which line the **LINE** interrupt is generated; bit 8 of this value is in **IEN** (bit 7). **SCANLINE** (read only) is the line being sent to the screen: 0 on the first visible line and 479 on the last; bit 8 is in **IEN** (bit 6).
The upper 4 (read only) bits of **ISR** contain the [sprite collisions](#sprite-collisions).

The status bits are set whether or not the source is enabled in **IEN**; the IRQ pin of the board is `ISR & IEN != 0` (active low, level triggered). So a program can poll `ISR` without enabling the interrupt, and an interrupt that stays enabled must be acknowledged.

**BLIT**: set when a blit started by **GO** ends, or when a list started by **LISTGO** reaches its **END**. It is *not* set by an **ABORT**, by the blits inside a list, or by the two fills of the power-on desktop.

> **Note for software.** The IRQ hook of `vera-tests/vera_irq.s` (see `Documentation/VERA-IRQ.md`) was written for the VERA 48.0.1 and knows bit 3 as **AFLOW**: it masks it in **IEN** and does not acknowledge it.
> On blit-0.1 that gives one blit-done interrupt and then a masked source with **ISR** bit 3 still set. A program that wants the blit interrupt writes `$08` to **ISR** itself, or extends the hook.

# Display composer

The display composer is responsible for combining the output of the 2 layer renderers and the sprite renderer into the image that is sent to the video output.

The video output mode is selected with **Output Mode** in **DC_VIDEO**:

| Output Mode | Description |
| ----------: | ----------- |
| 1           | VGA output (640x480, 59.94 Hz) |
| 0, 2, 3     | Video disabled. 2 and 3 were NTSC and RGB 15 kHz: they do not exist here |

Bits 3 and 2 of **DC_VIDEO** (interlace and chroma disable in the official VERA) are ignored and read 0, and so is bit 7 (**Current Field**: there are no fields without the composite output).

Setting **Layer0 Enable** / **Layer1 Enable** / **Sprites Enable** respectively enables output from layer 0, layer 1 and the sprite renderer.

**DC_HSCALE** and **DC_VSCALE** set the fractional scaling factor of the active part of the display. 128 outputs 1 output pixel for every input pixel, 64 outputs 2.

**DC_BORDER** is the palette index used for the non-active area of the screen.

**DC_HSTART**/**DC_HSTOP** and **DC_VSTART**/**DC_VSTOP** determine the active part of the screen, in the native 640x480 space (HSTART=0, HSTOP=640, VSTART=0, VSTOP=480 is the whole screen). The lower 2 bits of the horizontal values and the lower bit of the vertical ones are not available: horizontally in steps of 4 pixels, vertically of 2.

**DC_VER0-3** (DCSEL=63): see [Discovery](#discovery). If **DC_VER0** is `$56` ('V') the other three are major, minor and build.

# Layer 0/1 registers

The two layers have the same features and are identical to the ones of the VERA 48.0.1 (the test `layers` compares `layer_renderer.v` with a copy of the original: same pixels, and never more clocks per line).

**Map Base Address** gives the base address of the tile map (bits 16:9 of the address: a multiple of 512 bytes). **Tile Base Address** gives the base address of the tile data (bits 16:11: a multiple of 2048 bytes).

**H-Scroll** (0-4095): increasing the value moves the picture to the left. **V-Scroll** (0-4095): increasing it moves the picture up. Hardware scrolling is only possible in tile mode; in bitmap mode these registers do not scroll, and **H-Scroll (11:8)** is the palette offset of the bitmap.

**Map Width**, **Map Height**: 0 = 32 tiles, 1 = 64, 2 = 128, 3 = 256. **Tile Width**, **Tile Height**: 0 = 8 pixels, 1 = 16 pixels.

### Layer display modes

The mode is selected by **T256C**, **Bitmap Mode** and **Color Depth** (0 = 1 bpp, 1 = 2 bpp, 2 = 4 bpp, 3 = 8 bpp) in Lx_CONFIG. **Bitmap Mode** = 0 is tile mode, 1 is bitmap mode.

#### Tile mode 1 bpp (16 color text mode)

**T256C** = 0. **MAP_BASE** points to a tile map with entries of 2 bytes:

<table>
	<tr>
		<th>Offset</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>0</td>
		<td colspan="8" align="center">Character index</td>
	</tr>
	<tr>
		<td>1</td>
		<td colspan="4" align="center">Background color</td>
		<td colspan="4" align="center">Foreground color</td>
	</tr>
</table>

**TILE_BASE** points to the tile data. Each bit is one pixel: set = foreground color, clear = background color.

#### Tile mode 1 bpp (256 color text mode)

**T256C** = 1. Map entries of 2 bytes:

<table>
	<tr>
		<th>Offset</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>0</td>
		<td colspan="8" align="center">Character index</td>
	</tr>
	<tr>
		<td>1</td>
		<td colspan="8" align="center">Foreground color</td>
	</tr>
</table>

Each bit is one pixel: set = foreground color, clear = color 0 (transparent).

#### Tile mode 2/4/8 bpp

Map entries of 2 bytes:

<table>
	<tr>
		<th>Offset</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>0</td>
		<td colspan="8" align="center">Tile index (7:0)</td>
	</tr>
	<tr>
		<td>1</td>
		<td colspan="4" align="center">Palette offset</td>
		<td align="center">V-flip</td>
		<td align="center">H-flip</td>
		<td colspan="2" align="center">Tile index (9:8)</td>
	</tr>
</table>

Each pixel in the tile data is a color index of 0-3 (2 bpp), 0-15 (4 bpp) or 0-255 (8 bpp), modified by the palette offset: index 0 (transparent) and 16-255 are unchanged; 1-15 get 16 x palette offset added; **T256C** makes bit 7 of the index 1. 2 bpp packs 4 pixels per byte and 4 bpp packs 2; bit 7 is the leftmost pixel.

#### Bitmap mode 1/2/4/8 bpp

**MAP_BASE** is not used; **TILE_BASE** points to the bitmap. **Tile Width** gives the width: 0 = 320 pixels, 1 = 640 pixels. The palette offset (in **H-Scroll (11:8)**) and **T256C** modify the color indexes as in tile mode.

**The 1 bpp bitmap at 640 pixels is the screen of the blitter**: a set bit is color index 1 (white in the default palette), a clear bit is index 0 (black); pixel *x* of a row is bit `7 - (x & 7)` of byte `x >> 3`; the rows follow each other, 80 bytes apart. This is the layout all the blitter operations assume.

# SPI controller

VERA contains a built-in SPI controller, connected to the SD card connector (and to the flash that holds the bitstream). Identical to the VERA 48.0.1.

An SPI transfer clocks one byte out to the slave and one byte in, one bit at a time. The **Slow Clock** bit selects the speed: 0 = 12.5 MHz, 1 = about 390 kHz (the SD card initialization wants less than 400 kHz). A transfer starts by writing **SPI_DATA**; **Busy** is set while it runs; when it is over the received byte is read from **SPI_DATA**. **Select** = 1 asserts the chip select (logic 0), 0 releases it. If **Auto-TX** is set, reading **SPI_DATA** also starts a new transfer (it sends `$FF`), which is handy to read many consecutive bytes.

# Palette

The palette translates 8-bit color indexes into 12-bit output colors. 256 entries of 2 bytes:

<table>
	<tr>
		<th>Offset</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>0</td>
		<td colspan="4" align="center">Green</td>
		<td colspan="4" align="center">Blue</td>
	</tr>
	<tr>
		<td>1</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">Red</td>
	</tr>
</table>

At reset the palette holds the default palette of the VERA (color indexes 0-15 similar to the C64, 16-31 a gray ramp, 32-255 hues, saturations and brightnesses). Index 0 is black and index 1 is white, which is what the 1 bpp desktop uses.
The palette RAM is written through DATA0/DATA1 at VRAM `$1:FA00-$1:FBFF`.

# Sprite attributes

128 entries of 8 bytes at VRAM `$1:FC00-$1:FFFF`, written through DATA0/DATA1:

<table>
	<tr>
		<th>Offset</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>0</td>
		<td colspan="8" align="center">Address (12:5)</td>
	</tr>
	<tr>
		<td>1</td>
		<td align="center">Mode</td>
		<td colspan="3" align="center">-</td>
		<td colspan="4" align="center">Address (16:13)</td>
	</tr>
	<tr>
		<td>2</td>
		<td colspan="8" align="center">X (7:0)</td>
	</tr>
	<tr>
		<td>3</td>
		<td colspan="6" align="center">-</td>
		<td colspan="2" align="center">X (9:8)</td>
	</tr>
	<tr>
		<td>4</td>
		<td colspan="8" align="center">Y (7:0)</td>
	</tr>
	<tr>
		<td>5</td>
		<td colspan="6" align="center">-</td>
		<td colspan="2" align="center">Y (9:8)</td>
	</tr>
	<tr>
		<td>6</td>
		<td colspan="4" align="center">Collision mask</td>
		<td colspan="2" align="center">Z-depth</td>
		<td align="center">V-flip</td>
		<td align="center">H-flip</td>
	</tr>
	<tr>
		<td>7</td>
		<td colspan="2" align="center">Sprite height</td>
		<td colspan="2" align="center">Sprite width</td>
		<td colspan="4" align="center">Palette offset</td>
	</tr>
</table>

| Mode | Description |
| ---- | ----------- |
| 0    | 4 bpp       |
| 1    | 8 bpp       |

| Z-depth | Description                           |
| ------- | ------------------------------------- |
| 0       | Sprite disabled                       |
| 1       | Sprite between background and layer 0 |
| 2       | Sprite between layer 0 and layer 1    |
| 3       | Sprite in front of layer 1            |

| Sprite width / height | Description |
| --------------------- | ----------- |
| 0                     | 8 pixels    |
| 1                     | 16 pixels   |
| 2                     | 32 pixels   |
| 3                     | 64 pixels   |

**Rendering priority**: sprites are rendered in ascending order in memory. If a pixel has already been rendered by a sprite with a given Z-depth, it is not rendered again by another sprite with the same Z-depth; a higher Z-depth overwrites. **Palette offset** works as with the layers.
The image of a sprite is a plain bitmap in VRAM (an 8x8 or 16x16 4 bpp sprite is a mouse cursor with a software shape: change the shape by changing the *Address* field, 2 bytes).

### Sprite collisions

At the start of the vertical blank, **Collisions** in **ISR** (bits 7:4) is updated with the groups of sprites that collided. If it is not 0 the **SPRCOL** interrupt is set. Collisions are detected only on the lines that are rendered.

# Video pipeline

The active area of the screen consists of these layers, rendered from bottom to top by the display composer:

* Sprite, if Z=3 *(top)*
* Layer 1
* Sprite, if Z=2
* Layer 0
* Sprite, if Z=1
* The color of palette index 0, black by default *(bottom)*

If a pixel of a layer is transparent (palette index 0), or the whole layer is hidden (**DC_VIDEO**), the output is what is visible in the layers below.

The 128 sprites are rendered to a double scanline buffer, as in the VERA 48.0.1. One scanline is sent to the VGA port in 800 clock cycles, and the deadline for rendering all the sprite pixels for the next scan-out is 798 cycles. Rendering can be interrupted by the CPU and the layer renderers accessing the VRAM; **the blitter has the lowest priority** and never delays the video.
The sprite finder takes **3 cycles per sprite index** (the original 1), to make the timing close; the image is identical, and 128 empty sprites cost 384 cycles of the 798.
The output stage has one more register and the syncs are delayed by one more clock: the pixels, HSYNC and VSYNC move together, so the picture on the VGA pins is the same.

# Blitter

The blitter is a master of the video RAM of the **lowest priority**: the CPU, the layers and the sprites always go first. It works on bytes of a 1 bpp bitmap, writes one byte at a time (a whole 32-bit word in the fills) and reads the destination only when it needs to (a ROP that uses it, or a border byte with a partial mask). It cannot read the CPU's memory: its only source is the VRAM.

## The register window

The blitter has 23 registers, reached through a window of three bus registers:

| Register | Function |
| --- | --- |
| `BLT_INDEX` (`$D11B`) | Index of the blitter register (6 bits). Write to select; read to see it. It is stepped by every access to `BLT_DATA`, and wraps at 64. |
| `BLT_DATA` (`$D11C`) | Data of the indexed register (read and write). Every read **and** every write steps `BLT_INDEX` by 1, so the registers 0, 1, 2... are loaded by writing `BLT_INDEX` once and `BLT_DATA` many times. |
| `BLT_CTRL` (`$D11D`) | Write: bit 0 **GO**, bit 1 **ABORT**, bit 2 **LISTGO**. Read: bit 7 **BUSY** (the other bits read 0). |

* **GO** starts a rectangle blit or a line with the registers as they are. **LISTGO** starts a command list. Bit 2 counts only when bit 0 is 0: write `$04` for LISTGO.
* **BUSY** is 1 from GO/LISTGO until the blit or the list has finished, and from the reset until the power-on desktop is painted.
* While BUSY is 1 **all the writes to the window are ignored**: `BLT_DATA`, `BLT_INDEX`, GO and LISTGO. Only **ABORT** is accepted at any time (but not while the power-on desktop is painted). Registers that are read while BUSY (`BLT_DATA`) show the register file, but during a list `BLT_INDEX` belongs to the list.
* **ABORT** stops the blitter at once. The VRAM keeps the pixels written so far, the registers keep their values, and there is no interrupt. The next GO starts from the beginning.
* Registers keep their values from one blit to the next, so a sequence of similar blits changes only the registers that differ. After a reset they hold what the desktop left: **write every register a blit uses**.
* Reading a register returns the value that is stored: the bits that do not exist read 0 (for instance `DBIT` reads in bits 2:0, `PAT_L` bits 2:0 read 0). Indexes above 22 read 0 and ignore writes.

## Registers

<table>
	<tr>
		<th>Index</th>
		<th>Name</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>00</td>
		<td>DST_L</td>
		<td colspan="8" align="center">DST (7:0)</td>
	</tr>
	<tr>
		<td>01</td>
		<td>DST_M</td>
		<td colspan="8" align="center">DST (15:8)</td>
	</tr>
	<tr>
		<td>02</td>
		<td>DST_H</td>
		<td colspan="7" align="center">-</td>
		<td align="center">DST (16)</td>
	</tr>
	<tr>
		<td>03</td>
		<td>DBIT</td>
		<td colspan="5" align="center">-</td>
		<td colspan="3" align="center">Destination bit (2:0)</td>
	</tr>
	<tr>
		<td>04</td>
		<td>SRC_L</td>
		<td colspan="8" align="center">SRC (7:0)</td>
	</tr>
	<tr>
		<td>05</td>
		<td>SRC_M</td>
		<td colspan="8" align="center">SRC (15:8)</td>
	</tr>
	<tr>
		<td>06</td>
		<td>SRC_H</td>
		<td colspan="7" align="center">-</td>
		<td align="center">SRC (16)</td>
	</tr>
	<tr>
		<td>07</td>
		<td>SBIT</td>
		<td colspan="5" align="center">-</td>
		<td colspan="3" align="center">Source bit (2:0)</td>
	</tr>
	<tr>
		<td>08</td>
		<td>DPITCH_L</td>
		<td colspan="8" align="center">DPITCH (7:0)</td>
	</tr>
	<tr>
		<td>09</td>
		<td>DPITCH_H</td>
		<td colspan="8" align="center">DPITCH (15:8), signed</td>
	</tr>
	<tr>
		<td>0A</td>
		<td>SPITCH_L</td>
		<td colspan="8" align="center">SPITCH (7:0)</td>
	</tr>
	<tr>
		<td>0B</td>
		<td>SPITCH_H</td>
		<td colspan="8" align="center">SPITCH (15:8), signed</td>
	</tr>
	<tr>
		<td>0C</td>
		<td>WM1_L</td>
		<td colspan="8" align="center">Width - 1 (7:0)</td>
	</tr>
	<tr>
		<td>0D</td>
		<td>WM1_H</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">Width - 1 (11:8)</td>
	</tr>
	<tr>
		<td>0E</td>
		<td>HM1_L</td>
		<td colspan="8" align="center">Height - 1 (7:0)</td>
	</tr>
	<tr>
		<td>0F</td>
		<td>HM1_H</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">Height - 1 (11:8)</td>
	</tr>
	<tr>
		<td>10</td>
		<td>ROP</td>
		<td colspan="4" align="center">-</td>
		<td colspan="4" align="center">ROP (3:0)</td>
	</tr>
	<tr>
		<td>11</td>
		<td>MODE</td>
		<td colspan="3" align="center">-</td>
		<td align="center">YMAJ</td>
		<td align="center">LINE</td>
		<td align="center">REVX</td>
		<td colspan="2" align="center">Source</td>
	</tr>
	<tr>
		<td>12</td>
		<td>K</td>
		<td colspan="8" align="center">Constant byte</td>
	</tr>
	<tr>
		<td>13</td>
		<td>PAT_L</td>
		<td colspan="5" align="center">PAT (7:3)</td>
		<td colspan="3" align="center">0</td>
	</tr>
	<tr>
		<td>14</td>
		<td>PAT_M</td>
		<td colspan="8" align="center">PAT (15:8)</td>
	</tr>
	<tr>
		<td>15</td>
		<td>PAT_H</td>
		<td colspan="7" align="center">-</td>
		<td align="center">PAT (16)</td>
	</tr>
	<tr>
		<td>16</td>
		<td>PHASE</td>
		<td colspan="5" align="center">-</td>
		<td colspan="3" align="center">Pattern phase (2:0)</td>
	</tr>
</table>

| Index | Register | Function |
| --- | --- | --- |
| 00-02 | `DST` (17 bits) | VRAM byte address of the first byte of the first row of the destination |
| 03 | `DBIT` (0-7) | pixel in that first byte: 0 = the leftmost (bit 7), 7 = the rightmost (bit 0) |
| 04-07 | `SRC`, `SBIT` | the same for the source |
| 08-09 | `DPITCH` | bytes from a destination row to the next one, **signed** (16 bits two's complement; negative goes up) |
| 0A-0B | `SPITCH` | the same for the source rows |
| 0C-0D | `WM1` (12 bits) | width in pixels **minus 1**: `x1 - x0` with the inclusive coordinates of GEOS. Up to 4096 pixels |
| 0E-0F | `HM1` (12 bits) | height in rows **minus 1**. Up to 4096 rows |
| 10 | `ROP` (4 bits) | raster operation: result = `ROP[{src, dst}]` (see below) |
| 11 | `MODE` | bits 1:0 source; bit 2 `REVX`; bit 3 `LINE`; bit 4 `YMAJ` |
| 12 | `K` | the constant byte |
| 13-15 | `PAT` | VRAM address of the 8 bytes of the pattern, a multiple of 8 (the 3 low bits of `PAT_L` read and write as 0) |
| 16 | `PHASE` (0-7) | pattern row used by the first row |

**MODE, bits 1:0 (source):** 0 = the constant byte `K`; 1 = the 8x8 pattern; 2 and 3 = copy from the VRAM (`SRC`, `SBIT`, `SPITCH`).
**REVX** = 1 processes the bytes of each row from the last to the first (the rows still follow the order given by the pitches); `DST` and `SRC` always address the first (leftmost) byte of a row.
**LINE** and **YMAJ**: see [Oblique lines](#oblique-lines).

## Raster operations

Each destination pixel becomes `ROP[{src, dst}]`: bit 0 of ROP is the result for src 0 and dst 0, bit 1 for src 0 and dst 1, bit 2 for src 1 and dst 0, bit 3 for src 1 and dst 1. The pixels outside the rectangle are never changed.

| ROP | Operation | ROP | Operation |
| :---: | --- | :---: | --- |
| `0` | clear (all 0) | `8` | dst AND src |
| `1` | NOR | `9` | XNOR |
| `2` | dst AND NOT src | `A` | dst (no change) |
| `3` | NOT src | `B` | dst OR NOT src |
| `4` | src AND NOT dst | `C` | **src (copy)** |
| `5` | NOT dst (invert) | `D` | src OR NOT dst |
| `6` | dst XOR src | `E` | dst OR src |
| `7` | NAND | `F` | set (all 1) |

A constant fill with `ROP = C` writes `K` over the rectangle; with `E` it ORs, with `6` it inverts the pixels where `K` is 1 (the inversion of a selection), with `0`/`F` it clears/sets regardless of the source.

## Sources

**Constant byte** (`MODE` = 0): `K` is aligned to the *screen* bytes, not to the rectangle: the pixel in column *x* uses bit `7 - (x & 7)` of `K`, as the patterns of GEOS. `K = $FF` is a solid color, `K = $AA` a gray.

**Pattern** (`MODE` = 1): 8 bytes in the VRAM at `PAT`. The row *r* of the rectangle (*r* = 0 for the first row processed) uses the pattern byte `(PHASE + r) & 7`, aligned to the screen bytes like `K`. For GEOS, give `PHASE = y0 & 7` so the pattern stays fixed on the screen. The pattern row advances with each row processed, also when `DPITCH` is negative.

**Copy** (`MODE` = 2 or 3): the pixels come from the rectangle at `SRC`/`SBIT` with `SPITCH`. A copy shifts by `SBIT - DBIT` bits with a funnel between adjacent bytes; the border masks leave the pixels outside the rectangle intact. The blitter never reads the same source byte twice, and reads one more source byte at the borders (it does not change what is written).

**Overlapping rectangles.** If the destination and the source overlap and the destination is **after** the source in memory, use `REVX = 1`, give `DST` and `SRC` of the **last** row, and **negative** `DPITCH` and `SPITCH`; otherwise (the destination is before the source) go forward as usual. The rows of the destination must not overlap each other (`|DPITCH|` at least the bytes of a row).

## Oblique lines

`MODE` bit 3 (**LINE**) draws a Bresenham line of `HM1 + 1` pixels, one pixel after the other. The blitter runs the rectangle logic for each pixel, one pixel wide and one row high, so any **ROP** works, and the source is the constant `K` (the pattern and copy sources do not exist in a line).

| Register | In a line |
| --- | --- |
| `DST`, `DBIT` | the first pixel |
| `HM1` = **L** | steps of the major axis (the line has L + 1 pixels) |
| `SPITCH` (bits 9:0) = **M** | steps of the minor axis, `0 <= M <= L` |
| `WM1` | **must be 0** |
| `DPITCH` | bytes per step in y (signed: negative goes up) |
| `MODE` bit 2 `REVX` | x steps go to the left instead of to the right |
| `MODE` bit 4 `YMAJ` | 0: x is the major axis; 1: y is the major axis |
| `ROP`, `K` | as in a fill; the pixel in column *x* uses bit `7 - (x & 7)` of `K` (`$FF` = a solid line, other values give a dotted line locked to the screen columns) |

* **YMAJ = 0**: each step moves one pixel in x (right, or left with `REVX`); the minor axis is y, `DPITCH` bytes per minor step. **YMAJ = 1**: each step moves one row in y by `DPITCH`; the minor axis is x, one pixel per minor step.
* Bresenham: at the start `err = L >> 1`; per step `err += M`, and when `err >= L`, `err -= L` and the minor axis steps too. So `M = 0` is a horizontal (or vertical) line, `M = L` a diagonal one.
* **L and M are 10 bits** (up to 1023; a 640x480 screen needs 639). Bits 11:10 of `HM1` must be 0; bits 15:10 of `SPITCH` are ignored.
* A line changes **no register**: a list can draw many lines changing only `DST`/`DBIT`, `HM1` and `SPITCH`.
* A line takes about 16 clocks (0.64 us) per pixel.

All the eight directions come from the combinations of `REVX`, `YMAJ` and the sign of `DPITCH`: a line going up and to the right with x as the major axis has `YMAJ = 0`, `REVX = 0`, `DPITCH` negative.

## Command lists

`LISTGO` (`BLT_CTRL` bit 2) makes the blitter read **entries of 4 bytes** from the VRAM, starting at the address in `DST` (word aligned: the 2 low bits are ignored), and play them as if a CPU wrote the registers. The CPU prepares a sequence of blits in the VRAM and starts all of it with one write.

<table>
	<tr>
		<th>Byte</th>
		<th>Name</th>
		<th>Bit&nbsp;7</th>
		<th>Bit&nbsp;6</th>
		<th>Bit&nbsp;5</th>
		<th>Bit&nbsp;4</th>
		<th>Bit&nbsp;3</th>
		<th>Bit&nbsp;2</th>
		<th>Bit&nbsp;1</th>
		<th>Bit&nbsp;0</th>
	</tr>
	<tr>
		<td>0</td>
		<td>Flags and index</td>
		<td align="center">GO</td>
		<td align="center">END</td>
		<td colspan="6" align="center">Blitter register index (5:0)</td>
	</tr>
	<tr>
		<td>1</td>
		<td>Data</td>
		<td colspan="8" align="center">Data written to the register</td>
	</tr>
	<tr>
		<td>2</td>
		<td>-</td>
		<td colspan="8" align="center">Reserved (ignored)</td>
	</tr>
	<tr>
		<td>3</td>
		<td>-</td>
		<td colspan="8" align="center">Reserved (ignored)</td>
	</tr>
</table>

An entry is executed in this order:

1. the data is written to the blitter register with the given index (an index above 22 writes nothing: use 63 for an entry that only has flags);
2. if **GO**: a blit is started with the current registers and the list waits for its end. A `MODE` written by the entry itself counts for that blit (so a line or a fill can start from the entry that selects it);
3. if **END**: the list stops, **BUSY** goes to 0 and the blit-done interrupt is raised.

The next entry is the next 4 bytes. A list **without END** goes on reading the VRAM (wrapping at 128 KB) until it is aborted.

* The list can write the registers 0-22 only; it cannot start another list. It changes the registers (`DST` too), and when it finishes they hold what the list wrote last.
* `BLT_INDEX` is left at the index of the last entry.
* BUSY is 1 for the whole list, the CPU can do other things (writes to the window are ignored, **ABORT** stops the list). The blits of the list raise no interrupt: only the END does.
* The list is read from the VRAM through the same port as the blits; do not let a blit of the list overwrite the entries that follow it.
* A GO entry with `LINE` set draws a line, so a list can draw polylines and window frames without the CPU.

## Timing

Simulated at 25 MHz with a few percent of the RAM cycles taken by the video (a 1 MHz CPU needs about 0.5 s for a full-screen operation by itself):

| Operation | Time |
| --- | --- |
| Fill the 640x480 screen, solid color | 2.3 ms |
| Fill the screen with an 8x8 pattern | 2.4 ms |
| Invert (XOR) the screen | 9.6 ms |
| Copy 640x400, byte aligned | 6.7 ms |
| Copy 640x400, shifted by 3 bits | 8.0 ms (one more clock per byte for the funnel) |
| Scroll 4 rows of 600x300 (aligned) | 4.7 ms |
| XOR a 200x100 rectangle | 0.64 ms |
| 8x16 glyph (OR) | 13 us |
| 16x16 icon with shift | 18 us |
| Line of 480 pixels (y major) | 0.31 ms |
| Line of 640 pixels (horizontal or 45 degrees) | 0.41 ms |
| List of 16 glyphs 8x16, one entry each | 0.21 ms (13.4 us per glyph: the list costs almost nothing) |

The numbers go up when the layers use more of the VRAM (8 bpp tile modes); the blitter always waits for the video.

## Programming rules

1. After a reset wait for **BUSY = 0** before writing the blitter or the VRAM `$0:0000-$0:95FF` (the desktop is being painted).
2. Before every blit, poll **BUSY**: the writes to the registers during BUSY are lost without any notice.
3. Write **all** the registers a blit uses; for a line, **WM1 = 0**. The registers a source does not use may hold anything.
4. Interrupt: set IEN bit 3, start the blit, acknowledge by writing `$08` to ISR (or poll ISR bit 3 without IEN).
5. A list in the VRAM must not be overwritten while it runs.
6. The blitter does not change the palette or the sprite attributes.

## Examples

The constants and a helper (`vera_detect.h` has the card selection):

```c
#define BLT_INDEX (*(volatile unsigned char *)0xD11B)
#define BLT_DATA  (*(volatile unsigned char *)0xD11C)
#define BLT_CTRL  (*(volatile unsigned char *)0xD11D)
#define BLT_GO     0x01
#define BLT_ABORT  0x02
#define BLT_LISTGO 0x04
#define BLT_BUSY   0x80

static void blt_wait(void) { while (BLT_CTRL & BLT_BUSY) ; }
```

**Fill a rectangle** (the sequence of the smoke test: `$2000`, bit 3, 20 x 2 pixels, `K = $FF`, `ROP = C`). The registers 00-12 are loaded in order, thanks to the auto-increment:

```c
static void blt_fill(unsigned long addr, unsigned char bit, unsigned w, unsigned h,
                     unsigned char k, unsigned char rop)
{
    blt_wait();
    BLT_INDEX = 0x00;
    BLT_DATA = (unsigned char)addr;  BLT_DATA = (unsigned char)(addr >> 8);
    BLT_DATA = (unsigned char)(addr >> 16);                 /* DST */
    BLT_DATA = bit;                                         /* DBIT */
    BLT_DATA = 0; BLT_DATA = 0; BLT_DATA = 0; BLT_DATA = 0; /* SRC, SBIT: not used */
    BLT_DATA = 80; BLT_DATA = 0;                            /* DPITCH = 80 bytes per row */
    BLT_DATA = 0;  BLT_DATA = 0;                            /* SPITCH: not used */
    BLT_DATA = (unsigned char)(w - 1); BLT_DATA = (unsigned char)((w - 1) >> 8);   /* WM1 */
    BLT_DATA = (unsigned char)(h - 1); BLT_DATA = (unsigned char)((h - 1) >> 8);   /* HM1 */
    BLT_DATA = rop;                                         /* ROP */
    BLT_DATA = 0;                                           /* MODE: constant byte */
    BLT_DATA = k;                                           /* K */
    BLT_CTRL = BLT_GO;
}
/* blt_fill(0x2000, 3, 20, 2, 0xFF, 0x0C);  invert a selection: rop = 0x06 */
```

**Copy a rectangle** (not overlapping) from `src` to `dst`:

```c
static void blt_copy(unsigned long dst, unsigned char dbit, unsigned long src, unsigned char sbit,
                     unsigned w, unsigned h)
{
    blt_wait();
    BLT_INDEX = 0x00;
    BLT_DATA = (unsigned char)dst; BLT_DATA = (unsigned char)(dst >> 8); BLT_DATA = (unsigned char)(dst >> 16);
    BLT_DATA = dbit;
    BLT_DATA = (unsigned char)src; BLT_DATA = (unsigned char)(src >> 8); BLT_DATA = (unsigned char)(src >> 16);
    BLT_DATA = sbit;
    BLT_DATA = 80; BLT_DATA = 0;                            /* DPITCH */
    BLT_DATA = 80; BLT_DATA = 0;                            /* SPITCH */
    BLT_DATA = (unsigned char)(w - 1); BLT_DATA = (unsigned char)((w - 1) >> 8);
    BLT_DATA = (unsigned char)(h - 1); BLT_DATA = (unsigned char)((h - 1) >> 8);
    BLT_DATA = 0x0C;                                        /* ROP = copy */
    BLT_DATA = 2;                                           /* MODE: copy */
    BLT_CTRL = BLT_GO;
}
```

**A diagonal line in a command list** (the one of the smoke test): a 45 degree line of 8 pixels at `$4000` that clears the pixels (ROP 0). The list has 14 entries at VRAM `$9800`:

| Entry | Bytes 0-1 | Meaning |
| ---: | --- | --- |
| 0 | `03 00` | DBIT = 0 |
| 1-2 | `0C 00`, `0D 00` | WM1 = 0 (a line is 1 pixel wide) |
| 3-5 | `00 00`, `01 40`, `02 00` | DST = `$4000` |
| 6-7 | `08 50`, `09 00` | DPITCH = 80 |
| 8-9 | `0E 07`, `0F 00` | HM1 = L = 7 |
| 10-11 | `0A 07`, `0B 00` | SPITCH = M = 7 (45 degrees) |
| 12 | `10 00` | ROP = 0 (clear) |
| 13 | `D1 08` | MODE = LINE; flags `$C0` = GO + END |

```c
static const unsigned char list[] = {       /* flags|index, data, reserved, reserved */
    0x03,0x00,0,0,  0x0C,0x00,0,0,  0x0D,0x00,0,0,  0x00,0x00,0,0,  0x01,0x40,0,0,  0x02,0x00,0,0,
    0x08,0x50,0,0,  0x09,0x00,0,0,  0x0E,0x07,0,0,  0x0F,0x00,0,0,  0x0A,0x07,0,0,  0x0B,0x00,0,0,
    0x10,0x00,0,0,  0xD1,0x08,0,0
};
unsigned char i;

blt_wait();
*(volatile unsigned char *)0xD105 = 0x00;                       /* CTRL: ADDRSEL = 0, DCSEL = 0 */
*(volatile unsigned char *)0xD100 = 0x00;                       /* ADDR0 = $9800 ... */
*(volatile unsigned char *)0xD101 = 0x98;
*(volatile unsigned char *)0xD102 = 0x10;                       /* ... increment 1 */
for (i = 0; i < sizeof list; i++) *(volatile unsigned char *)0xD103 = list[i];   /* DATA0 */
BLT_INDEX = 0x00;                                               /* DST = the list */
BLT_DATA = 0x00; BLT_DATA = 0x98; BLT_DATA = 0x00;
BLT_CTRL = BLT_LISTGO;                                          /* and the CPU is free */
```

On the desktop (`$AA` on even rows, `$55` on odd rows) the line clears one pixel per row and the bytes at `$4000 + 80 * i` become `2A 15 8A 45 A2 51 A8 54`.

## Verification

Everything in this chapter that concerns the blitter is checked by `fpga-vera/blit-0.1/test/run.sh`:

* `blit`: the blitter (with the VRAM interface and the RAM) against the C model `test/blit_model.c`, 6000 random cases per run (constant and pattern fills, copies with shift, overlapping copies in both directions, every ROP, negative pitches, borders, lines in every direction up to L = 1023, command lists with ignored entries, flags on register and flag-only entries, random reserved bytes, and CPU accesses to the window while the blitter works), at three levels of RAM contention. **The model works pixel by pixel, knowing nothing of bytes and masks: it is the specification**; if this chapter and the model disagree, the model is right.
* `top`: the whole `top` from the bus pins: the desktop, identity, registers, VRAM access, a command list with a diagonal line through the bus, the interrupts and the VGA timing (525 lines per frame).
* `addr`, `layers`, `sprites`, `i2s`: the parts that are the same as the VERA 48.0.1 against the original.
* `test/gatelevel.sh`: the netlist after synthesis with the smoke test.
* 27 faults injected one at a time into the line and list logic are all detected by the `blit` test (the one mutant that does not change the behavior is not counted). A CPU read of `BLT_DATA` that coincides with the load of a list entry's index is part of the random traffic of this test.

# Differences from the VERA 48.0.1

| What | Now |
| --- | --- |
| Audio (PSG, PCM, FIFO) | Removed. The pins to the WM8524 codec are still driven: LRCK = clk/512, BCK = clk/2, data always 0 (silence), identical to the original |
| `$D11B-$D11D` (AUDIO_*) | The blitter window |
| IEN/ISR bit 3 (AFLOW) | The blit-done interrupt |
| `DC_VIDEO` output mode | 1 = VGA; every other value = video off (2 and 3 were composite and RGB 15 kHz). Bits 7, 3, 2 read 0 |
| FX | Only transparent writes, 4-bit mode and 16-bit hop remain. Line draw, polygon filler, affine helper, cache, multiplier/accumulator and the Addr1 modes are removed (ignored, read 0); DCSEL 3-6 read like any unused DCSEL |
| VRAM `$1:F9C0-$1:F9FF` | Normal video RAM (it was the PSG) |
| 32-bit writes (cache) | Do not exist: each write is a byte or a nibble |
| Sprite search | 3 clocks per sprite instead of 1 (same image) |
| Output stage | One more register on the mixed pixel and the syncs one clock later (same picture) |
| State at reset | Layer 0 and VGA on, 1 bpp 640 bitmap, desktop painted; the VERA 48.0.1 started with layers, sprites and output off |
| Identity (DCSEL 63) | `'V', 0, 1, 2` (was `'V', 48, 0, 1`); DCSEL 62 and 61 are new |
| Bus latency | +40 ns |

# Version history

| Build | `DC_VER` | Changes |
| ---: | --- | --- |
| 1 | `'V', 0, 1, 1` | The blitter (rectangle fill, pattern fill, copy, ROP, overlap, interrupt), discovery, power-on desktop |
| 2 | `'V', 0, 1, 2` | Oblique lines (`MODE` bits 3 and 4), command lists (`LISTGO`); caps `$7F`. `BLT_INDEX` writes are ignored while BUSY, and a CPU read of `BLT_DATA` cannot disturb a list |

More about the design, the timing history and the open points (board test, mouse cursor, text engine, three-operand masked copy) is in `fpga-vera/blit-0.1/README.md` and `HANDOFF.md`.
