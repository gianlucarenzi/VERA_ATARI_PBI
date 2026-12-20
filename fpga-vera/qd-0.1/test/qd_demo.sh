#!/bin/sh
# The example of README.md: the command stream of tools/qd_demo.py on the firmware of the bitstream, the screen as a PNG.
#   test/qd_demo.sh [out.png]        default: doc/veraqd-demo.png
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${TMPDIR:-/tmp}/qd-0.1-demo.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
PNG=${1:-$HERE/../doc/veraqd-demo.png}
python3 -I "$HERE/../tools/qdasm.py" "$HERE/../fw/qd.s" -o "$OUT/qd.hex" > /dev/null
python3 -I "$HERE/../tools/qd_demo.py" stream "$OUT/demo.bin"
cc -O2 -Wall -Wno-unused-function -o "$OUT/qd_demo" "$HERE/qd_demo.c"
"$OUT/qd_demo" "$OUT/qd.hex" "$OUT/demo.bin" "$OUT/demo.pbm"
mkdir -p "$(dirname "$PNG")"
python3 -I "$HERE/../tools/qd_demo.py" png "$OUT/demo.pbm" "$PNG"
echo "$PNG"
