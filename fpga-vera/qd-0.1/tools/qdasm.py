#!/usr/bin/env python3
"""qdasm - assembler of the QDE (QuickDraw Engine) of qd-0.1.

    qdasm.py fw/qd.s -o src/qd_fw.hex [-l out.lst] [-s out.sym]

The ISA is described in README.md ("The QDE instruction set"); the same table is
implemented by src/qde_core.v and test/qde_iss.c.  16 bit instructions, 4096 words of
program memory, 16 registers r0-r15, data memory of 512 words.

Syntax
    label:                      a label (word address in the program memory)
    .org N                      continue at word N
    .word e, e, ...             data words
    .equ NAME, expr             constant       .reg NAME, rN   register alias
    .macro NAME p1, p2 ... / .endm    text macro; \\p1 is a parameter, \\@ a unique number
    ; comment                   (also //)
Operands: rN or an alias, #expr = immediate, [ra+off] = memory (off 0..15), expr = a number or
label.  Expressions: + - * / % & | ^ ~ << >> ( ) and lo(x) hi(x), numbers 10 0x1F 0b101 'a'.

Instructions (rd, ra registers; i an immediate)
    MOV ADD ADC SUB SBC AND OR XOR CMP TST MINS MAXS MUL  rd, ra      (add #i for the immediate forms)
    MFH rd | NEG rd, ra | NOT rd, ra
    SHL SHR SAR rd, ra|#i      SWAP SEXT ZEXT RRC RLC rd
    LDI rd,#i  LUI rd,#i  LI rd,#expr (1 or 2 words)  ADDI/SUB/CMP/AND with #i
    INC rd  DEC rd  CLR rd  NOP
    LD rd,[ra+off]  ST rd,[ra+off]  LDA rd,addr  STA rd,addr  (data memory word addresses)
    B BEQ BNE BCS BCC BMI BPL BVS BVC BHI BLS BGE BLT BGT BLE  label    (+-127 words)
    JEQ JNE ... (the same names with J): long conditional jump, always 2 words
    JMP label  CALL label  RET  JR ra  CALLR ra  LDP rd,[ra]
    IN rd,PORT  OUT PORT,ra  INW rd,PORT  OUTW PORT,ra   (PORT is a number or a name)
"""
import argparse
import re
import sys

ALU = {"MOV": 0, "ADD": 1, "ADC": 2, "SUB": 3, "SBC": 4, "AND": 5, "OR": 6, "XOR": 7, "CMP": 8,
       "TST": 9, "MINS": 10, "MAXS": 11, "MUL": 12, "MFH": 13, "NEG": 14, "NOT": 15}
SHR_RR = {"SHL": 0, "SHR": 1, "SAR": 2}
SHR_I = {"SHL": 4, "SHR": 5, "SAR": 6}
SHR_1 = {"SWAP": 7, "SEXT": 8, "ZEXT": 9, "RRC": 10, "RLC": 11}
COND = {"AL": 0, "EQ": 1, "NE": 2, "CS": 3, "CC": 4, "MI": 5, "PL": 6, "VS": 7, "VC": 8, "HI": 9,
        "LS": 10, "GE": 11, "LT": 12, "GT": 13, "LE": 14}
INV = {0: 15, 1: 2, 2: 1, 3: 4, 4: 3, 5: 6, 6: 5, 7: 8, 8: 7, 9: 10, 10: 9, 11: 12, 12: 11, 13: 14, 14: 13}
PM_WORDS = 4096

# I/O ports (names usable in IN/OUT)
PORTS_IN = {"GETB": 0, "GETC": 1, "FCNT": 2, "VRD": 3, "BSTAT": 4, "SCAN": 5, "VERS": 6, "RLEN": 7}
PORTS_OUT = {"PUTB": 0, "VAL": 1, "VAH": 2, "VWR": 3, "BIDX": 4, "BDAT": 5, "BGO": 6, "IRQ": 7,
             "CURX": 8, "CURY": 9, "CURP": 10, "CURC": 11, "COL0": 12, "COL1": 13, "VCTL": 14, "FBASE": 15,
             "SADR": 16, "SHI": 17, "SLEN": 18, "RADR": 19, "RCTL": 20, "RLIM": 21}


class AsmError(Exception):
    pass


def strip(line):
    out, q = [], False
    i = 0
    while i < len(line):
        c = line[i]
        if c == "'":
            q = not q
        if not q and (c == ";" or line.startswith("//", i)):
            break
        out.append(c)
        i += 1
    return "".join(out).strip()


