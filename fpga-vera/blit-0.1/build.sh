#!/bin/sh
# Build the blit-0.1 bitstream with the open-source toolchain
# (Yosys, nextpnr-ice40, icepack).  No Lattice Radiant needed.
#
# Usage:   ./build.sh
# Env:     NEXTPNR_ARGS   extra nextpnr arguments, e.g. "--seed 7"
#                         or "--timing-allow-fail" (never flash such a build)
# Out:     out/blit.bin (+ .json, .asc, logs).  No .bin is written when the
#          hardware check fails or nextpnr does not meet 25 MHz.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/out
mkdir -p "$OUT"
N=$OUT/blit

# Golden rule: pins and top ports must be those of the original VERA module.
python3 -I "$HERE/check_pins.py"

FILES=$(cd "$HERE" && find src -name '*.v' | sort | sed "s|^|$HERE/|" | tr '\n' ' ')

# $readmemh("palette_ram.mem") is relative to the working directory
cd "$HERE/src"

# -dsp maps the multipliers to SB_MAC16; -noabc9 gives the fewest LCs (Yosys 0.52)
yosys -q -l "$N.yosys.log" -p "read_verilog -D__YOSYS__ $FILES $HERE/radiant_shims.v; \
    synth_ice40 -top top -dsp -noabc9 -json $N.json"

rm -f "$N.asc" "$N.bin"
# shellcheck disable=SC2086
nextpnr-ice40 --up5k --package sg48 --freq 25 --json "$N.json" --pcf "$HERE/vera_module.pcf" \
    --asc "$N.asc" -l "$N.nextpnr.log" -q $NEXTPNR_ARGS || {
        grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|Max frequency|ERROR' "$N.nextpnr.log" | tail -8
        rm -f "$N.asc"   # nextpnr leaves a placed .asc behind when timing fails
        echo "nextpnr failed: no bitstream written"; exit 1; }
icepack "$N.asc" "$N.bin"
grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|Max frequency' "$N.nextpnr.log" | tail -8
ls -l "$N.bin"
