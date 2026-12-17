#!/usr/bin/env python3
"""Golden rule: the hardware does not change.

Checks that blit-0.1/vera_module.pcf (nextpnr) assigns every port of the
top module to exactly the same physical pin as the original Radiant
constraints of the VERA module (48.0.1/.../vera_module.pdc), and that the
top module of blit-0.1 declares exactly the same ports (name, direction,
width) as the original top module.

Usage: check_pins.py        (exit status 0 = unchanged, 1 = hardware changed)
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
ORIG = HERE.parent / "48.0.1" / "vera-module-48.0.1" / "fpga" / "source"


def read_pdc(path):
    pins = {}
    for line in path.read_text().splitlines():
        m = re.match(r"ldc_set_location -site \{(\d+)\} \[get_ports (?:\{(.+)\}|(\S+))\]\s*$", line)
        if m:
            pins[m.group(2) or m.group(3)] = int(m.group(1))
    return pins


def read_pcf(path):
    pins = {}
    for line in path.read_text().splitlines():
        m = re.match(r"set_io (\S+) (\d+)\s*$", line)
        if m:
            pins[m.group(1)] = int(m.group(2))
    return pins


def top_ports(path):
    """(direction, width, name) of every port of module top, in order."""
    text = path.read_text()
    text = re.sub(r"//[^\n]*", "", text)
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    head = re.search(r"module\s+top\s*\((.*?)\)\s*;", text, flags=re.S).group(1)
    ports = []
    for item in head.split(","):
        m = re.match(r"\s*(input|output|inout)\s+(?:wire|reg)?\s*(\[[^\]]+\])?\s*(\w+)\s*$", item)
        if not m:
            sys.exit("cannot parse port: %r" % item)
        ports.append((m.group(1), re.sub(r"\s+", "", m.group(2) or ""), m.group(3)))
    return ports


def main():
    bad = 0
    pdc = read_pdc(ORIG / "vera_module.pdc")
    pcf = read_pcf(HERE / "vera_module.pcf")
    for name in sorted(set(pdc) | set(pcf)):
        if pdc.get(name) != pcf.get(name):
            print("PIN DIFFERS  %-16s original=%s blit-0.1=%s" % (name, pdc.get(name), pcf.get(name)))
            bad += 1
    old = top_ports(ORIG / "top.v")
    new = top_ports(HERE / "src" / "top.v")
    if old != new:
        bad += 1
        print("TOP PORTS DIFFER")
        for o, n in zip(old, new):
            if o != n:
                print("  original:", o, " blit-0.1:", n)
        if len(old) != len(new):
            print("  port count: original %d, blit-0.1 %d" % (len(old), len(new)))
    if bad:
        print("HARDWARE CHECK FAILED")
        return 1
    print("hardware check OK: %d pins identical to the original pdc, %d top ports identical" % (len(pcf), len(new)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
