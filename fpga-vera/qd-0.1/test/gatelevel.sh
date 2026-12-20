#!/bin/sh
# Post-synthesis check of the bitstream: the netlist that nextpnr places (out/qd.json, after ./build.sh)
# simulated with the iCE40 cell models of Yosys and the same testbench as the RTL (tb_qd_gl.v: the whole
# chip through its bus pins, the desktop painted at power-on, drawing, pictures, interrupt, cursor, colours,
# and a checksum of the VGA pins clock by clock).  The two logs must be equal: the synthesis does what
# the RTL does, pictures unit included.  It catches a synthesis that does not (abc9, retiming, shims).
#   test/gatelevel.sh            RTL, then the netlist, then diff
#   test/gatelevel.sh rtl        the RTL only (about 1-2 minutes; the log is the reference)
# Slow for the netlist (see the end of the output).  Toolchain: picked by ../toolchain.sh (same as build.sh).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../toolchain.sh"
OUT=${TMPDIR:-/tmp}/qd-0.1-gl.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
SRC=$HERE/../src
WHAT=${1:-all}

# the RTL, with the desktop (no QD_SIM_NODESKTOP), the firmware in the working directory.  The two switches make
# it start where the netlist does, or the first frame (and so the checksum of the VGA pins) would differ: QD_REAL_RESET,
# the video counters at 0,0 as in the hardware (the RTL simulation starts them near the end of a frame to see sync at once),
# and QD_ZERO_VRAM, the VRAM at zero (the RTL model starts with a ramp; the SPRAM of the chip is undefined at power-up).
python3 -I "$HERE/../tools/qdasm.py" "$HERE/../fw/qd.s" -o "$OUT/qd_fw.hex" > /dev/null
iverilog -g2012 -DQD_REAL_RESET -DQD_ZERO_VRAM -o "$OUT/rtl" "$HERE/tb_qd_gl.v" "$SRC/top.v" "$SRC/qde_sys.v" "$SRC/qde_core.v" "$SRC/mono_video.v" \
    "$SRC/blitter.v" "$SRC/addr_data.v" "$SRC/vram_if.v" "$SRC/main_ram.v" "$SRC/reset_sync.v" "$SRC/i2s_idle.v" "$SRC/spi/spictrl.v"
(cd "$OUT" && vvp rtl) > "$OUT/rtl.log"
tail -3 "$OUT/rtl.log"
grep -q '^PASS qd_gl' "$OUT/rtl.log" || { grep FAIL "$OUT/rtl.log"; echo "the RTL itself fails the test"; exit 1; }
[ "$WHAT" = rtl ] && { echo "PASS qd_gl (RTL only)"; exit 0; }

JSON=$HERE/../out/qd.json
[ -f "$JSON" ] || { echo "run ./build.sh first"; exit 1; }
CELLS=$(dirname "$(command -v yosys)")/../share/yosys/ice40/cells_sim.v
[ -f "$CELLS" ] || CELLS=$(yosys-config --datdir 2>/dev/null)/ice40/cells_sim.v
[ -f "$CELLS" ] || { echo "cells_sim.v of Yosys not found (the package that has it: yosys; oss-cad-suite: share/yosys/ice40)"; exit 1; }
yosys -q -p "read_json $JSON; write_verilog -noattr $OUT/top_gl.v"
# the tri-state data pins are $_TBUF_ cells in the netlist (nextpnr packs them into SB_IO)
printf 'module \\$_TBUF_ (input A, input E, output Y);\n  assign Y = E ? A : 1'"'"'bz;\nendmodule\n' > "$OUT/tbuf.v"
# the SPRAM model of Yosys starts undefined (real SPRAM is undefined at power-up too); the RTL model and
# the test start from zero, so zero it in a copy of the cell models
sed 's/wire off = SLEEP || !POWEROFF;/wire off = SLEEP || !POWEROFF; integer zi; initial for (zi = 0; zi < 16384; zi = zi + 1) mem[zi] = 16'"'"'b0; \/\/ ZEROED/' "$CELLS" > "$OUT/cells_sim.v"
grep -q 'ZEROED' "$OUT/cells_sim.v"
iverilog -g2012 -DICE40_U -o "$OUT/gl" "$HERE/tb_qd_gl.v" "$OUT/top_gl.v" "$OUT/tbuf.v" "$OUT/cells_sim.v" > "$OUT/compile.log" 2>&1 || { cat "$OUT/compile.log" | head -20; exit 1; }
START=$(date +%s)
(cd "$OUT" && vvp gl) > "$OUT/gl.log"
echo "netlist run: $(( $(date +%s) - START )) s"
tail -3 "$OUT/gl.log"
grep -q '^PASS qd_gl' "$OUT/gl.log" || { grep FAIL "$OUT/gl.log" | head; echo "FAIL gate-level: the netlist fails the test"; exit 1; }
# the logs: everything the chip answered, and the checksum of the VGA pins, equal; only the $finish line differs
grep -v 'finish called' "$OUT/rtl.log" > "$OUT/rtl.cmp"
grep -v 'finish called' "$OUT/gl.log" > "$OUT/gl.cmp"
if diff "$OUT/rtl.cmp" "$OUT/gl.cmp" > "$OUT/diff.txt"; then
    echo "PASS gate-level (netlist of out/qd.json): $(grep -c '^R ' "$OUT/gl.log") values read, VGA checksum $(grep -o 'checksum [0-9a-f]*' "$OUT/gl.log"), equal to the RTL's"
else
    head -20 "$OUT/diff.txt"; echo "FAIL gate-level: the netlist and the RTL differ"; exit 1
fi
