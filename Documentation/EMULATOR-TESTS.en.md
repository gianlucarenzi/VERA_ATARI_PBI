---
title: "VERA X16 for Atari — Running the tests in the emulator"
subtitle: "atari800 fork with the VeraX16 PBI card"
lang: en
---

# Overview

The test programs in `vera-tests/` run on a fork of the **atari800** emulator
(version 5.2.0) that emulates the VeraX16 card on the Atari PBI bus:
VERA registers at `$D100-$D11F`, the 2 KB handler ROM at `$D800-$DFFF`
(selected through the PBI latch `$D1FF`).

The emulator lives next to this repository:

```
~/Progetti/ATARI/
├── atari800/                 emulator (src/atari800 is the binary)
│   └── vera_pbi_rom -> ../VERA_ATARI_PBI
└── VERA_ATARI_PBI/           this repository (ROM, drivers, tests)
```

All the commands below are run **from the root of this repository**
(`VERA_ATARI_PBI`), so the emulator is `../atari800/src/atari800`.
For brevity:

```sh
EMU=../atari800/src/atari800
```

The same fork also emulates the **VEBRA** (Versatile Embedded Blitter Retro
Adapter): the same board loaded with the `blit-0.1` bitstream
(`fpga-vera/blit-0.1`: fixed 640×480 1 bpp screen, power-on gray desktop,
2D blitter at `$D11B-$D11D`). It is the same PBI card, started with `-vebra`
instead of `-verax16`: see [The VEBRA card](#the-vebra-card).

And there is the **VERAQD**: the same board loaded with the `qd-0.1` bitstream
(`fpga-vera/qd-0.1`: a 640×480 1 bpp screen with a hardware cursor and a small
processor in the FPGA that runs QuickDraw from commands written to one
register). It is started with `-veraqd`: see [The VERAQD card](#the-veraqd-card).

# Prerequisites

## Building the emulator

```sh
cd ../atari800
./autogen.sh
./configure --enable-pbi-verax16
make
cd -
```

The VERA emulation is in `src/pbi_verax16.c` (registers, FX, audio, SPI)
and `src/vera_video.c` (rendering). Without `--enable-pbi-verax16` the
`-verax16` options do not exist. The VEBRA needs no other option: it is built
with the same `--enable-pbi-verax16` (its blitter engine is `src/vebra_blit.c`).
So is the VERAQD (its engine is `src/veraqd.c`, with the firmware of the
bitstream in `src/veraqd_fw.h`).

## Atari OS ROMs

If atari800 was built with libcurl (`configure` enables the download
feature on its own when it finds it) and no OS ROM file is configured, at
start-up it **downloads the ROMs from the Internet**: it fetches
`http://www.emulators.com/freefile/pcxf380.zip` (PC Xformer 3.8), extracts
the `.rom` files into `../atari800/src/rom/`, uses them (original Atari XL
OS and BASIC) and writes their paths into `../atari800/src/.atari800.cfg`.
From then on it does not download them again.

atari800 reads `.atari800.cfg` from the directory of the executable before
`~/.atari800.cfg`: once `../atari800/src/.atari800.cfg` exists, the
emulator `../atari800/src/atari800` no longer reads `~/.atari800.cfg`.

To use the built-in AltirraOS and Altirra BASIC, with no download, build
with:

```sh
./configure --enable-pbi-verax16 --disable-download
```

and leave the `ROM_OS_*` paths empty in the configuration file.

## Building the ROM, the drivers and the test disks

Required tools: `cc65` (`ca65`, `ld65`, `cl65`), `dir2atr`, `python3`.

```sh
make            # ROM, VERA*.SYS drivers, test programs, disk images
```

Main outputs:

| File | Content |
|---|---|
| `vera_pbi_handler.rom` | PBI handler ROM, 2 KB (boots in 80×60) |
| `VERA4030.SYS`, `VERA8030.SYS`, `VERA8060.SYS` | RAM driver for 40×30, 80×30, 80×60 |
| `disk1-runcpm.atr` | DOS 2.0S, `RUNCPM.COM`, `VERA8030.SYS` |
| `disk2-veratests-40x30.atr` | `TEST4`, `TESTGS4`, `TESTMAZ4`, `TESTMTX4`, `TESTRMT`, `VERA4030.SYS` |
| `disk2-veratests-80x30.atr` | `TEST8`, `TESTGS8`, `TESTMAZ8`, `TESTMTX8`, `TESTRMT`, `VERA8030.SYS` |
| `disk2-veratests-80x60.atr` | `TEST6`, `TESTGS6`, `TESTMAZ6`, `TESTMTX6`, `TESTRMT`, `VERA8060.SYS` |
| `disk3-standalone.atr` | `TESTFX`, `TESTIRQ`, `TESTPLR` + `DEMO.VTM` (tests without the driver) |
| `disk4-rmtio.atr` | `TESTRIO` with MyPicoDos autorun and the test files |
| `disk6-vebra.atr` | DOS 2.0S and `TESTBLIT.COM` as `AUTORUN.SYS`: it starts at boot (for `-vebra`) |

The `TESTn`/`TESTGSn`/`TESTMAZn`/`TESTMTXn` programs on the `disk2` disks
already contain the driver of their resolution (`n` = 4: 40×30, 8: 80×30,
6: 80×60).

# The basic command

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     disk3-standalone.atr
```

- `-verax16` plugs the card in; `-verax16-rom` gives the handler ROM.
- `-xl` (800XL) or `-xe` (130XE): the driver needs an XL/XE machine.
- `-pal` or `-ntsc`: the tests must pass in both.
- `-nopatch`: no high-speed SIO patch, disk I/O runs at the real serial
  speed (the H: device keeps working). To make it permanent, set
  `ENABLE_SIO_PATCH=0` in `~/.atari800.cfg`.
- The last argument is the disk in `D1:`; more `.atr` files go to `D2:`, `D3:`...

The emulator opens two outputs: the normal ANTIC/GTIA screen and the VERA
screen (640×480 VGA).

## Starting a program from DOS 2.0S

The disks boot DOS 2.0S. From the DUP menu:

1. press `L` (BINARY LOAD);
2. type the file name, for example `TESTFX.COM`, and press Return.

## Starting a program without a disk

`-run` loads an executable straight from the host file system:

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     -run TESTIRQ.COM
```

# Options

## VeraX16 card options

| Option | Meaning |
|---|---|
| `-verax16` | enable the card (alias `--use-verax16`) |
| `-verax16-rom F` | handler ROM, 2 KB at `$D800-$DFFF` |
| `-verax16-pbi-id N` | PBI device bit 0-7 (default 7, mask `$80`) |
| `-verax16-config-ms N` | FPGA configuration time after power-on, bus dead meanwhile (default 100); `0` = the board holds Atari RESET until CONFIG_DONE |
| `-verax16-debuglevel N` | log level (default 0) |
| `-verax16-psg-volume N` | VERA PSG level in percent, 0-400 (default 100 = one voice as loud as a POKEY channel at volume 15) |
| `-verax16-sdcard F` | raw SD image (e.g. from `dd`) exposed through the VERA SPI |

## VEBRA card options

| Option | Meaning |
|---|---|
| `-vebra` | enable the VEBRA instead of the VeraX16 (alias `--use-vebra`); with both `-vebra` and `-verax16` the VEBRA wins |
| `-vebra-rom F` | handler ROM of the VEBRA, e.g. `vebra_pbi_handler.rom` (default: none; `VERAX16_ROM` is not used) |
| `-vebra-pbi-id N`, `-vebra-config-ms N`, `-vebra-debuglevel N`, `-vebra-scale N`, `-vebra-renderer R`, `-vebra-sdcard F` | the same as `-verax16-…` |

There is no `-vebra-psg-volume`: the bitstream has no audio. In the
configuration file `VEBRA_ROM` is the ROM of the VEBRA; every other
`VEBRA_X` key is read as `VERAX16_X`.

## VERAQD card options

| Option | Meaning |
|---|---|
| `-veraqd` | enable the VERAQD instead of the VeraX16 (alias `--use-veraqd`); with `-veraqd` together with `-vebra` or `-verax16` the VERAQD wins |
| `-veraqd-rom F` | handler ROM of the VERAQD (default: none; `VERAX16_ROM` is not used) |
| `-veraqd-fw F` | firmware of the QuickDraw engine: the hex file of `tools/qdasm.py` (default: the one of the bitstream, built into the emulator) |
| `-veraqd-pbi-id N`, `-veraqd-config-ms N`, `-veraqd-debuglevel N`, `-veraqd-scale N`, `-veraqd-renderer R`, `-veraqd-sdcard F` | the same as `-verax16-…` |

There is no `-veraqd-psg-volume`: the bitstream has no audio. In the
configuration file `VERAQD_ROM` is the ROM of the VERAQD and `VERAQD_FW` the
firmware; every other `VERAQD_X` key is read as `VERAX16_X`.

## Useful atari800 options

| Option | Use |
|---|---|
| `-xl`, `-xe` | 800XL / 130XE machine |
| `-pal`, `-ntsc` | video standard |
| `-basic`, `-nobasic` | BASIC ROM on/off |
| `-run F` | run a COM/EXE/XEX/BAS file |
| `-nopatch` | no high-speed SIO patch: real serial timing, H: still works |
| `-nopatchall` | no OS patches: real SIO serial timing (H: does not work) |
| `-volume N` | output volume 0-100 |
| `-stereo` | two POKEYs |
| `-turbo` | as fast as possible |
| `-netsio [port]` | NetSIO for FujiNet-PC (default UDP 9997) |
| `-config F` | alternate configuration file |

# Running each test

## TESTFX — FX coprocessor

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     disk3-standalone.atr
```

From DUP: `L`, `TESTFX.COM`. It checks every FX register and measures
VRAM copy/fill throughput. Expected result: **PASS 36, FAIL 0**.

## TESTIRQ — VERA interrupts

```sh
$EMU -xl -pal  -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     -run TESTIRQ.COM
$EMU -xl -ntsc -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     -run TESTIRQ.COM
```

It checks the `VIMIRQ` hook: VSYNC at 59.94 Hz, line IRQ, AFLOW masking,
chaining to the OS and removal. Expected result: **PASS 13, FAIL 0**, both
in PAL and in NTSC. See `Documentation/VERA-IRQ.md`.

## TESTPLR — VTM player

```sh
$EMU -xl -pal -nopatch -volume 100 -verax16 -verax16-rom vera_pbi_handler.rom \
     disk3-standalone.atr
```

From DUP: `L`, `TESTPLR.COM`. Use `-pal` or `-ntsc` according to the frame
rate the song was converted for. `-volume 100` is needed: the VERA PSG is
quiet at the default mixer level (or raise `-verax16-psg-volume`).

## TEST / TESTGS / TESTMAZ / TESTMTX — driver and screen modes

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     disk2-veratests-80x30.atr
```

Use the disk of the resolution under test (`40x30`, `80x30`, `80x60`) and
start, from DUP, `TEST8.COM`, `TESTGS8.COM`, `TESTMAZ8.COM`, `TESTMTX8.COM`
(digit 4 or 6 on the other disks): font loading, gradient, scrolling, maze
and matrix demos.

## TESTRMT — RMT player on POKEY + VERA

On every `disk2-veratests-*.atr` disk, it does not need `VERA.SYS`. From
DUP: `L`, `TESTRMT.COM`.

| Key | Output |
|---|---|
| `1` | POKEY only |
| `2` | VERA only |
| `3` | both (default) |
| `4` | hybrid, RMT8 only: POKEY channels 1-4, VERA channels 5-8 |
| `S` | VERA stereo on/off |
| `ESC` | stop and exit |

## TESTRIO — music during disk I/O

```sh
make disk4-rmtio.atr
$EMU -xl -pal -nopatchall -nobasic \
     -verax16 -verax16-rom vera_pbi_handler.rom disk4-rmtio.atr
```

The disk starts `TESTRIO.COM` by itself (MyPicoDos autorun). `-nopatchall`
is mandatory: without it the emulator intercepts SIO and there is no real
serial timing. Expected (PAL, RBL loader): ~720 bytes/s, 0 errors,
0 lost ticks.

## RUNCPM — ANSI terminal through FujiNet

Terminal 1, FujiNet-PC:

```sh
cd FujiNet/fujinet-pc-ATARI
./run-fujinet -c fnconfig.ini -s SD/
```

Wait for `### NetSIO stopped ###` in the log, then in terminal 2:

```sh
$EMU -xl -pal -nopatch -netsio -verax16 -verax16-rom vera_pbi_handler.rom
```

Details in `README-fujinet.md`.

# The VEBRA card

The **VEBRA** is the same board (PBI card, 25 MHz FPGA, registers at
`$D100-$D11F`, card select bit `$80` of `$D1FF`) with the `blit-0.1` bitstream
instead of VERA 48.0.1. For the software it is a VERA with a fixed 640×480
1 bpp screen, a gray desktop painted at power-on and a blitter; the
programming interface is in
`Documentation/VERA-BLIT-0.1-Programmers-Reference.md`.

In the emulator it is a *personality* of the same device, not a second card:
address ports, VRAM, SPI/SD, VSync and line interrupts, sprites, palette, the
PBI latch and the RAMbo 256K are those of the VeraX16 emulation. The VERA
window is titled **VEBRA [A8]**.

## Starting it

```sh
$EMU -xl -pal -nopatch -vebra -run TESTBLIT.COM
$EMU -xl -pal -nopatch -vebra -vebra-rom vebra_pbi_handler.rom -run TESTBLIT.COM
```

- No handler ROM is loaded by default: the one of the VeraX16
  (`vera_pbi_handler.rom`) writes text on layer 1 and would paint over the
  desktop, so `VERAX16_ROM` of the configuration file is **not** used with
  `-vebra`. Without ROM the card is still selected and its registers answer
  (the Math Pack stays at `$D800`).
- The ROM of the VEBRA is `vebra_pbi_handler.rom` (`make vebra_pbi_handler.rom`,
  source `vebra_pbi_handler.s`), given with `-vebra-rom F` or `VEBRA_ROM=F`.
  Like the VeraX16 one it implements no function; at start-up it waits for
  the card and for the desktop, then draws a banner on it: a white box with
  black 6×8 text (name, what the acronym stands for, and the release,
  interface and capabilities read from the card). With a card that is not a
  blit bitstream, or no card, it only beeps three times.
- Start from cold (a new emulator, or `-run`): the desktop is painted once,
  2.3 ms after power-on, and `TESTBLIT` checks the state it leaves in the
  blitter registers. The Atari RESET key does not repaint it: the card has
  only a power-on reset.
- The tests that use the audio, the FX or the text driver (`TESTFX`,
  `TESTPLR`, `TESTRMT`, `TEST*`) are for the VeraX16.

What the software sees differently from the VeraX16:

| | VEBRA |
|---|---|
| Discovery | DCSEL 63 reads `'V',0,1,2`; DCSEL 62 reads `'B','L','I','T'`; DCSEL 61 reads interface 1, capabilities `$7F`, 23 registers (`vera_identify()`, `vera_detect_blit()` in `vera-tests/vera_detect.h`) |
| `$D11B-$D11D` | the blitter window (index, data, control/status) instead of the audio registers |
| `IEN` / `ISR` bit 3 | blit done (not AFLOW); written with 1 to clear |
| `DC_VIDEO` | video off until the desktop is painted, then layer 0 and VGA (`$11`); write mask `$73`; mode 1 (VGA) is the only output, any other mode is video off |
| FX | only `FX_CTRL` (DCSEL 2, `$D109`): transparent writes, 16-bit hop, 4-bit mode |
| Audio | none: PSG, PCM and AFLOW do not exist, the emulator makes no VERA sound |
| Sprites | the sprite finder takes 3 clocks per sprite instead of 1 |

## TESTBLIT — blitter, desktop, discovery, interrupt

```sh
$EMU -xl -pal -nopatch -vebra -run TESTBLIT.COM
```

Built by `make TESTBLIT.COM` (standalone, no `VERA.SYS`). It checks the
discovery frames, the desktop and the registers it leaves, the blitter
window (masks, index), rectangle fills with every kind of constant, the 8×8
pattern, shifted copies, scrolling in both directions, oblique and straight
lines, a command list, BUSY and ABORT, and the blit-done interrupt through the
`VIMIRQ` hook of `vera_irq.s`. Each section prints its name; a failure prints
the check and the values. Expected result: **PASS 86, FAIL 0**, in PAL and in
NTSC. At the end the program draws a scene in the VEBRA window: a window with
a drop shadow, a pattern title bar and close box, icons, lines of every slope
and an inverted selection across them. Then the window, with its content,
bounces off the edges of the screen until a key is pressed: the program keeps
two screens in VRAM and switches between them at the VSYNC (`L0_TILEBASE`), and
in the hidden one the blitter copies the window, shifted by a few pixels, and
paints the uncovered desktop again with the 50% pattern, so every picture shown
is complete.

From the disk, the test starts by itself at boot (`TESTBLIT.COM` is its
`AUTORUN.SYS`; after the last key the DUP menu follows):

```sh
$EMU -xl -pal -nopatch -vebra -vebra-rom vebra_pbi_handler.rom disk6-vebra.atr
```

With `-nopatch` the disk is read at the real serial speed: the result appears
after about 30 seconds.

## What the emulation models, and what it does not

The blitter is a C port of `blitter.v` and `boot_desktop.v`, state by state
(`src/vebra_blit.c`, no atari800 headers), not a reimplementation of the
operations: it gives the same result for every operation, wrong uses
included (overlap in the wrong direction, `M > L` in a line), and the same
number of 25 MHz clocks as the HDL, to within one clock.

- **Time.** The 25 MHz VERA clock is derived from the Atari CPU cycles. The
  engine runs up to *now* at every access to a VERA register and at every
  VERA raster line, so BUSY, the index and the VRAM are exact when the
  program looks at them. A 640×480 XOR takes ~9.3 ms; the desktop 2.29 ms.
- **No RAM contention.** The durations are those of the state machine alone;
  on the board the video scan and the CPU share the RAM and a blit is a few
  percent slower. CPU and blitter accesses are not interleaved within a clock.
- **Interrupt.** ISR bit 3 is exact when read; the IRQ line to the CPU rises
  at the next synchronisation, at most one Atari scanline (~63 µs) late.
- **Picture.** What the blitter writes is shown from the next VERA line
  rendered, not in the middle of a line.
- **Palette and sprite attributes.** The RAM under `$1FA00-$1FFFF` is
  separate from what the video reads there: the CPU writes both, the blitter
  only the RAM. The emulator keeps a shadow of it: `DATA0/1` reads come from
  the shadow, blitter writes there do not change the palette or the sprites.
- **Command list.** During a list the index register already shows the
  final value; at the end it is the same as on the board.

### Checking the blitter engine alone

```sh
cd ../atari800
test/vebra/run.sh            # 8 seeds × 2000 operations, plus the desktop
```

It builds the engine with a host harness and compares it with
`fpga-vera/blit-0.1/test/blit_model.c` of this repository (override with
`BLIT_MODEL`), operation by operation, RAM writes included.

# The VERAQD card

The **VERAQD** is the same board (PBI card, 25 MHz FPGA, registers at
`$D100-$D11F`, selection bit `$80` of `$D1FF`) loaded with the `qd-0.1`
bitstream. To the software it is a VERA with a fixed 640×480 1 bpp screen, a
16×16 cursor and a **QuickDraw engine**: a 16 bit processor (the QDE) with its
own firmware, which runs the commands written to `QD_FIFO` (`$D10D`) and draws
rectangles, ovals, lines, polygons, arcs, bitmap copies and text with the
blitter. The interface is in
`Documentation/VERA-QD-0.1-Programmers-Reference.md`.

In the emulator it is a *personality* of the same device, like the VEBRA:
address ports, VRAM, SPI/SD, VSync and line interrupts, the PBI latch and the
RAMbo 256K are those of the VeraX16 emulation. The VERA window is titled
**VERAQD [A8]**. The engine **runs the real firmware of the bitstream**
(`fw/qd.s`, 3602 words of 4096) on a clocked model of the QDE and of its
blitter: every command does what the board does, and a new firmware does not
need a change in the emulator.

## Starting it

```sh
$EMU -xl -pal -nopatch -veraqd -run TESTQD.COM
$EMU -xl -pal -nopatch -veraqd -veraqd-fw other.hex -run TESTQD.COM
```

- No handler ROM by default (as with the VEBRA: `VERAX16_ROM` is not used).
- The built-in firmware is the one of `fpga-vera/qd-0.1/fw`. After changing it:
  `python3 -I tools/qdasm.py fw/qd.s -o qd.hex`, then
  `python3 -I tools/fw2c.py qd.hex ../../../atari800/src/veraqd_fw.h`;
  `test/veraqd/run.sh` refuses a `veraqd_fw.h` that is not the firmware of the
  board repository. `-veraqd-fw` tries a firmware without rebuilding.
- Start cold: the firmware paints the gray desktop (2.4 ms, BUSY meanwhile) and
  only then turns the VGA on. The Atari RESET key does not paint it again (the
  board has only the power-on reset); `QD_CTRL` bit 1 (RESTART) starts the
  engine again and paints the desktop again.
- The tests that use audio, FX, layers or the text driver (`TESTFX`,
  `TESTPLR`, `TESTRMT`, `TEST*`) are for the VeraX16.

What the software sees differently from the VeraX16:

| | VERAQD |
|---|---|
| Discovery | DCSEL 63 reads `'V',0,1,1`; DCSEL 62 reads `'Q','D','R','W'`; DCSEL 61 reads interface 1, capabilities `$FF` (`vera_identify()`, `vera_detect_qd()` in `vera-tests/vera_detect.h`) |
| `$D10D-$D119` | `QD_FIFO`, status/control, counts, firmware loader, cursor (instead of the layers) |
| `$D11B-$D11D` | the raw blitter window, usable by the CPU only while the QDE is halted (`QD_CTRL` bit 0) |
| bit 3 of `IEN` / `ISR` | the engine became idle (queue empty, nothing running) or the `IRQ` command; cleared by writing 1 |
| `DC_VIDEO` | only the output mode (2 bits): 1 = VGA, any other value video off; the firmware turns it on after the desktop |
| Layers, sprites, palette | do not exist: the whole 128 KB VRAM is the engine's (screen from `VIDEO_BASE`, 80 bytes a row) |
| FX | only `FX_CTRL` (DCSEL 2, `$D109`): transparent writes, 16-bit hop, 4-bit mode |
| Audio | none |

## TESTQD — QuickDraw engine, desktop, discovery, FIFO, cursor, interrupt

```sh
$EMU -xl -pal -nopatch -veraqd -run TESTQD.COM
```

Built with `make TESTQD.COM` (standalone, no `VERA.SYS`; `make
disk7-veraqd.atr` puts it as the `AUTORUN.SYS` of a disk). It checks the
discovery frames, the desktop the firmware paints, `ECHO`/`SYNC`/`GET_VERSION`,
answers in order, rectangles (with a pattern, a clip and `SECT_RECT`), lines,
ovals, round rectangles and a wide pen (with `GET_PIXEL` and by reading the
VRAM), text (it copies the character set of the Atari ROM into the VRAM as a
QuickDraw font and compares the glyphs it draws with the ROM), the FIFO with the
QDE halted, the cursor registers, the command-done interrupt with the IRQ
hook, and the pictures (`REC_BEGIN` / `REC_END` / `EXEC_LIST`: a drawing is
recorded, the screen wiped, the list run again from the VRAM, under a clip, and a
record that does not fit in its limit answers 0). On the emulator: **PASS 77, FAIL 0**. Then two speed lines (the 6502 CPU
is the bottleneck: the engine takes 57540 clocks, 2.3 ms, to fill the screen and
5400 clocks, 0.22 ms, for 20 characters) and a scene in the VERAQD window:
desktop, a window with a title, text, an oval, lines, a round button and an
arrow cursor that bounces until a key is pressed.

## What the emulation models, and what it does not

The QDE is a C port of `qde_core.v` and `qde_sys.v` (`src/veraqd.c`, no atari800
headers, after `test/qde_iss.h` of the board repository) with the blitter of
`src/vebra_blit.c` (the same `blitter.v` as blit-0.1).

- **Time.** The 25 MHz clock comes from the Atari CPU cycles and the engine runs
  up to *now* at every VERA register access and every raster line. An
  instruction takes 2 clocks (3 for `LD`/`LDA`/`LDP`/`RET`/`MUL`), an I/O the
  time of its unit (3 clocks for a fast port, more for a command byte, a VRAM
  byte or the start of the blitter), and waits as the HDL does: command FIFO
  empty, answer FIFO full, blitter busy. On three random scenes the total
  duration differs from the RTL simulation by 0.1% or less (192600 against
  192435 clocks, 145000 against 144855, 118400 against 118500).
- **No contention on the RAM.** A VRAM access of the engine costs 6 clocks in
  all (3 for the port, 3 waiting for the RAM); on the board the video scan and
  the CPU share the RAM. The agreement is within a few clocks an instruction,
  not to the clock.
- **Interrupt.** Bit 3 of ISR is exact when read; the IRQ line to the CPU rises
  at the next synchronisation, an Atari scanline late at most.
- **Picture.** A line is the picture of the VRAM, the colours and the cursor at
  the moment the VERA line is advanced: a change in the middle of a line shows
  from the next one. `VIDEO_BASE` is taken at the start of the frame (the
  board takes it at the end of the last line). No cache: every line is drawn
  again (80 bytes).
- **Answers.** Reading `QD_FIFO` with the FIFO empty gives 0; the board gives
  the old byte the FIFO memory holds at that place (not valid data).

### Checking the engine alone

```sh
cd ../atari800
test/veraqd/run.sh            # 6 seeds × 3 scenes × 40 commands, all groups
```

It assembles the firmware of this repository, checks that it is the one built
into `src/veraqd_fw.h`, and runs in the engine the random scenes of
`fpga-vera/qd-0.1/test/qd_test.c` (the same ones the HDL testbench of the whole
chip plays), comparing VRAM and answers with the C reference of QuickDraw. With
`QD_PIC=1` every scene is also recorded into the VRAM and played from there on a
fresh engine (`QD_PIC=2`: with limits that a list may not fit in). The board
repository is changed with `VERAQD_BOARD`.

# Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `ERROR: VeraX16 PBI card not found ($D100 not responding).` | `-verax16` is missing: every test calls `vera_require()` at start |
| Three beeps from the console speaker at boot | the ROM did not see the VERA within ~0.7 s; check `-verax16-config-ms` |
| Unknown option `-verax16` | emulator built without `--enable-pbi-verax16` |
| No sound or very quiet VERA | add `-volume 100` or raise `-verax16-psg-volume` |
| A file is on the disk but DOS does not list it, or "0 FREE SECTORS" | `dir2atr` bug; rebuild with `make`, which runs `vera-tests/tools/fix_atr_vtoc.py` |
| SIO errors or wrong speed in `TESTRIO` | `-nopatchall` is missing |
| `ERROR: no VEBRA (blit-0.1) card found.` | `-vebra` is missing (or `-verax16` was used instead) |
| `FAIL [2] desktop` in `TESTBLIT` | the emulator was not cold started: something already used the blitter, or the program ran twice; start a new emulator |
| The VEBRA window shows a text banner (`VERA MODULE FW`) | the VeraX16 handler ROM was given with `-vebra-rom` or `VEBRA_ROM`; it paints text over the desktop |
| `ERROR: no VERAQD (qd-0.1) card found.` | `-veraqd` is missing (or `-vebra` or `-verax16` was used instead) |
| `FAIL [2] power-on desktop` in `TESTQD` | the emulator was not cold started: the program ran twice and the desktop was painted over; start a new emulator |
