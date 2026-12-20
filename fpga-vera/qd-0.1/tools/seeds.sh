#!/bin/sh
# seeds.sh [N] [JOBS] - nextpnr on out/qd.json (after ./build.sh) with the seeds 0 .. N-1 (default 8), JOBS at a time
# (default 2), the same arguments as build.sh, and the Fmax of each: the placement depends on the seed and the toolchain.
# Writes nothing in out/: the files are in $TMPDIR/qd-0.1-seeds.  Then SEED=n ./build.sh builds that one.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/toolchain.sh"
N=${1:-8}
JOBS=${2:-2}
D=${TMPDIR:-/tmp}/qd-0.1-seeds
[ -f "$HERE/out/qd.json" ] || { echo "run ./build.sh first (it makes out/qd.json)"; exit 1; }
mkdir -p "$D"
export HERE D
seq 0 $((N - 1)) | xargs -P "$JOBS" -I{} sh -c 'nextpnr-ice40 --up5k --package sg48 --freq 25 --json "$HERE/out/qd.json" \
    --pcf "$HERE/vera_module.pcf" --asc "$D/s{}.asc" -l "$D/s{}.log" -q --seed {} > /dev/null 2>&1; true'
for s in $(seq 0 $((N - 1))); do
    printf 'seed %s: %s\n' "$s" "$(grep 'Max frequency' "$D/s$s.log" 2>/dev/null | tail -1 | sed 's/.*: \([0-9.]*\) MHz (\(.*\))/\1 MHz (\2)/;s/^Info: //')"
done
