#!/bin/sh
# The whole chip (src/top.v) against the reference model of QuickDraw (test/qd_ref.h), through the bus
# registers: random scenes of qd_test are played by tb_qd_top.v and the VRAM and the answers compared.
# Usage: [QD_PIC=1] test/run_rtl.sh [NSEEDS] [NSCENES] [NCMDS] [GROUPS] [JOBS]
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$HERE/../src"
OUT=${TMPDIR:-/tmp}/qd-rtl.$$
mkdir -p "$OUT"; trap 'rm -rf "$OUT"' EXIT
NS=${1:-4}; NSC=${2:-2}; NC=${3:-40}; GR=${4:-511}; JOBS=${5:-$(nproc)}
python3 "$HERE/../tools/qdasm.py" "$HERE/../fw/qd.s" -o "$OUT/qd.hex" > /dev/null
cp "$OUT/qd.hex" "$OUT/qd_fw.hex"
cc -O2 -Wall -Wno-unused-function -o "$OUT/qd_test" "$HERE/qd_test.c"
iverilog -g2012 -DQD_SIM_NODESKTOP -o "$OUT/tb.vvp" "$HERE/tb_qd_top.v" "$SRC/top.v" "$SRC/qde_sys.v" \
    "$SRC/qde_core.v" "$SRC/mono_video.v" "$SRC/blitter.v" "$SRC/addr_data.v" "$SRC/vram_if.v" \
    "$SRC/main_ram.v" "$SRC/reset_sync.v" "$SRC/i2s_idle.v" "$SRC/spi/spictrl.v"
s=1; : > "$OUT/jobs"
while [ $s -le $NS ]; do
    mkdir -p "$OUT/s$s"
    QD_RTL="$OUT/s$s" "$OUT/qd_test" "$OUT/qd.hex" $s $NSC $NC $GR > /dev/null
    NJS=$(ls "$OUT/s$s"/*.len | wc -l)     # QD_PIC: a scene is recorded and then run again from the VRAM: two scenes of the testbench (one when the list did not fit)
    k=0; while [ $k -lt $NJS ]; do echo "$OUT/s$s $k" >> "$OUT/jobs"; k=$((k + 1)); done
    s=$((s + 1))
done
cd "$OUT"
xargs -P "$JOBS" -L 1 sh -c 'vvp tb.vvp +DIR=$0 +SC=$1 +HEX=qd.hex +MAXCLK=400000000 | grep -E "^(PASS|FAIL)" | sed "s|^|$(basename $0) |"' < "$OUT/jobs" > "$OUT/log"
cat "$OUT/log" | grep FAIL || true
NP=$(grep -c " PASS" "$OUT/log" || true); NF=$(grep -c " FAIL" "$OUT/log" || true); NJ=$(wc -l < "$OUT/jobs")
if [ "$NF" -gt 0 ] || [ "$NP" -ne "$NJ" ]; then echo "FAIL rtl: $NP of $NJ scenes pass"; exit 1; fi
echo "PASS rtl: $NJ scenes ($NS seeds x $NSC) of $NC commands, whole chip equal to the reference"
