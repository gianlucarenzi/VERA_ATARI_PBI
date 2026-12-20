#!/bin/sh
# Build the qd-0.1 bitstream (the QuickDraw engine) with the open-source toolchain
# (Yosys, nextpnr-ice40, icepack).  No Lattice Radiant needed.
#
# Usage:   ./build.sh
# Toolchain: picked by toolchain.sh (oss-cad-suite in ~/oss-cad-suite if there, else the system
#          tools if Yosys is recent enough); TOOLCHAIN=system forces PATH, OSS_CAD_SUITE=DIR another suite.
# Env:     NEXTPNR_ARGS   extra nextpnr arguments, e.g. "--seed 7"
#                         or "--timing-allow-fail" (never flash such a build)
#          MIN_FMAX       minimum Fmax in MHz that nextpnr must report (default 28.0:
#                         the clock is 25.0 MHz, so a 12% margin is always required)
# Out:     out/qd.bin (+ .json, .asc, logs).  No .bin is written when the
#          hardware check fails, nextpnr does not meet 25 MHz or the margin is below MIN_FMAX.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/out
mkdir -p "$OUT"
N=$OUT/qd

# Which Yosys / nextpnr (the office has Debian 11, the other computer Debian 13: see toolchain.sh)
. "$HERE/toolchain.sh"
printf 'toolchain: %s\n' "$TC_DESC" > "$N.toolchain"

# Golden rule: pins and top ports must be those of the original VERA module.
python3 -I "$HERE/check_pins.py"

# The program of the engine: fw/*.s -> src/qd_fw.hex ($readmemh in qde_core.v; the bitstream holds it)
python3 -I "$HERE/tools/qdasm.py" "$HERE/fw/qd.s" -o "$HERE/src/qd_fw.hex" -l "$N.fw.lst" -s "$N.fw.sym" || exit 1

FILES=$(cd "$HERE" && find src -name '*.v' | sort | sed "s|^|$HERE/|" | tr '\n' ' ')

# $readmemh("qd_fw.hex") is relative to the working directory
cd "$HERE/src"

# -dsp maps the multipliers to SB_MAC16.  The default flow (abc9) takes about 130 LCs more than
# -noabc9 but the timing is 2-3 MHz better, and the timing is what is needed here.
yosys -q -l "$N.yosys.log" -p "read_verilog -D__YOSYS__ $FILES $HERE/radiant_shims.v; \
    synth_ice40 -top top -dsp -json $N.json"

rm -f "$N.asc" "$N.bin"
# shellcheck disable=SC2086
nextpnr-ice40 --up5k --package sg48 --freq 25 --json "$N.json" --pcf "$HERE/vera_module.pcf" \
    --asc "$N.asc" -l "$N.nextpnr.log" -q $NEXTPNR_ARGS || {
        grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|Max frequency|ERROR' "$N.nextpnr.log" | tail -8
        rm -f "$N.asc"   # nextpnr leaves a placed .asc behind when timing fails
        echo "nextpnr failed: no bitstream written"; exit 1; }

# Margin: nextpnr only checks the 25 MHz target; the bitstream must also have MIN_FMAX
FMAX=$(grep 'Max frequency' "$N.nextpnr.log" | tail -1 | sed 's/.*: \([0-9.]*\) MHz.*/\1/')
MIN_FMAX=${MIN_FMAX:-28.0}
grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|Max frequency' "$N.nextpnr.log" | tail -8
if [ -z "$FMAX" ] || ! awk -v f="$FMAX" -v m="$MIN_FMAX" 'BEGIN { exit !(f >= m) }'; then
    rm -f "$N.asc"
    echo "Fmax ${FMAX:-?} MHz is below the required margin ($MIN_FMAX MHz for a 25.0 MHz clock): no bitstream written"
    echo "(try NEXTPNR_ARGS=\"--seed N\", or shorten the critical path: see HANDOFF.md; the Fmax depends on the toolchain)"
    exit 1
fi
icepack "$N.asc" "$N.bin"
echo "Fmax $FMAX MHz, built with: $TC_DESC" | tee -a "$N.toolchain"
ls -l "$N.bin"
