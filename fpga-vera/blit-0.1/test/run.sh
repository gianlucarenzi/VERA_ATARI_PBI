#!/bin/sh
# Regression tests of blit-0.1 (Icarus Verilog).  Usage: test/run.sh [i2s|addr|top|sprites|blit|layers]
# With no argument runs everything.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../src
ORIG=$HERE/../../48.0.1/vera-module-48.0.1/fpga/source
OUT=${TMPDIR:-/tmp}/blit-0.1-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
WHAT=${1:-all}

# no FPGA toolchain here: only Icarus Verilog, a C compiler and Python (same on Debian 11 and 13)
for t in iverilog vvp cc python3; do
    command -v "$t" >/dev/null 2>&1 || { echo "test/run.sh: $t not found (apt install iverilog gcc python3)"; exit 1; }
done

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
if [ "$WHAT" = all ] || [ "$WHAT" = blit ]; then
    # blitter + vram_if + RAM against the C model (blit_model.c), three levels of RAM contention
    # by random readers (1/2: a reader asks in half of the free cycles; 1/64: about the real video)
    cc -O2 -Wall -o "$OUT/blit_model" "$HERE/blit_model.c"
    iverilog -g2005 -o "$OUT/blit" "$HERE/tb_blitter.v" "$SRC/blitter.v" "$SRC/vram_if.v" "$SRC/main_ram.v"
    for cfg in "1 2000 2" "2 2000 8" "3 2000 64"; do
        set -- $cfg
        "$OUT/blit_model" "$1" "$2" > "$OUT/cases.txt"
        (cd "$OUT" && vvp blit +CASES=cases.txt +CONT="$3") | tee "$OUT/blit.log"
        grep -q '^PASS blitter' "$OUT/blit.log"
    done
fi
if [ "$WHAT" = all ] || [ "$WHAT" = layers ]; then
    # layer_renderer against the reference copy of the original (test/layer_renderer_ref.v): same
    # pixels in the line buffer, and never more clocks per line, in every depth / tile size / flip /
    # scroll mode, with 1, 3 and 4 clocks of RAM latency
    iverilog -g2005 -o "$OUT/layers" "$HERE/tb_layer_diff.v" "$SRC/graphics/layer_renderer.v" "$HERE/layer_renderer_ref.v"
    for lat in 1 3 4; do
        vvp "$OUT/layers" +SEED=$((lat + 10)) +LINES=1200 +LAT=$lat | tee "$OUT/layers.log"
        grep -q '^PASS layer_renderer' "$OUT/layers.log"
    done
fi
echo "ALL TESTS PASSED ($WHAT)"
