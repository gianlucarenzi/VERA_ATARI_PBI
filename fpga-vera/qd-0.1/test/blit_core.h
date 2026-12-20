/* blit_core.h - the pixel-exact model of the 1 bpp blitter (taken from blit-0.1/test/blit_model.c,
 * which is the specification the HDL of the blitter meets).  VRAM is the array `vram`; the register
 * file `rf` is written by the engine through the blitter window.  Included by qd_ref.c / qde_iss.h. */
#ifndef BLIT_CORE_H
#define BLIT_CORE_H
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
    int line, ymaj;      /* LINE: hm1 = L (major steps), spitch = M (minor steps), wm1 = 0 */
} blit_t;

/* register file of the blitter as the CPU (or a list) wrote it */
static int rf[0x1A];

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

/* Oblique line: hm1 + 1 pixels from bit dbit of byte dst; the major axis steps once per
 * pixel (x to the right, or to the left with rev; y by dpitch bytes), the minor axis when
 * the Bresenham error reaches L = hm1 (M = spitch & 0x3FF <= L).  Constant source k, any ROP. */
static void model_line(const blit_t *b)
{
    long pos = (long)b->dst * 8 + b->dbit;
    int L = b->hm1, M = b->spitch & 0x3FF, err = L >> 1, i;
    int xs = b->rev ? -1 : 1;
    for (i = 0; ; i++) {
        int col = (int)(pos & 7), s, d;
        s = (b->k >> (7 - col)) & 1;
        d = getbit(vram, pos);
        putbit(vram, pos, (b->rop >> ((s << 1) | d)) & 1);
        if (i == L) break;
        err += M;
        {
            int minor = 0;
            if (err >= L) { err -= L; minor = 1; }
            if (b->ymaj) { pos += (long)b->dpitch * 8; if (minor) pos += xs; }
            else         { pos += xs;                   if (minor) pos += (long)b->dpitch * 8; }
        }
    }
}

static void model_exec(const blit_t *b)
{
    if (b->line) model_line(b); else model_blit(b);
}

static void rf_to_blit(blit_t *b)
{
    memset(b, 0, sizeof *b);
    b->dst    = rf[0] | rf[1] << 8 | (rf[2] & 1) << 16;
    b->dbit   = rf[3] & 7;
    b->src    = rf[4] | rf[5] << 8 | (rf[6] & 1) << 16;
    b->sbit   = rf[7] & 7;
    b->dpitch = (int16_t)(rf[8] | rf[9] << 8);
    b->spitch = (int16_t)(rf[10] | rf[11] << 8);
    b->wm1    = rf[12] | (rf[13] & 15) << 8;
    b->hm1    = rf[14] | (rf[15] & 15) << 8;
    b->rop    = rf[16] & 15;
    b->smode  = rf[17] & 3;
    b->rev    = (rf[17] >> 2) & 1;
    b->line   = (rf[17] >> 3) & 1;
    b->ymaj   = (rf[17] >> 4) & 1;
    b->k      = rf[18];
    b->pat    = (rf[19] & 0xF8) | rf[20] << 8 | (rf[21] & 1) << 16;
    b->phase  = rf[22] & 7;
}

/* A register write of a command list: registers 0-0x16 only (an index above writes nothing),
 * with the same masks as the CPU window */
static void rf_list_write(int idx, int v)
{
    switch (idx) {
    case 0x02: case 0x06: case 0x15: rf[idx] = v & 1; break;
    case 0x03: case 0x07: case 0x16: rf[idx] = v & 7; break;
    case 0x0D: case 0x0F: rf[idx] = v & 15; break;
    case 0x10: rf[idx] = v & 15; break;
    case 0x11: rf[idx] = v & 31; break;
    case 0x13: rf[idx] = v & 0xF8; break;
    default:
        if (idx <= 0x16) rf[idx] = v & 255;
        break;
    }
}

#endif
