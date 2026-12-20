#!/bin/sh
# QDE core against the instruction set simulator: random programs, state compared at every instruction.
# Usage: test/run_core.sh [NPROGS] [NBLOCKS] [NINSTR]
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${TMPDIR:-/tmp}/qd-core.$$
mkdir -p "$OUT"; trap 'rm -rf "$OUT"' EXIT
NP=${1:-20}; NB=${2:-60}; NI=${3:-3000}
cc -O2 -Wall -o "$OUT/iss_trace" "$HERE/iss_trace.c"
iverilog -g2005 -o "$OUT/core" "$HERE/tb_qde_core.v" "$HERE/../src/qde_core.v"
i=1
while [ $i -le $NP ]; do
    python3 "$HERE/gen_core_prog.py" $i $NB > "$OUT/p.s"
    python3 "$HERE/../tools/qdasm.py" "$OUT/p.s" -o "$OUT/p.hex" 2>/dev/null
    "$OUT/iss_trace" "$OUT/p.hex" $NI > "$OUT/iss.txt"
    (cd "$OUT" && vvp core +HEX=p.hex +N=$NI | grep -q PASS-DONE) || { echo "FAIL: RTL did not finish (seed $i)"; exit 1; }
    if ! cmp -s "$OUT/iss.txt" "$OUT/rtl_trace.txt"; then
        echo "FAIL: seed $i differs:"; diff "$OUT/iss.txt" "$OUT/rtl_trace.txt" | head -8; cp "$OUT/p.s" /tmp/qd-core-fail.s; exit 1
    fi
    i=$((i + 1))
done
echo "PASS qde_core: $NP random programs of $NI instructions, identical to the ISS"
