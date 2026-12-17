#!/bin/sh
# Picks the FPGA toolchain (Yosys, nextpnr-ice40, icepack).  Sourced by build.sh and
# test/gatelevel.sh; `sh toolchain.sh` alone only prints what it would use.
#
# The project is worked on from two computers with different toolsets:
#   office    Debian 11: the system Yosys is 0.9 (too old)  -> oss-cad-suite in ~/oss-cad-suite
#   Debian 13 machine:   system Yosys 0.52 + nextpnr 0.7 are enough (no oss-cad-suite there)
# Rules, the first that applies:
#   TOOLCHAIN=system     use whatever is in PATH, whatever its version (only warns if too old)
#   OSS_CAD_SUITE=DIR    use DIR (it must contain the `environment` file of oss-cad-suite)
#   ~/oss-cad-suite      if it has an `environment` file: use it (the reference toolchain)
#   otherwise            the tools in PATH, if Yosys >= MIN_YOSYS (default 0.30), else stop
#
# Both toolchains pass; the numbers differ a little (README.md, "Stato"):
#   oss-cad-suite Yosys 0.57 + nextpnr 0.9   5142 LC  31.8 MHz (worst of 24 seeds 29.6)
#   Debian 13     Yosys 0.52 + nextpnr 0.7   5141 LC  30.8 MHz (one seed)
# The bitstreams are not identical: build.sh writes out/blit.toolchain next to out/blit.bin.
#
# Sets: TC_YOSYS TC_NEXTPNR TC_DESC (and PATH when oss-cad-suite is used).
# oss-cad-suite's `environment` is a bash script: under another shell this re-executes
# the calling script with bash (so it is meant to be sourced from script files, not from a prompt).

tc_die() { echo "toolchain: $*" >&2; exit 1; }
tc_yosys_version() { yosys -V 2>/dev/null | sed -n 's/^Yosys \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | head -n 1; }
tc_nextpnr_version() { nextpnr-ice40 --version 2>&1 | sed -n 's/.*(Version \(.*\)).*/\1/p' | sed 's/^nextpnr-//' | head -n 1; }
tc_at_least() { awk -v v="$1" -v m="$2" 'BEGIN { split(v, a, "."); split(m, b, "."); exit !(a[1] * 1000 + a[2] >= b[1] * 1000 + b[2]) }'; }

MIN_YOSYS=${MIN_YOSYS:-0.30}
TC_DIR=
if [ "${TOOLCHAIN:-}" != system ]; then
    if [ -n "${OSS_CAD_SUITE:-}" ]; then
        TC_DIR=$OSS_CAD_SUITE
        [ -f "$TC_DIR/environment" ] || tc_die "OSS_CAD_SUITE=$TC_DIR has no 'environment' file"
    elif [ -f "$HOME/oss-cad-suite/environment" ]; then
        TC_DIR=$HOME/oss-cad-suite
    fi
fi

if [ -n "$TC_DIR" ]; then
    if [ -z "${BASH_VERSION:-}" ]; then
        command -v bash >/dev/null 2>&1 || tc_die "oss-cad-suite needs bash, which is not installed"
        [ -z "${TC_REEXEC:-}" ] || tc_die "cannot switch to bash to load $TC_DIR/environment"
        TC_REEXEC=1
        export TC_REEXEC
        exec bash "$0" "$@"
    fi
    case $- in *e*) tc_e=1 ;; *) tc_e= ;; esac
    set +e
    # shellcheck disable=SC1090,SC1091
    . "$TC_DIR/environment"
    tc_rc=$?
    [ -z "$tc_e" ] || set -e
    [ "$tc_rc" -eq 0 ] || tc_die "loading $TC_DIR/environment failed (status $tc_rc)"
    case $(command -v yosys 2>/dev/null) in
        "$TC_DIR"/*) ;;
        *) PATH="$TC_DIR/bin:$TC_DIR/py3bin:$PATH"; export PATH ;;   # `environment` did not do it
    esac
    case $(command -v yosys 2>/dev/null) in
        "$TC_DIR"/*) ;;
        *) tc_die "no yosys under $TC_DIR after loading its environment" ;;
    esac
fi

for tc_t in yosys nextpnr-ice40 icepack; do
    command -v "$tc_t" >/dev/null 2>&1 || tc_die "$tc_t not found.  Install oss-cad-suite (YosysHQ/oss-cad-suite-build releases, linux-x64) in ~/oss-cad-suite, or the yosys, nextpnr-ice40 and fpga-icestorm packages."
done

TC_YOSYS=$(tc_yosys_version)
TC_NEXTPNR=$(tc_nextpnr_version)
[ -n "$TC_YOSYS" ] || tc_die "cannot read the version of $(command -v yosys)"
if ! tc_at_least "$TC_YOSYS" "$MIN_YOSYS"; then
    if [ "${TOOLCHAIN:-}" = system ]; then
        echo "toolchain: WARNING Yosys $TC_YOSYS is older than $MIN_YOSYS: results are not those of the README" >&2
    else
        tc_die "Yosys $TC_YOSYS (in $(dirname "$(command -v yosys)")) is too old, this project needs >= $MIN_YOSYS (tested: 0.52, 0.57).
  Install oss-cad-suite (YosysHQ/oss-cad-suite-build releases, linux-x64) in ~/oss-cad-suite or point OSS_CAD_SUITE at it.
  TOOLCHAIN=system forces the tools in PATH anyway."
    fi
fi

if [ -n "$TC_DIR" ]; then
    TC_DESC="oss-cad-suite ($TC_DIR): Yosys $TC_YOSYS, nextpnr-ice40 ${TC_NEXTPNR:-?}"
else
    TC_DESC="system ($(dirname "$(command -v yosys)")): Yosys $TC_YOSYS, nextpnr-ice40 ${TC_NEXTPNR:-?}"
fi
echo "toolchain: $TC_DESC"
