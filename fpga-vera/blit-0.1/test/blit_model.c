/*
 * blit_model.c - reference model of the 1 bpp blitter of blit-0.1 and
 * generator of the test stream for tb_blitter.v.
 *
 * The model works pixel by pixel on a 128 KB VRAM image and knows nothing of
 * bytes, shifts, masks or word writes: it is the specification the HDL has to
 * meet.  Source pixels are read as they were BEFORE the blit (a copy of
 * overlapping rectangles behaves as a memmove).  Destination rows must not
 * overlap each other.
 *
 * Usage:   blit_model SEED COUNT > cases.txt
 *
 * Stream (one token or number per item, read by the testbench with $fscanf):
 *   Z base nwords seed   fill VRAM words with the xorshift32 sequence of seed
 *   R idx data           write blitter register idx (decimal) with data
 *   G                    GO and wait for the end
 *   C base nwords w...   check VRAM words (hex) against the expected ones
 *   F w...               the 32768 words of the whole VRAM
 *   E                    end
 *
 * The same code is meant to be the base of the model used by the emulators.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define VRAM_SIZE 131072

static uint8_t vram[VRAM_SIZE];

typedef struct {
    int dst, src;        /* byte address of the first byte of the first row */
    int dbit, sbit;      /* pixel inside the first byte (0 = leftmost) */
    int dpitch, spitch;  /* signed, bytes between rows */
    int wm1, hm1;        /* width - 1, height - 1 */
    int rop;             /* truth table, bit {src,dst} */
    int smode;           /* 0 const, 1 pattern, 2/3 copy */
    int rev;             /* bytes of a row right to left */
    int k;               /* constant byte */
    int pat;             /* address of the 8-byte pattern */
    int phase;           /* pattern row of the first row */
} blit_t;

static int getbit(const uint8_t *m, long bitaddr)
{
    bitaddr &= (long)VRAM_SIZE * 8 - 1;
    return (m[bitaddr >> 3] >> (7 - (bitaddr & 7))) & 1;
}

static void putbit(uint8_t *m, long bitaddr, int v)
{
    uint8_t mask;
    bitaddr &= (long)VRAM_SIZE * 8 - 1;
    mask = 0x80 >> (bitaddr & 7);
    if (v) m[bitaddr >> 3] |= mask; else m[bitaddr >> 3] &= ~mask;
}

static void model_blit(const blit_t *b)
{
    static uint8_t snap[VRAM_SIZE];
    int r, p;

    memcpy(snap, vram, VRAM_SIZE);
    for (r = 0; r <= b->hm1; r++) {
        long drow = ((long)b->dst + (long)r * b->dpitch) & (VRAM_SIZE - 1);
        long srow = ((long)b->src + (long)r * b->spitch) & (VRAM_SIZE - 1);
        for (p = 0; p <= b->wm1; p++) {
            long dbitaddr = drow * 8 + b->dbit + p;
            int col = (b->dbit + p) & 7;
            int s, d, res;
            switch (b->smode) {
            case 0:
                s = (b->k >> (7 - col)) & 1;
                break;
            case 1:
                s = (snap[(b->pat & ~7) + ((b->phase + r) & 7)] >> (7 - col)) & 1;
                break;
            default:
                s = getbit(snap, srow * 8 + b->sbit + p);
                break;
            }
            d = getbit(snap, dbitaddr);
            res = (b->rop >> ((s << 1) | d)) & 1;
            putbit(vram, dbitaddr, res);
        }
    }
}

/* ---- random numbers: xorshift32, the testbench has the same generator ---- */
static uint32_t rs = 1;
static uint32_t rnd(void)
{
    rs ^= rs << 13;
    rs ^= rs >> 17;
    rs ^= rs << 5;
    return rs;
}
static int rr(int lo, int hi) { return hi <= lo ? lo : lo + (int)(rnd() % (uint32_t)(hi - lo + 1)); }

static uint32_t zseed;
static void emit_fill(uint32_t base, uint32_t nwords, uint32_t seed)
{
    uint32_t x = seed, i;
    printf("Z %u %u %u\n", base / 4, nwords, seed);
    for (i = 0; i < nwords; i++) {
        x ^= x << 13; x ^= x >> 17; x ^= x << 5;
        vram[base + 4 * i + 0] = x;
        vram[base + 4 * i + 1] = x >> 8;
        vram[base + 4 * i + 2] = x >> 16;
        vram[base + 4 * i + 3] = x >> 24;
    }
}

static void emit_check(uint32_t base, uint32_t nwords)
{
    uint32_t i;
    printf("C %u %u\n", base / 4, nwords);
    for (i = 0; i < nwords; i++) {
        uint32_t o = base + 4 * i;
        printf("%08x\n", (unsigned)(vram[o] | vram[o + 1] << 8 | vram[o + 2] << 16 | (uint32_t)vram[o + 3] << 24));
    }
}

