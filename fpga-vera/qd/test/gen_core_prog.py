#!/usr/bin/env python3
"""Random program for the QDE core lockstep test: gen_core_prog.py SEED NBLOCKS > prog.s
Straight code, forward skips, counted loops, calls and returns, indirect jumps, memory, LDP, the
multiplier and the shifts.  Registers r12-r15 are reserved (addresses and the loop counter)."""
import random, sys
seed, nblocks = int(sys.argv[1]), int(sys.argv[2])
R = random.Random(seed)
lab = [0]
subs = []
def L(p): lab[0] += 1; return "%s%d" % (p, lab[0])
def r(): return "r%d" % R.randrange(12)
def simple():
    k = R.randrange(40)
    if k < 10:
        return "%s %s, %s" % (R.choice(["ADD","ADC","SUB","SBC","AND","OR","XOR","CMP","TST","MINS","MAXS","MOV"]), r(), r())
    if k < 12: return "%s %s, %s" % (R.choice(["NEG","NOT"]), r(), r())
    if k < 14: return "MUL %s, %s\n MFH %s" % (r(), r(), r())
    if k < 15: return "MFH %s" % r()
    if k < 18: return "%s %s, %s" % (R.choice(["SHL","SHR","SAR"]), r(), r())
    if k < 20: return "%s %s, #%d" % (R.choice(["SHL","SHR","SAR"]), r(), R.randrange(16))
    if k < 22: return "%s %s" % (R.choice(["SWAP","SEXT","ZEXT","RRC","RLC"]), r())
    if k < 24: return "LDI %s, #%d" % (r(), R.randrange(256))
    if k < 25: return "LUI %s, #%d" % (r(), R.randrange(256))
    if k < 27: return "ADD %s, #%d" % (r(), R.randrange(-128, 128))
    if k < 28: return "CMP %s, #%d" % (r(), R.randrange(-128, 128))
    if k < 29: return "AND %s, #%d" % (r(), R.randrange(256))
    if k < 30: return "LI %s, %d" % (r(), R.randrange(65536))
    if k < 32: return "LI r12, %d\n LD %s, [r12+%d]" % (R.randrange(520), r(), R.randrange(16))
    if k < 34: return "LI r12, %d\n ST %s, [r12+%d]" % (R.randrange(520), r(), R.randrange(16))
    if k < 35: return "LDA %s, %d" % (r(), R.randrange(256))
    if k < 36: return "STA %s, %d" % (r(), R.randrange(256))
    if k < 37: return "LI r13, %d\n LDP %s, [r13]" % (R.randrange(0, 200), r())
    if k < 38: return "IN %s, %s" % (r(), R.choice(["FCNT","BSTAT","SCAN","VERS"]))
    if k < 39: return "OUT %s, %s" % (R.choice(["PUTB","VAL","VAH","BIDX","IRQ","CURX"]), r())
    return "INC %s" % r()
out = ["main:"]
for _ in range(nblocks):
    k = R.randrange(10)
    if k < 4:
        out += [simple() for _ in range(R.randrange(1, 6))]
    elif k < 6:
        l = L("skip")
        out += [simple(), "B%s %s" % (R.choice(["EQ","NE","CS","CC","MI","PL","VS","VC","HI","LS","GE","LT","GT","LE","AL"]), l)]
        out += [simple() for _ in range(R.randrange(1, 4))]
        out += [l + ":"]
    elif k < 7:
        l = L("loop")
        out += ["LDI r15, #%d" % R.randrange(1, 6), l + ":"] + [simple() for _ in range(R.randrange(1, 4))]
        out += ["DEC r15", "BNE " + l]
    elif k < 8:
        s = L("sub"); subs.append(s)
        out += [R.choice(["CALL %s" % s, "LI r14, %s\n CALLR r14" % s])]
    elif k < 9:
        l = L("jmp")
        out += [R.choice(["JMP %s" % l, "LI r14, %s\n JR r14" % l, "J%s %s" % (R.choice(["EQ","NE","CS","LT","GE"]), l)]), "ADD r0, r1", l + ":"]
    else:
        out += [simple()]
out += ["done: JMP done"]
for s in subs:
    out += [s + ":"] + [simple() for _ in range(R.randrange(1, 5))] + ["RET"]
print("\n".join(out))
