#!/bin/sh
# Build a VERA bitstream from the X16Community vera-module sources with the
# open-source toolchain (Yosys, nextpnr-ice40, icepack) instead of Lattice
# Radiant.  The Radiant primitives and IP are replaced by radiant_shims.v.
#
# Usage: oss/build.sh <version>      e.g. oss/build.sh 48.0.1
# Out:   oss/out/VERA_<version>_oss.bin (+ .json, .asc, logs)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
V=${1:?usage: $0 <version, e.g. 48.0.1>}
SRC=$HERE/../$V/vera-module-$V/fpga/source
RDF=$SRC/../vera_module.rdf
# -dsp maps the PCM volume multipliers to SB_MAC16 (as Radiant does); the
# pmi_dsp shim keeps its own hierarchy, otherwise DSP inference merged
# unrelated nets into its outputs.  -noabc9 gives the fewest LCs (Yosys 0.52).
[ -f "$RDF" ] || { echo "no $RDF"; exit 1; }
OUT=$HERE/out
mkdir -p "$OUT"
N=$OUT/VERA_${V}_oss

# Work on a copy of the sources.  Radiant accepts the same continuous
# assignment written twice (graphics/sprite_line_buffer.v: wr_data_1/2),
# Yosys sees two drivers: drop exact duplicate "assign" lines.
WORK=$OUT/src-$V
rm -rf "$WORK"
cp -r "$SRC" "$WORK"
python3 - "$WORK" <<'PY'
import pathlib, sys
for p in pathlib.Path(sys.argv[1]).rglob("*.v"):
    if {"generated", "sim"} & set(p.parts):
        continue
    seen, out, dropped = set(), [], 0
    for line in p.read_text().splitlines(keepends=True):
        key = line.strip()
        if key.startswith("assign ") and key in seen:
            dropped += 1
            continue
        seen.add(key)
        out.append(line)
    if dropped:
        p.write_text("".join(out))
        print("dropped %d duplicate assign(s) in %s" % (dropped, p.name))
PY
SRC=$WORK

# Verilog sources of the Radiant project, without the IPX modules (shims)
FILES=$(sed -n 's/.*<Source name="\(source\/[^"]*\.v\)" type="Verilog".*/\1/p' "$RDF" |
        sed "s|^source/|$SRC/|" | tr '\n' ' ')

# $readmemh("palette_ram.mem") is relative to the working directory
cd "$SRC"
yosys -q -l "$N.yosys.log" -p "read_verilog -D__YOSYS__ $FILES $HERE/radiant_shims.v; \
    synth_ice40 -top top -dsp -noabc9 -json $N.json"
nextpnr-ice40 --up5k --package sg48 --freq 25 --json "$N.json" --pcf "$HERE/vera_module.pcf" \
    --asc "$N.asc" -l "$N.nextpnr.log" -q
icepack "$N.asc" "$N.bin"
grep -E 'ICESTORM_(LC|RAM|SPRAM|DSP)|SB_IO|Max frequency' "$N.nextpnr.log" | tail -8
ls -l "$N.bin"
