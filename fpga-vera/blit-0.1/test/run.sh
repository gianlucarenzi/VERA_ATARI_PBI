#!/bin/sh
# Regression tests of blit-0.1 (Icarus Verilog).  Usage: test/run.sh [i2s|addr|top|sprites]
# With no argument runs everything.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../src
ORIG=$HERE/../../48.0.1/vera-module-48.0.1/fpga/source
OUT=${TMPDIR:-/tmp}/blit-0.1-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
WHAT=${1:-all}

python3 -I "$HERE/../check_pins.py"

if [ "$WHAT" = all ] || [ "$WHAT" = i2s ]; then
    # idle I2S against the original dacif.v
    iverilog -g2005 -o "$OUT/i2s" "$HERE/tb_i2s_idle.v" "$SRC/i2s_idle.v" "$ORIG/audio/dacif.v"
    vvp "$OUT/i2s" | tee "$OUT/i2s.log"
    grep -q '^PASS i2s_idle' "$OUT/i2s.log"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = addr ]; then
    # addr_data against the original, on everything but the removed FX functions
    sed 's/^module addr_data(/module addr_data_ref(/' "$ORIG/addr_data.v" > "$OUT/addr_data_ref.v"
    iverilog -g2005 -o "$OUT/addr" "$HERE/tb_addr_data_diff.v" "$OUT/addr_data_ref.v" "$SRC/addr_data.v"
    vvp "$OUT/addr" | tee "$OUT/addr.log"
    grep -q '^PASS addr_data' "$OUT/addr.log"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = top ]; then
    # whole top through the bus pins.  The Radiant IP (palette / sprite RAM) are
    # replaced by the behavioural models of the original simulation.
    for m in palette_ram sprite_ram; do
        sed 's/^module '$m'(/module '$m'(\n    input  wire        rst_i,/' "$ORIG/sim/$m.v" > "$OUT/$m.v"
    done
    FILES=$(find "$SRC" -name '*.v' | sort)
    iverilog -g2005 -o "$OUT/top" "$HERE/tb_top_smoke.v" $FILES "$OUT/palette_ram.v" "$OUT/sprite_ram.v"
    vvp "$OUT/top" | tee "$OUT/top.log"
    grep -q '^PASS top smoke' "$OUT/top.log"
fi
if [ "$WHAT" = all ] || [ "$WHAT" = sprites ]; then
    # one frame with six sprites, hashed on the VGA pins (sprite search retiming must not change it)
    for m in palette_ram sprite_ram; do
        sed 's/^module '$m'(/module '$m'(\n    input  wire        rst_i,/' "$ORIG/sim/$m.v" > "$OUT/$m.v"
    done
    FILES=$(find "${SPRITES_SRC:-$SRC}" -name '*.v' | sort)   # SPRITES_SRC: another src/ to compare against
    GOLDEN=${SPRITES_GOLDEN:-3522708287}      # hash of the frame drawn by the sprite code of 48.0.1 (decimal); 0 = print only
    iverilog -g2005 -Ptb_sprites.GOLDEN=$GOLDEN -o "$OUT/sprites" "$HERE/tb_sprites.v" $FILES "$OUT/palette_ram.v" "$OUT/sprite_ram.v"
    vvp "$OUT/sprites" | tee "$OUT/sprites.log"
    grep -q '^PASS sprites' "$OUT/sprites.log"
fi
echo "ALL TESTS PASSED ($WHAT)"