static void emit_regs(const blit_t *b, int shuffle)
{
    int val[0x17], order[0x17], i;
    val[0x00] = b->dst & 255;           val[0x01] = (b->dst >> 8) & 255;   val[0x02] = (b->dst >> 16) & 1;
    val[0x03] = b->dbit;
    val[0x04] = b->src & 255;           val[0x05] = (b->src >> 8) & 255;   val[0x06] = (b->src >> 16) & 1;
    val[0x07] = b->sbit;
    val[0x08] = b->dpitch & 255;        val[0x09] = (b->dpitch >> 8) & 255;
    val[0x0A] = b->spitch & 255;        val[0x0B] = (b->spitch >> 8) & 255;
    val[0x0C] = b->wm1 & 255;           val[0x0D] = (b->wm1 >> 8) & 15;
    val[0x0E] = b->hm1 & 255;           val[0x0F] = (b->hm1 >> 8) & 15;
    val[0x10] = b->rop;
    val[0x11] = (b->rev << 2) | b->smode;
    val[0x12] = b->k;
    val[0x13] = b->pat & 0xF8;          val[0x14] = (b->pat >> 8) & 255;   val[0x15] = (b->pat >> 16) & 1;
    val[0x16] = b->phase;
    for (i = 0; i < 0x17; i++) order[i] = i;
    if (shuffle)
        for (i = 0x16; i > 0; i--) { int j = rr(0, i), t = order[i]; order[i] = order[j]; order[j] = t; }
    for (i = 0; i < 0x17; i++) printf("R %d %d\n", order[i], val[order[i]]);
}

/* ---- case generation ---- */
static int nbytes(int bit, int w) { return ((bit + w - 1) >> 3) + 1; }

/* the pixels of a rectangle (first byte at absolute byte off, rows pitch apart) */
static unsigned char *mark;
static void mark_rect(long off, int bit, int pitch, int w, int h, int v)
{
    int r, p;
    for (r = 0; r < h; r++)
        for (p = 0; p < w; p++)
            mark[(((off + (long)r * pitch) * 8 + bit + p) & ((long)VRAM_SIZE * 8 - 1))] = v;
}
static int rect_overlap(long o1, int b1, int p1, long o2, int b2, int p2, int w, int h)
{
    int r, q, hit = 0;
    mark_rect(o1, b1, p1, w, h, 1);
    for (r = 0; r < h && !hit; r++)
        for (q = 0; q < w; q++)
            if (mark[(((o2 + (long)r * p2) * 8 + b2 + q) & ((long)VRAM_SIZE * 8 - 1))]) { hit = 1; break; }
    mark_rect(o1, b1, p1, w, h, 0);
    return hit;
}

static const int common_rops[] = { 0xC, 0xE, 0x6, 0x8, 0x2, 0xF, 0x0, 0x5, 0x3 };

static int stats[8];   /* const, pattern, copy, overlap, (unused), overlap forward, overlap backward */

