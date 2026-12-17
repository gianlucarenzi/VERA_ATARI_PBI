#!/bin/sh
# Post-synthesis check: the netlist that nextpnr places (out/blit.json, after ./build.sh) simulated
# with the iCE40 cell models of Yosys and the same smoke test as the RTL (tb_top_smoke.v).
# It catches a synthesis that does not do what the RTL does (abc9, retiming, shims).
# Slow (tens of minutes).  Toolchain: picked by ../toolchain.sh (same as build.sh).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../toolchain.sh"
OUT=${TMPDIR:-/tmp}/blit-0.1-gl.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
JSON=$HERE/../out/blit.json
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
iverilog -g2012 -DICE40_U -o "$OUT/top_gl" "$HERE/tb_top_smoke.v" "$OUT/top_gl.v" "$OUT/tbuf.v" "$OUT/cells_sim.v" > "$OUT/compile.log" 2>&1
(cd "$OUT" && vvp top_gl) | tee "$OUT/gl.log"
grep -q '^PASS top smoke' "$OUT/gl.log"
echo "PASS gate-level (netlist of out/blit.json)"