class Asm:
    def __init__(self):
        self.sym = {}
        self.regs = {("r%d" % i): i for i in range(16)}
        self.macros = {}
        self.uniq = 0

    # ---- expressions -------------------------------------------------------------------
    def ev(self, text, final=False, line=None):
        t = text.strip()
        t = re.sub(r"'(.)'", lambda m: str(ord(m.group(1))), t)

        def repl(m):
            name = m.group(0)
            if name in ("lo", "hi"):
                return name
            if name in self.sym:
                return str(self.sym[name])
            if re.fullmatch(r"0[xX][0-9a-fA-F]+|0[bB][01]+|\d+", name):
                return name
            if final:
                raise AsmError("undefined symbol %s" % name)
            raise KeyError(name)

        t = re.sub(r"\b[A-Za-z_.][A-Za-z_0-9.]*\b|\b0[xX][0-9a-fA-F]+\b|\b0[bB][01]+\b|\b\d+\b", repl, t)
        try:
            return int(eval(t, {"__builtins__": {}}, {"lo": lambda x: x & 255, "hi": lambda x: (x >> 8) & 255}))
        except KeyError:
            raise
        except Exception as e:
            raise AsmError("bad expression %r (%s)" % (text, e))

    def known(self, text):
        try:
            self.ev(text)
            return True
        except KeyError:
            return False

    # ---- source reading and macros -----------------------------------------------------
    def loc(self, n):
        return "%s:%d" % (self.files[n // 100000], n % 100000)

    def read(self, path):
        import os
        lines = []
        if not hasattr(self, "files"):
            self.files, self.srcs = [], {}
        self.files.append(os.path.basename(path))
        fid = len(self.files) - 1
        for n, raw in enumerate(open(path), 1):
            s = strip(raw)
            n += fid * 100000
            self.srcs[n] = s
            m = re.match(r'^\.include\s+"([^"]+)"$', s)
            if m:
                lines.extend(self.read(os.path.join(os.path.dirname(path), m.group(1))))
                continue
            if s:
                lines.append((n, s))
        out, i = [], 0
        while i < len(lines):
            n, s = lines[i]
            if s.lower().startswith(".macro"):
                head = s.split(None, 1)[1]
                name, _, params = head.partition(" ")
                params = [p.strip() for p in params.split(",") if p.strip()]
                body = []
                i += 1
                while not lines[i][1].lower().startswith(".endm"):
                    body.append(lines[i])
                    i += 1
                self.macros[name.upper()] = (params, body)
            else:
                out.append((n, s))
            i += 1
        return out

    def expand(self, lines, depth=0):
        if depth > 12:
            raise AsmError("macro nesting too deep")
        out = []
        for n, s in lines:
            m = re.match(r"^(?:([A-Za-z_.][\w.]*):\s*)?(\S.*)?$", s)
            lab, rest = m.group(1), (m.group(2) or "")
            word = rest.split(None, 1)[0].upper() if rest else ""
            if word in self.macros:
                args = rest.split(None, 1)[1] if len(rest.split(None, 1)) > 1 else ""
                args = [a.strip() for a in split_args(args)]
                params, body = self.macros[word]
                if len(args) != len(params):
                    raise AsmError("line %d: macro %s takes %d arguments" % (n, word, len(params)))
                self.uniq += 1
                if lab:
                    out.append((n, lab + ":"))
                sub = []
                for bn, b in body:
                    t = b.replace("\\@", "_%d" % self.uniq)
                    for p, a in sorted(zip(params, args), key=lambda x: -len(x[0])):
                        t = t.replace("\\" + p, a)
                    sub.append((n, t))
                out.extend(self.expand(sub, depth + 1))
            else:
                out.append((n, s))
        return out

    # ---- instruction encoding ----------------------------------------------------------
    def reg(self, t, n):
        t = t.strip()
        if t.lower() in self.regs:
            return self.regs[t.lower()]
        raise AsmError("line %d: %r is not a register" % (n, t))

    def isreg(self, t):
        return t.strip().lower() in self.regs

    def enc(self, mn, ops, pc, n, final):
        """words of one instruction (list of ints).  final: all symbols must be known."""
        M = mn.upper()
        E = lambda t: self.ev(t, final)  # noqa: E731
        def imm(t):
            t = t.strip()
            if not t.startswith("#"):
                raise AsmError("line %d: immediate must start with #: %r" % (n, t))
            return E(t[1:])
        def R(t):
            return self.reg(t, n)
        def chk(v, lo, hi, what):
            if final and not (lo <= v <= hi):
                raise AsmError("line %d: %s out of range (%d)" % (n, what, v))
            return v
        if M in ALU or M in ("INC", "DEC", "CLR", "NOP"):
            if M == "NOP":
                return [0x0000]
            if M == "CLR":
                return [0x2000 | R(ops[0]) << 8]
            if M == "INC":
                return [0x4000 | R(ops[0]) << 8 | 1]
            if M == "DEC":
                return [0x4000 | R(ops[0]) << 8 | 0xFF]
            if M in ("MFH",):
                return [(R(ops[0]) << 8) | 13]
            if M in ("NEG", "NOT"):
                return [(R(ops[0]) << 8) | (R(ops[1]) << 4) | ALU[M]]
            if len(ops) == 2 and ops[1].strip().startswith("#"):
                v = imm(ops[1])
                rd = R(ops[0])
                if M == "ADD":
                    return [0x4000 | rd << 8 | (chk(v, -128, 127, "ADD immediate") & 255)]
                if M == "SUB":
                    return [0x4000 | rd << 8 | (chk(-v, -128, 127, "SUB immediate") & 255)]
                if M == "CMP":
                    return [0x5000 | rd << 8 | (chk(v, -128, 127, "CMP immediate") & 255)]
                if M == "AND":
                    return [0x6000 | rd << 8 | chk(v, 0, 255, "AND immediate")]
                if M == "MOV":
                    return self.enc("LI", [ops[0], ops[1]], pc, n, final)
                raise AsmError("line %d: %s has no immediate form" % (n, M))
            return [(R(ops[0]) << 8) | (R(ops[1]) << 4) | ALU[M]]
        if M in SHR_RR:
            if ops[1].strip().startswith("#"):
                return [0x1000 | R(ops[0]) << 8 | chk(imm(ops[1]), 0, 15, "shift count") << 4 | SHR_I[M]]
            return [0x1000 | R(ops[0]) << 8 | R(ops[1]) << 4 | SHR_RR[M]]
        if M in SHR_1:
            return [0x1000 | R(ops[0]) << 8 | SHR_1[M]]
        if M == "LDI":
            return [0x2000 | R(ops[0]) << 8 | chk(imm(ops[1]), 0, 255, "LDI")]
        if M == "LUI":
            return [0x3000 | R(ops[0]) << 8 | chk(imm(ops[1]), 0, 255, "LUI")]
        if M == "LI":
            rd = R(ops[0])
            t = ops[1].strip()
            t = t[1:] if t.startswith("#") else t
            v = self.ev(t, True) & 0xFFFF
            if self.li_size.get(pc, 2) == 1:
                if v > 255:
                    raise AsmError("line %d: LI size changed" % n)
                return [0x2000 | rd << 8 | v]
            return [0x2000 | rd << 8 | (v & 255), 0x3000 | rd << 8 | (v >> 8)]
        if M in ("LD", "ST"):
            rd = R(ops[0])
            m = re.fullmatch(r"\[\s*(\w+)\s*(?:\+\s*(.+?))?\s*\]", ops[1].strip())
            if not m:
                raise AsmError("line %d: bad memory operand %r" % (n, ops[1]))
            off = E(m.group(2)) if m.group(2) else 0
            chk(off, 0, 15, "offset")
            return [(0x7000 if M == "LD" else 0x8000) | rd << 8 | R(m.group(1)) << 4 | off]
        if M in ("LDA", "STA"):
            return [(0xE000 if M == "LDA" else 0xF000) | R(ops[0]) << 8 | chk(E(ops[1]), 0, 255, "data address")]
        mb = re.fullmatch(r"B(AL|EQ|NE|CS|CC|MI|PL|VS|VC|HI|LS|GE|LT|GT|LE)?", M)
        if mb:
            cc = COND[mb.group(1) or "AL"]
            tgt = E(ops[0])
            off = tgt - (pc + 1)
            if final and not (-128 <= off <= 127):
                raise AsmError("line %d: branch to %s out of range (%d words), use JMP / Jcc" % (n, ops[0], off))
            return [0x9000 | cc << 8 | (off & 255)]
        mj = re.fullmatch(r"J(EQ|NE|CS|CC|MI|PL|VS|VC|HI|LS|GE|LT|GT|LE)", M)
        if mj:
            cc = INV[COND[mj.group(1)]]
            tgt = E(ops[0]) & 0xFFF
            return [0x9000 | cc << 8 | 1, 0xA000 | tgt]   # B<not cc> over the JMP
        if M == "JMP":
            return [0xA000 | chk(E(ops[0]), 0, PM_WORDS - 1, "address")]
        if M == "CALL":
            return [0xB000 | chk(E(ops[0]), 0, PM_WORDS - 1, "address")]
        if M == "RET":
            return [0xD000]
        if M == "JR":
            return [0xD000 | R(ops[0]) << 4 | 1]
        if M == "CALLR":
            return [0xD000 | R(ops[0]) << 4 | 3]
        if M == "LDP":
            m = re.fullmatch(r"\[\s*(\w+)\s*\]", ops[1].strip())
            if not m:
                raise AsmError("line %d: LDP rd,[ra]" % n)
            return [0xD000 | R(ops[0]) << 8 | R(m.group(1)) << 4 | 2]
        if M in ("IN", "INW", "OUT", "OUTW"):
            wide = 0x40 if M.endswith("W") else 0
            if M.startswith("IN"):
                rd, pt, tab, dr = R(ops[0]), ops[1].strip(), PORTS_IN, 0
            else:
                rd, pt, tab, dr = R(ops[1]), ops[0].strip(), PORTS_OUT, 0x80
            p = tab[pt.upper()] if pt.upper() in tab else E(pt)
            return [0xC000 | rd << 8 | dr | wide | chk(p, 0, 63, "port")]
        raise AsmError("line %d: unknown instruction %s" % (n, mn))

    def size(self, mn, ops, pc, n):
        M = mn.upper()
        if M == "LI":
            t = ops[1].strip()
            t = t[1:] if t.startswith("#") else t
            try:
                v = self.ev(t) & 0xFFFF
                return 1 if v < 256 else 2
            except KeyError:
                return 2
        if re.fullmatch(r"J(EQ|NE|CS|CC|MI|PL|VS|VC|HI|LS|GE|LT|GT|LE)", M):
            return 2
        return 1

    # ---- two passes ----------------------------------------------------------------------
    def assemble(self, path):
        lines = self.expand(self.read(path))
        self.li_size = {}
        for pass_no in (1, 2):
            pc = 0
            items = []
            if pass_no == 1:
                self.sym = {k: v for k, v in self.sym.items() if k.startswith("__")}
            for n, s in lines:
                m = re.match(r"^(?:([A-Za-z_.][\w.]*):)?\s*(.*)$", s)
                lab, rest = m.group(1), m.group(2).strip()
                if lab and pass_no == 1:
                    if lab in self.sym:
                        raise AsmError("line %d: label %s defined twice" % (n, lab))
                    self.sym[lab] = pc
                if not rest:
                    continue
                head, _, tail = rest.partition(" ")
                tail = tail.strip()
                low = head.lower()
                if low == ".org":
                    pc = self.ev(tail, True)
                    continue
                if low == ".equ":
                    name, _, e = tail.partition(",")
                    try:
                        self.sym[name.strip()] = self.ev(e, pass_no == 2)
                    except KeyError:
                        pass
                    continue
                if low == ".reg":
                    name, _, r = tail.partition(",")
                    self.regs[name.strip().lower()] = self.reg(r, n)
                    continue
                if low == ".word":
                    vals = split_args(tail)
                    if pass_no == 2:
                        items.append((pc, [self.ev(v, True) & 0xFFFF for v in vals], n))
                    pc += len(vals)
                    continue
                ops = split_args(tail) if tail else []
                if pass_no == 1:
                    sz = self.size(head, ops, pc, n)
                    if head.upper() == "LI":
                        self.li_size[pc] = sz
                    pc += sz
                else:
                    w = self.enc(head, ops, pc, n, True)
                    items.append((pc, w, n))
                    pc += len(w)
                    if pc > PM_WORDS:
                        raise AsmError("line %d: program memory full" % n)
        return items


def split_args(t):
    out, depth, cur, q = [], 0, "", False
    for c in t:
        if c == "'":
            q = not q
        if not q:
            if c in "[(":
                depth += 1
            if c in "])":
                depth -= 1
            if c == "," and depth == 0:
                out.append(cur.strip())
                cur = ""
                continue
        cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("-o", "--out", required=True)
    ap.add_argument("-l", "--lst")
    ap.add_argument("-s", "--sym")
    a = ap.parse_args()
    asm = Asm()
    try:
        items = asm.assemble(a.src)
    except AsmError as e:
        msg = re.sub(r"line (\d+)", lambda m: asm.loc(int(m.group(1))) if hasattr(asm, "files") else m.group(0), str(e))
        sys.exit("qdasm: %s" % msg)
    pm = [0] * PM_WORDS
    used = 0
    for pc, ws, n in items:
        for i, w in enumerate(ws):
            pm[pc + i] = w & 0xFFFF
            used = max(used, pc + i + 1)
    with open(a.out, "w") as f:
        for w in pm:
            f.write("%04x\n" % w)
    if a.lst:
        with open(a.lst, "w") as f:
            for pc, ws, n in items:
                f.write("%03x  %-14s  %-14s %s\n" % (pc, " ".join("%04x" % w for w in ws), asm.loc(n), asm.srcs.get(n, "")))
    if a.sym:
        with open(a.sym, "w") as f:
            for k, v in sorted(asm.sym.items(), key=lambda kv: kv[1]):
                f.write("%s %d\n" % (k, v))
    print("qdasm: %d of %d words" % (used, PM_WORDS), file=sys.stderr)


if __name__ == "__main__":
    main()
