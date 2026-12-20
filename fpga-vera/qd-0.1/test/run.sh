#!/bin/sh
# Regression tests of qd-0.1 (Icarus Verilog, a C compiler, Python: no FPGA toolchain needed).
# Usage: test/run.sh [pins|i2s|addr|blit|core|fw|desktop|sys|rtl|video]       (no argument: everything but rtl and video)
#   pins   the hardware did not change (same pins and ports as the original VERA module)
#   i2s    the idle audio clocks against the original dacif.v
#   addr   addr_data against the original
#   blit   blitter + vram_if + RAM against the C model of the blitter (blit_model.c)
#   core   the QDE processor against the instruction set simulator, random programs in lockstep
#   fw     the firmware (fw/*.s) on the simulator against the C reference of QuickDraw (qd_ref.h),
#          random scenes, every group of commands
#   desktop the whole chip after the power-on: the engine paints the gray desktop and turns the VGA on
#   sys    the bus-level features of the whole chip: discovery, FIFOs, system commands, halt, loader
#   rtl    the whole chip (top.v) against the same reference through the bus registers (slow: minutes)
#   video  the display and the cursor against a model in the testbench (slow: about 10 minutes)
# Environment: SEEDS=n (fw: how many seeds, default 60), RTL_ARGS="seeds scenes cmds groups jobs".
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../src
ORIG=$HERE/../../48.0.1/vera-module-48.0.1/fpga/source
OUT=${TMPDIR:-/tmp}/qd-0.1-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
WHAT=${1:-all}

for t in iverilog vvp cc python3; do
    command -v "$t" >/dev/null 2>&1 || { echo "test/run.sh: $t not found (apt install iverilog gcc python3)"; exit 1; }
done

if [ "$WHAT" = all ] || [ "$WHAT" = pins ]; then
    python3 -I "$HERE/../check_pins.py"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = i2s ]; then
    iverilog -g2005 -o "$OUT/i2s" "$HERE/tb_i2s_idle.v" "$SRC/i2s_idle.v" "$ORIG/audio/dacif.v"
    vvp "$OUT/i2s" | tee "$OUT/i2s.log"
    grep -q '^PASS i2s_idle' "$OUT/i2s.log"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = addr ]; then
    sed 's/^module addr_data(/module addr_data_ref(/' "$ORIG/addr_data.v" > "$OUT/addr_data_ref.v"
    iverilog -g2005 -o "$OUT/addr" "$HERE/tb_addr_data_diff.v" "$OUT/addr_data_ref.v" "$SRC/addr_data.v"
    vvp "$OUT/addr" | tee "$OUT/addr.log"
    grep -q '^PASS addr_data' "$OUT/addr.log"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = blit ]; then
    # three levels of RAM contention by random readers (1/2: a reader asks in half of the free cycles;
    # 1/64: about the real display)
    cc -O2 -Wall -o "$OUT/blit_model" "$HERE/blit_model.c"
    iverilog -g2005 -o "$OUT/blit" "$HERE/tb_blitter.v" "$SRC/blitter.v" "$SRC/vram_if.v" "$SRC/main_ram.v"
    for cfg in "1 2000 2" "2 2000 8" "3 2000 64"; do
        set -- $cfg
        "$OUT/blit_model" "$1" "$2" > "$OUT/cases.txt"
        (cd "$OUT" && vvp blit +CASES=cases.txt +CONT="$3") | tee "$OUT/blit.log"
        grep -q '^PASS blitter' "$OUT/blit.log"
    done
fi

if [ "$WHAT" = all ] || [ "$WHAT" = core ]; then
    sh "$HERE/run_core.sh" 30 60 4000
fi

if [ "$WHAT" = all ] || [ "$WHAT" = fw ]; then
    python3 -I "$HERE/../tools/qdasm.py" "$HERE/../fw/qd.s" -o "$OUT/qd.hex" -l "$OUT/qd.lst"
    cc -O2 -Wall -Wno-unused-function -o "$OUT/qd_test" "$HERE/qd_test.c"
    n=${SEEDS:-60}; fails=0; s=1
    while [ $s -le "$n" ]; do
        # every group, then lines, copies and text on their own (they need their own bursts to hit the clip cases)
        for g in 511 5 16 32 128 256; do
            "$OUT/qd_test" "$OUT/qd.hex" $s 6 100 $g > "$OUT/fw.log" 2>&1 || { echo "FAIL fw: seed $s groups $g"; head -5 "$OUT/fw.log"; fails=$((fails + 1)); }
        done
        s=$((s + 1))
    done
    [ $fails -eq 0 ] || exit 1
    echo "PASS fw: $n seeds x 4 group mixes, firmware equal to the reference"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = desktop ]; then
    python3 -I "$HERE/../tools/qdasm.py" "$HERE/../fw/qd.s" -o "$OUT/qd_fw.hex" > /dev/null
    iverilog -g2012 -o "$OUT/desk" "$HERE/tb_qd_desktop.v" "$SRC/top.v" "$SRC/qde_sys.v" "$SRC/qde_core.v" "$SRC/mono_video.v" \
        "$SRC/blitter.v" "$SRC/addr_data.v" "$SRC/vram_if.v" "$SRC/main_ram.v" "$SRC/reset_sync.v" "$SRC/i2s_idle.v" "$SRC/spi/spictrl.v"
    (cd "$OUT" && vvp desk) | tee "$OUT/desk.log"
    grep -q '^PASS desktop' "$OUT/desk.log"
fi

if [ "$WHAT" = all ] || [ "$WHAT" = sys ]; then
    python3 -I "$HERE/../tools/qdasm.py" "$HERE/../fw/qd.s" -o "$OUT/qd_fw.hex" > /dev/null
    iverilog -g2012 -DQD_SIM_NODESKTOP -o "$OUT/sys" "$HERE/tb_qd_sys.v" "$SRC/top.v" "$SRC/qde_sys.v" "$SRC/qde_core.v" "$SRC/mono_video.v" \
        "$SRC/blitter.v" "$SRC/addr_data.v" "$SRC/vram_if.v" "$SRC/main_ram.v" "$SRC/reset_sync.v" "$SRC/i2s_idle.v" "$SRC/spi/spictrl.v"
    (cd "$OUT" && vvp sys) | tee "$OUT/sys.log"
    grep -q '^PASS qd_sys' "$OUT/sys.log"
fi

if [ "$WHAT" = rtl ]; then
    # shellcheck disable=SC2086
    sh "$HERE/run_rtl.sh" ${RTL_ARGS:-4 2 40 511}
fi

if [ "$WHAT" = video ]; then
    iverilog -g2012 -o "$OUT/video" "$HERE/tb_mono_video.v" "$SRC/mono_video.v"
    vvp "$OUT/video" | tee "$OUT/video.log"
    grep -q '^PASS mono_video' "$OUT/video.log"
fi
echo "ALL TESTS PASSED ($WHAT)"