static void gen_case(int type, int big)
{
    blit_t b;
    int AR = big ? 4096 : 1024;       /* arena (window checked) */
    int pmax = big ? 80 : 40;
    int nbmax = big ? 76 : 28;
    int hmax = big ? 12 : 8;
    int w, h, nbd, nbs, pd, ps, tries;
    long arena;
    long doff = 0, soff = 0;
    int bottom_up, revx;

    for (tries = 0; ; tries++) {
        int ok = 1;
        memset(&b, 0, sizeof b);
        arena = (long)rr(0, (VRAM_SIZE - AR) / 8) * 8;
        /* width, height */
        switch (rr(0, 3)) {
        case 0:  w = rr(1, 9); break;
        case 1:  w = rr(1, 24); break;
        default: w = rr(1, nbmax * 8 - 16); break;
        }
        h = rr(1, hmax);
        if (big) { w = rr(1, 640); h = rr(1, hmax); }
        b.dbit = rr(0, 7);
        b.sbit = (rnd() & 3) ? rr(0, 7) : b.dbit;      /* often the same bit: no shift */
        nbd = nbytes(b.dbit, w);
        nbs = nbytes(b.sbit, w);
        if (nbd > nbmax || nbs > nbmax) continue;
        pd = big ? 80 : rr(nbd + 3, pmax);
        ps = big ? 80 : rr(nbs + 3, pmax);
        if (pd < nbd + 3 || ps < nbs + 3) continue;
        b.wm1 = w - 1;
        b.hm1 = h - 1;
        b.rop = (rnd() & 1) ? common_rops[rr(0, 8)] : rr(0, 15);
        b.k = (rnd() & 3) ? rr(0, 255) : ((rnd() & 1) ? 0xFF : 0x00);
        b.phase = rr(0, 7);
        b.smode = type == 0 ? 0 : (type == 1 ? 1 : rr(2, 3));
        b.pat = (int)arena + AR - 16;                    /* 8-aligned, outside the rectangles */

        if (type <= 1) {                                 /* fills */
            long span = (long)(h - 1) * pd + nbd + 2;
            long x = rr(1, pd - nbd - 1);
            long y = rr(0, (int)((AR - 24 - span) / pd) > 0 ? (int)((AR - 24 - span) / pd) : 0);
            doff = y * pd + x;
            if (doff - 1 < 4 || doff + span > AR - 24) ok = 0;
            soff = rr(4, 100) * 4;                       /* garbage: must not matter */
            b.sbit = rr(0, 7);
            b.spitch = rr(-3000, 3000);
        } else if (type == 2) {                          /* copy, no overlap */
            long dspan = (long)(h - 1) * pd + nbd + 2, sspan = (long)(h - 1) * ps + nbs + 2;
            long dy = rr(0, (int)((AR - 24 - dspan) / pd) > 0 ? (int)((AR - 24 - dspan) / pd) : 0);
            long sy = rr(0, (int)((AR - 24 - sspan) / ps) > 0 ? (int)((AR - 24 - sspan) / ps) : 0);
            doff = dy * pd + rr(1, pd - nbd - 1);
            soff = sy * ps + rr(1, ps - nbs - 1);
            if (doff - 1 < 4 || doff + dspan > AR - 24 || soff - 1 < 4 || soff + sspan > AR - 24) ok = 0;
            if (ok && rect_overlap(arena + doff, b.dbit, pd, arena + soff, b.sbit, ps, w, h)) ok = 0;
        } else {                                         /* copy, overlapping or not, same pitch */
            long span, sy, dy;
            ps = pd;
            nbd = nbytes(b.dbit, w);
            if (nbs > nbmax - 2 || nbd > nbmax - 2) ok = 0;
            if (pd < nbd + 3 || pd < nbs + 3) pd = ps = (nbd > nbs ? nbd : nbs) + 3;
            span = (long)(h - 1) * pd + (nbd > nbs ? nbd : nbs) + 2;
            sy = rr(1, 4);
            soff = sy * pd + rr(1, pd - nbs - 1);
            dy = rr(-2, 2);
            doff = soff + dy * pd + rr(-6, 6);
            if (soff - 1 < 4 || doff - 1 < 4 || soff + span > AR - 24 || doff + span > AR - 24) ok = 0;
        }
        if (ok) break;
        if (tries > 1000) { fprintf(stderr, "cannot place case type %d\n", type); exit(1); }
    }

    /* representation of the rectangle: top-down / bottom-up, bytes left-to-right / right-to-left */
    bottom_up = 0; revx = 0;
    if (type == 3) {
        long bd = (arena + doff) * 8 + b.dbit, bs = (arena + soff) * 8 + b.sbit;
        if (bd > bs) { bottom_up = 1; revx = 1; }
        stats[5 + (bd > bs)]++;
    } else {
        bottom_up = rnd() & 1;
        revx = rnd() & 1;
    }
    b.dst = (int)(arena + doff);
    b.src = (int)(arena + soff);
    b.dpitch = pd;
    b.spitch = (type <= 1) ? b.spitch : ps;
    if (bottom_up) {
        b.dst += (h - 1) * pd;       b.dpitch = -pd;
        if (type >= 2) { b.src += (h - 1) * ps; b.spitch = -ps; }
    }
    b.rev = revx;
    stats[type]++;

    zseed = rnd() | 1;
    emit_fill((uint32_t)arena, AR / 4, zseed);
    emit_regs(&b, rnd() & 1);
    model_blit(&b);
    printf("G\n");
    emit_check((uint32_t)arena, AR / 4);
}

int main(int argc, char **argv)
{
    int n, i;
    if (argc != 3) { fprintf(stderr, "usage: %s SEED COUNT\n", argv[0]); return 1; }
    rs = (uint32_t)strtoul(argv[1], 0, 0) * 2654435761u | 1;
    n = atoi(argv[2]);
    mark = calloc((size_t)VRAM_SIZE * 8, 1);

    emit_fill(0, VRAM_SIZE / 4, rnd() | 1);
    for (i = 0; i < n; i++) {
        int t = rr(0, 9);
        int type = t < 2 ? 0 : (t < 4 ? 1 : (t < 6 ? 2 : 3));
        gen_case(type, rr(0, 19) == 0);
    }
    {
        uint32_t w;
        printf("F\n");
        for (w = 0; w < VRAM_SIZE / 4; w++)
            printf("%08x\n", (unsigned)(vram[4*w] | vram[4*w+1] << 8 | vram[4*w+2] << 16 | (uint32_t)vram[4*w+3] << 24));
    }
    printf("E\n");
    fprintf(stderr, "cases: const %d, pattern %d, copy %d, overlap %d (forward %d, backward %d)\n",
            stats[0], stats[1], stats[2], stats[3], stats[5], stats[6]);
    return 0;
}
