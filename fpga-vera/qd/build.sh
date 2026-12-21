#!/bin/sh
# Build the qd bitstream (the QuickDraw engine) with the open-source toolchain
# (Yosys, nextpnr-ice40, icepack).  No Lattice Radiant needed.
#
# Usage:   ./build.sh
# Toolchain: picked by toolchain.sh (oss-cad-suite in ~/oss-cad-suite if there, else the system
#          tools if Yosys is recent enough); TOOLCHAIN=system forces PATH, OSS_CAD_SUITE=DIR another suite.
# Env:     NEXTPNR_ARGS   extra nextpnr arguments, e.g. "--seed 7"
#                         or "--timing-allow-fail" (never flash such a build)
#          SEED           the placement seed when NEXTPNR_ARGS has none (default 4: with Yosys
#                         0.52 + nextpnr 0.7 and version 0.2.0 it gives 28.41 MHz; other seeds were
#                         not retried for 0.2. Another toolchain places differently, tools/seeds.sh
#                         tries several on out/qd.json)
#          MIN_FMAX       minimum Fmax in MHz that nextpnr must report (default 25.0: the clock is
#                         25.000 MHz, so the design has to close it; MIN_FMAX=28 asks for the 12%
#                         margin the blit-0.1 bitstream had)
# Out:     out/qd.bin (+ .json, .asc, logs) and the release copy
#          bitstreams/qd-<major>.<minor>.bin (version from src/top.v VERSION_*).  No .bin is
#          written when the hardware check fails, nextpnr does not meet 25 MHz or Fmax is below MIN_FMAX.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/out
mkdir -p "$OUT"
N=$OUT/qd
# Version of this bitstream: DCSEL 63 reads 'V', major, minor, build.  Bump it for every bitstream
# change; build.sh also copies the bitstream to bitstreams/qd-<major>.<minor>.bin.
VMAJ=$(awk '$1=="`define" && $2=="VERSION_MAJOR" { sub(/.*[^0-9]/, "", $3); print $3 }' "$HERE/src/top.v")
VMIN=$(awk '$1=="`define" && $2=="VERSION_MINOR" { sub(/.*[^0-9]/, "", $3); print $3 }' "$HERE/src/top.v")
[ -n "$VMAJ" ] && [ -n "$VMIN" ] || { echo "cannot read VERSION_MAJOR / VERSION_MINOR from src/top.v"; exit 1; }
RELEASE=$HERE/bitstreams/qd-$VMAJ.$VMIN.bin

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
case " $NEXTPNR_ARGS " in *" --seed "*) ;; *) NEXTPNR_ARGS="$NEXTPNR_ARGS --seed ${SEED:-4}" ;; esac
# shellcheck disable=SC2086
nextpnr-ice40 --up5k --package sg48 --freq 25 --json "$N.json" --pcf "$HERE/vera_module.pcf" \
    --asc "$N.asc" -l "$N.nextpnr.log" -q $NEXTPNR_ARGS || {
        grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|Max frequency|ERROR' "$N.nextpnr.log" | tail -8
        rm -f "$N.asc"   # nextpnr leaves a placed .asc behind when timing fails
        echo "nextpnr failed: no bitstream written"; exit 1; }

# Fmax: nextpnr checks the 25 MHz target itself; MIN_FMAX can ask for more
FMAX=$(grep 'Max frequency' "$N.nextpnr.log" | tail -1 | sed 's/.*: \([0-9.]*\) MHz.*/\1/')
MIN_FMAX=${MIN_FMAX:-25.0}
grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|Max frequency' "$N.nextpnr.log" | tail -8
if [ -z "$FMAX" ] || ! awk -v f="$FMAX" -v m="$MIN_FMAX" 'BEGIN { exit !(f >= m) }'; then
    rm -f "$N.asc"
    echo "Fmax ${FMAX:-?} MHz is below MIN_FMAX ($MIN_FMAX MHz; the clock is 25.0 MHz): no bitstream written"
    echo "(try SEED=N or NEXTPNR_ARGS=\"--seed N\", tools/seeds.sh, or shorten the critical path: see HANDOFF.md; the Fmax depends on the toolchain)"
    exit 1
fi
icepack "$N.asc" "$N.bin"
# the file must be the design that was placed: unpack it and pack it again, the same bytes
iceunpack "$N.bin" "$N.unpacked.asc" && icepack "$N.unpacked.asc" "$N.roundtrip.bin" && cmp -s "$N.bin" "$N.roundtrip.bin" \
    || { rm -f "$N.bin"; echo "the bitstream does not survive iceunpack + icepack: no bitstream written"; exit 1; }
rm -f "$N.unpacked.asc" "$N.roundtrip.bin"
echo "Fmax $FMAX MHz ($(awk -v f="$FMAX" 'BEGIN { printf "%.0f", (f / 25.0 - 1) * 100 }') % over the 25.0 MHz clock), built with: $TC_DESC" | tee -a "$N.toolchain"
awk -v f="$FMAX" 'BEGIN { exit !(f < 28.0) }' && echo "note: under 28 MHz (a 12 % margin; blit-0.1 has 18-25 %): the bitstream closes the 25.0 MHz clock and no more"
mkdir -p "$HERE/bitstreams"
cp "$N.bin" "$RELEASE"
echo "release bitstream: $RELEASE"
ls -l "$N.bin" "$RELEASE"
