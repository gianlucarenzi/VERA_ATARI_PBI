/* qd_test.c - the QDE firmware against the reference QuickDraw (qd_ref.h).
 *
 *   qd_test fw.hex SEED NSCENES NCMDS [GROUPS] [dump.cmd]
 *
 * Each scene: random VRAM (same bytes in both worlds), a random bitmap and port, then NCMDS random
 * commands.  Every command is applied to the reference (ref_vram) and appended to the command
 * stream; the stream is then run by the firmware on the instruction set simulator (vram) and the two
 * VRAMs, and the results the engine returned, are compared.  dump.cmd gets the stream of a failing
 * scene (and `qd_replay` can feed it to the RTL testbench: the same bytes the CPU would write).
 */
#include "qd_ref.h"
#include "qde_iss.h"

static qde_t Q;
static uint8_t *ref_vram;
static uint32_t rs = 1;
static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
static int rr(int lo, int hi) { return hi <= lo ? lo : lo + (int)(rnd() % (uint32_t)(hi - lo + 1)); }

/* ---- the command stream ---- */
static uint8_t *init_vram;          /* the VRAM at the start of the scene (exported for the RTL testbench) */
static uint8_t stream[1 << 19];
static long slen;
static uint8_t expect[1 << 16];     /* result bytes the reference gives */
static long elen;
static char logbuf[1 << 16];
static int logpos;
static void put8(int v) { stream[slen++] = v; }
static void put16(int v) { put8(v & 255); put8((v >> 8) & 255); }
static void putrect(const Rect *r) { put16(r->top); put16(r->left); put16(r->bottom); put16(r->right); }
static void put24(long v) { put16(v & 0xFFFF); put8((v >> 16) & 255); }
static void note(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#include <stdarg.h>
static void note(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    if (logpos < (int)sizeof logbuf - 200) logpos += vsnprintf(logbuf + logpos, 200, fmt, ap);
    va_end(ap);
}

/* opcodes */
enum { OP_NOP = 0, OP_INIT_PORT, OP_SET_ORIGIN, OP_CLIP_RECT, OP_CLIP_RECTS, OP_PEN_SIZE, OP_PEN_MODE, OP_PEN_PAT, OP_BACK_PAT,
       OP_PEN_NORMAL, OP_MOVE_TO, OP_MOVE, OP_SET_PORT, OP_SAVE_PORT, OP_SET_SCRATCH, OP_SET_BUFFER,
       OP_FRAME_RECT = 0x10, OP_PAINT_RECT, OP_ERASE_RECT, OP_INVERT_RECT, OP_FILL_RECT,
       OP_FRAME_RRECT, OP_PAINT_RRECT, OP_ERASE_RRECT, OP_INVERT_RRECT, OP_FRAME_OVAL, OP_PAINT_OVAL, OP_ERASE_OVAL, OP_INVERT_OVAL,
       OP_LINE_TO, OP_LINE, OP_GET_PIXEL,
       OP_COPY_BITS = 0x20, OP_COPY_BITS_RAM, OP_SCROLL_RECT, OP_MOVE_RECT, OP_COPY_MASK,
       OP_FRAME_POLY = 0x28, OP_PAINT_POLY, OP_ERASE_POLY, OP_INVERT_POLY, OP_FILL_POLY,
       OP_TEXT_FONT = 0x30, OP_TEXT_FACE, OP_TEXT_MODE, OP_DRAW_CHAR, OP_DRAW_STRING, OP_CHAR_WIDTH, OP_STRING_WIDTH, OP_FONT_INFO, OP_TEXT_BOX,
       OP_FRAME_ARC = 0x50, OP_PAINT_ARC, OP_ERASE_ARC, OP_INVERT_ARC, OP_FILL_ARC,
       OP_FRAME_RGN = 0x58, OP_PAINT_RGN, OP_ERASE_RGN, OP_INVERT_RGN, OP_FILL_RGN, OP_PT_IN_RGN,
       OP_SECT_RECT = 0x40, OP_UNION_RECT, OP_PT_IN_RECT, OP_EMPTY_RECT, OP_EQUAL_RECT, OP_SUBTRACT_RECT, OP_OFFSET_RECT, OP_INSET_RECT,
       OP_REC_BEGIN = 0x70, OP_REC_END, OP_EXEC_LIST,
       OP_SYNC = 0x7E, OP_ECHO = 0x7F };

enum { G_STATE = 1, G_RECT = 2, G_LINE = 4, G_SHAPE = 8, G_COPY = 16, G_TEXT = 32, G_UTIL = 64, G_POLY = 128, G_MASK = 256 };

/* ---- the scene ---- */
static GrafPort port;
static BitMap bmap;
static Rect world;               /* a rectangle around the bitmap where the random rectangles live */

static short rcoord(short lo, short hi, int wild)
{
    if (wild && rr(0, 7) == 0) return rr(lo - 60, hi + 60);
    return rr(lo, hi);
}
static void rand_rect(Rect *r, int allow_empty)
{
    short l = rr(world.left, world.right), t = rr(world.top, world.bottom);
    short w = rr(allow_empty ? 0 : 1, 90), h = rr(allow_empty ? 0 : 1, 70);
    if (rr(0, 9) == 0) { w = rr(0, 400); h = rr(0, 300); }
    qd_set_rect(r, l, t, l + w, t + h);
}
static void rand_pat(Pattern *p)
{
    int i, k = rr(0, 6);
    if (k == 0) memset(p->p, 0, 8);
    else if (k == 1) memset(p->p, 255, 8);
    else if (k == 2) memset(p->p, rr(0, 255), 8);
    else if (k == 3) { static const uint8_t g[2] = {0xAA, 0x55}; for (i = 0; i < 8; i++) p->p[i] = g[i & 1]; }
    else for (i = 0; i < 8; i++) p->p[i] = rr(0, 255);
}

static void c_pen_size(void)
{
    short w = rr(-1, 5), h = rr(-1, 5);
    if (rr(0, 3)) { w = rr(1, 3); h = rr(1, 3); }
    port.pnSize.h = w; port.pnSize.v = h;
    put8(OP_PEN_SIZE); put16(w); put16(h);
    note("PEN_SIZE %d %d\n", w, h);
}
static void c_pen_mode(void) { int m = rr(0, 7); port.pnMode = m; put8(OP_PEN_MODE); put8(m); note("PEN_MODE %d\n", m); }
static void c_pen_pat(void)
{
    Pattern p; int i;
    rand_pat(&p);
    port.pnPat = p;
    put8(OP_PEN_PAT);
    for (i = 0; i < 8; i++) put8(p.p[i]);
    note("PEN_PAT %02x%02x%02x%02x%02x%02x%02x%02x\n", p.p[0], p.p[1], p.p[2], p.p[3], p.p[4], p.p[5], p.p[6], p.p[7]);
}
static void c_back_pat(void)
{
    Pattern p; int i;
    rand_pat(&p);
    port.bkPat = p;
    put8(OP_BACK_PAT);
    for (i = 0; i < 8; i++) put8(p.p[i]);
    note("BACK_PAT %02x%02x%02x%02x%02x%02x%02x%02x\n", p.p[0], p.p[1], p.p[2], p.p[3], p.p[4], p.p[5], p.p[6], p.p[7]);
}
static void c_pen_normal(void) { qd_pen_normal(); put8(OP_PEN_NORMAL); note("PEN_NORMAL\n"); }
static void c_move_to(void)
{
    short h = rr(world.left, world.right), v = rr(world.top, world.bottom);
    thePort->pnLoc.h = h; thePort->pnLoc.v = v;
    put8(OP_MOVE_TO); put16(h); put16(v);
    note("MOVE_TO %d %d\n", h, v);
}
static void c_move(void)
{
    short h = rr(-40, 40), v = rr(-40, 40);
    thePort->pnLoc.h += h; thePort->pnLoc.v += v;
    put8(OP_MOVE); put16(h); put16(v);
    note("MOVE %d %d\n", h, v);
}
static void c_set_origin(void)
{
    short h = rr(-50, 50), v = rr(-50, 50);
    qd_set_origin(h, v);
    put8(OP_SET_ORIGIN); put16(h); put16(v);
    note("SET_ORIGIN %d %d\n", h, v);
    world.left = thePort->bits.bounds.left - 20; world.top = thePort->bits.bounds.top - 20;
    world.right = thePort->bits.bounds.right + 20; world.bottom = thePort->bits.bounds.bottom + 20;
}
static void c_clip_rect(void)
{
    Rect r;
    rand_rect(&r, 1);
    if (rr(0, 3) == 0) r = thePort->bits.bounds;
    else if (rr(0, 3) == 0) r = world;
    qd_clip_rect(&r);
    put8(OP_CLIP_RECT); putrect(&r);
    note("CLIP_RECT %d %d %d %d\n", r.top, r.left, r.bottom, r.right);
}
static void c_clip_rects(void)
{
    /* disjoint rectangles: a random one cut into pieces by a few holes */
    Rect list[40], tmp[40], r, hole, out[4];
    int n = 1, i, k, m, holes = rr(0, 4), cnt;
    rand_rect(&r, 0);
    list[0] = r;
    for (k = 0; k < holes; k++) {
        rand_rect(&hole, 0);
        m = 0;
        for (i = 0; i < n; i++) {
            int c = qd_subtract_rect(&list[i], &hole, out), j;
            for (j = 0; j < c && m < 40; j++) tmp[m++] = out[j];
        }
        memcpy(list, tmp, m * sizeof(Rect));
        n = m;
    }
    cnt = n > 10 ? 10 : n;
    qd_clip_rects(list, cnt);
    put8(OP_CLIP_RECTS); put8(cnt);
    for (i = 0; i < cnt; i++) putrect(&list[i]);
    note("CLIP_RECTS %d:", cnt);
    for (i = 0; i < cnt; i++) note(" [%d %d %d %d]", list[i].top, list[i].left, list[i].bottom, list[i].right);
    note("\n");
}

static void c_rect(int kind)
{
    Rect r; Pattern p; int i;
    rand_rect(&r, 1);
    switch (kind) {
    case 0: qd_frame_rect(&r); put8(OP_FRAME_RECT); putrect(&r); break;
    case 1: qd_paint_rect(&r); put8(OP_PAINT_RECT); putrect(&r); break;
    case 2: qd_erase_rect(&r); put8(OP_ERASE_RECT); putrect(&r); break;
    case 3: qd_invert_rect(&r); put8(OP_INVERT_RECT); putrect(&r); break;
    default: rand_pat(&p); qd_fill_rect(&r, &p); put8(OP_FILL_RECT); putrect(&r); for (i = 0; i < 8; i++) put8(p.p[i]); break;
    }
    note("RECT kind %d %d %d %d %d\n", kind, r.top, r.left, r.bottom, r.right);
}
static void gen_rgn(void)
{
    Rect rs[16];
    Pattern pat;
    int op = rr(0, 5), n, i;
    short h, v;
    if (rr(0, 2) == 0) {
        switch (rr(0, 7)) {
        case 0: c_pen_size(); break; case 1: c_pen_pat(); break; case 2: c_pen_mode(); break;
        case 3: c_back_pat(); break; case 4: c_pen_normal(); break; case 5: c_clip_rect(); break;
        case 6: c_clip_rects(); break; default: c_set_origin(); break;
        }
    }
    n = rr(0, 5);
    if (rr(0, 9) == 0) n = rr(6, 16);
    for (i = 0; i < n; i++) { rand_rect(&rs[i], 1); if (rr(0, 4) == 0) rs[i] = rs[i > 0 ? rr(0, i - 1) : 0]; }   /* the same rectangle again now and then: the overlap is drawn twice */
    rand_pat(&pat);
    if (op == 0) qd_frame_rgn(rs, n);
    else if (op == 1) qd_paint_rgn(rs, n);
    else if (op == 2) qd_erase_rgn(rs, n);
    else if (op == 3) qd_invert_rgn(rs, n);
    else if (op == 4) qd_fill_rgn(&pat, rs, n);
    else {
        h = rr(world.left, world.right + 1); v = rr(world.top, world.bottom + 1);
        if (rr(0, 2) == 0 && n > 0) { h = rs[0].left + rr(-1, 1); v = rs[0].top + rr(-1, 1); }
        expect[elen++] = qd_pt_in_rgn(h, v, rs, n);
        put8(OP_PT_IN_RGN); put16(h); put16(v); put8(n);
        for (i = 0; i < n; i++) putrect(&rs[i]);
        note("RGN 5 h %d v %d n %d\n", h, v, n);
        return;
    }
    put8(OP_FRAME_RGN + op);
    if (op == 4) for (i = 0; i < 8; i++) put8(pat.p[i]);
    put8(n);
    for (i = 0; i < n; i++) putrect(&rs[i]);
    note("RGN %d n %d\n", op, n);
}
static void c_get_pixel(void)
{
    short h = rcoord(thePort->bits.bounds.left, thePort->bits.bounds.right, 1), v = rcoord(thePort->bits.bounds.top, thePort->bits.bounds.bottom, 1);
    expect[elen++] = qd_get_pixel(h, v);
    put8(OP_GET_PIXEL); put16(h); put16(v);
    note("GET_PIXEL %d %d\n", h, v);
}

/* ---- group tables: filled in as the firmware grows ---- */
static void gen_line_one(void);
static void gen_line(void)
{
    int k = rr(0, 9), n;
    if (k == 3) {                                 /* a clip change, then several lines against it */
        if (rr(0, 2)) c_clip_rect(); else c_clip_rects();
        for (n = rr(2, 6); n; n--) gen_line_one();
        return;
    }
    if (k < 2) {                                  /* a pen change first: lines are the main user of the pen */
        if (rr(0, 1)) c_pen_size(); else c_pen_pat();
    } else if (k == 2) c_pen_normal();
    else if (k == 4) { c_pen_normal(); if (rr(0, 1)) c_pen_mode(); }
    gen_line_one();
}
static void gen_line_one(void)
{
    short h, v;
    if (rr(0, 2) == 0) { c_move_to(); }
    switch (rr(0, 5)) {
    case 0:                                       /* horizontal or vertical */
        h = rr(0, 1) ? 0 : rr(-150, 150); v = h ? 0 : rr(-100, 100);
        qd_line(h, v); put8(OP_LINE); put16(h); put16(v); note("LINE %d %d\n", h, v);
        break;
    case 1:                                       /* short oblique: stays inside a clip rectangle */
        h = rr(-30, 30); v = rr(-30, 30);
        qd_line(h, v); put8(OP_LINE); put16(h); put16(v); note("LINE %d %d\n", h, v);
        break;
    case 2:                                       /* anywhere */
        h = rcoord(world.left, world.right, 1); v = rcoord(world.top, world.bottom, 1);
        qd_line_to(h, v); put8(OP_LINE_TO); put16(h); put16(v); note("LINE_TO %d %d\n", h, v);
        break;
    case 3:                                       /* steep and shallow ones */
        h = rr(-12, 12); v = rr(-150, 150);
        if (rr(0, 1)) { short t = h; h = v; v = t; }
        qd_line(h, v); put8(OP_LINE); put16(h); put16(v); note("LINE %d %d\n", h, v);
        break;
    case 4:                                       /* exact diagonals */
        h = rr(-60, 60); v = rr(0, 1) ? h : -h;
        qd_line(h, v); put8(OP_LINE); put16(h); put16(v); note("LINE %d %d\n", h, v);
        break;
    default:
        h = rr(world.left, world.right); v = rr(world.top, world.bottom);
        qd_line_to(h, v); put8(OP_LINE_TO); put16(h); put16(v); note("LINE_TO %d %d\n", h, v);
        break;
    }
}
static uint8_t ramdata[8192];
static void gen_copy(void)
{
    int kind = rr(0, 9);
    Rect r;
    short dh, dv;
    if (rr(0, 2) == 0) {                          /* several clip rectangles: the pieces of a copy, in order */
        if (rr(0, 2)) c_clip_rects(); else c_clip_rect();
    }
    if (kind < 3 || kind < 5) {                   /* scroll_rect / move_rect inside the port's own bitmap */
        rand_rect(&r, 0);
        dh = rr(-40, 40); dv = rr(-30, 30);
        if (rr(0, 3) == 0) dh = 0;
        if (rr(0, 4) == 0) dv = 0;
        if (rr(0, 6) == 0) { dh = rr(-3, 3); dv = rr(-3, 3); }
        if (kind < 3) { qd_scroll_rect(&r, dh, dv); put8(OP_SCROLL_RECT); note("SCROLL_RECT"); }
        else { qd_move_rect(&r, dh, dv); put8(OP_MOVE_RECT); note("MOVE_RECT"); }
        putrect(&r); put16(dh); put16(dv);
        note(" %d %d %d %d  %d %d\n", r.top, r.left, r.bottom, r.right, dh, dv);
    } else {
        BitMap sb;
        Rect sr, dr;
        int ram = rr(0, 1), mode = rr(0, 7), rb2 = rr(1, 12), h2 = rr(1, 60), w2 = rr(rb2 * 8 - 7, rb2 * 8), i;
        short l = rr(-60, 60), t = rr(-60, 60), w, h;
        memset(&sb, 0, sizeof sb);
        sb.rowBytes = rb2;
        qd_set_rect(&sb.bounds, l, t, l + w2, t + h2);
        if (ram) { for (i = 0; i < rb2 * h2; i++) ramdata[i] = rr(0, 255); sb.ram = ramdata; }
        else sb.vram = (rr(0x12000, 0x16000 - rb2 * h2)) & ~1;      /* 0x16000 and up: the masks of CopyMask, written at generation time */
        w = rr(1, w2 + 8); h = rr(1, h2 + 8);
        sr.left = rr(l - 8, l + w2); sr.top = rr(t - 8, t + h2); sr.right = sr.left + w; sr.bottom = sr.top + h;
        if (rr(0, 3) == 0) sr = sb.bounds;
        dr.left = rr(world.left, world.right); dr.top = rr(world.top, world.bottom);
        dr.right = dr.left + (rr(0, 4) ? sr.right - sr.left : rr(0, 120)); dr.bottom = dr.top + (rr(0, 4) ? sr.bottom - sr.top : rr(0, 90));
        qd_copy_bits(&sb, &sr, &dr, mode);
        put8(ram ? OP_COPY_BITS_RAM : OP_COPY_BITS);
        if (!ram) { put24(sb.vram); }
        put16(rb2); putrect(&sb.bounds); putrect(&sr); putrect(&dr); put8(mode);
        if (ram && h2 > 0) for (i = 0; i < rb2 * h2; i++) put8(ramdata[i]);
        note("COPY_BITS%s vram %lx rb %d bounds %d %d %d %d src %d %d %d %d dst %d %d %d %d mode %d\n", ram ? "_RAM" : "", sb.vram, rb2,
             sb.bounds.top, sb.bounds.left, sb.bounds.bottom, sb.bounds.right, sr.top, sr.left, sr.bottom, sr.right,
             dr.top, dr.left, dr.bottom, dr.right, mode);
    }
}
static long FONT_AT = 0x1C000;   /* font blocks: 0x500 bytes each up to 0x1F000 (the engine reads them, never writes); 0x200 up to 0x2F00 in the scenes whose bitmap lies above them */
#define FONT_SLOT 0x500
#define MAX_FONTS 9
static Font fonts[MAX_FONTS];
static uint8_t font_w[MAX_FONTS][64], font_b[MAX_FONTS][FONT_SLOT];
static int nfonts;
static void c_text_font(void)
{
    int f, h, n, i, rb, a;
    if (nfonts == MAX_FONTS || (nfonts && rr(0, 1))) {                /* an existing font again */
        f = rr(0, nfonts - 1);
        thePort->txFont = &fonts[f];
        put8(OP_TEXT_FONT); put24(FONT_AT + f * FONT_SLOT);
        note("TEXT_FONT again %d\n", f);
        return;
    }
    f = nfonts++;
    h = rr(6, 24);
    if (rr(0, 19) == 0) h = rr(25, 30);                               /* too tall: nothing is drawn */
    rb = rr(0, 2) ? 1 : 2;
    n = rr(4, 20);
    while (8 + n + n * h * rb > FONT_SLOT) n--;
    a = rr(1, h);
    fonts[f].height = h; fonts[f].ascent = a; fonts[f].first = rr(0, 90); fonts[f].last = fonts[f].first + n - 1; fonts[f].rowBytes = rb;
    for (i = 0; i < n; i++) font_w[f][i] = rr(0, rr(0, 1) ? 8 : rb * 8);
    for (i = 0; i < n * h * rb; i++) font_b[f][i] = rr(0, 3) ? rr(0, 255) : (rr(0, 1) ? 0xFF : 0);
    fonts[f].width = font_w[f]; fonts[f].bits = font_b[f];
    {
        uint8_t blk[FONT_SLOT];
        int len = 8 + n + n * h * rb;
        memset(blk, 0, sizeof blk);
        blk[0] = h; blk[1] = a; blk[2] = fonts[f].first; blk[3] = fonts[f].last; blk[4] = rb;
        memcpy(blk + 8, font_w[f], n);
        memcpy(blk + 8 + n, font_b[f], n * h * rb);
        memcpy(vram + FONT_AT + f * FONT_SLOT, blk, len);
        memcpy(ref_vram + FONT_AT + f * FONT_SLOT, blk, len);
        memcpy(init_vram + FONT_AT + f * FONT_SLOT, blk, len);       /* the RTL testbench starts with it */
    }
    thePort->txFont = &fonts[f];
    put8(OP_TEXT_FONT); put24(FONT_AT + f * FONT_SLOT);
    note("TEXT_FONT new %d h %d a %d first %d n %d rb %d\n", f, h, a, fonts[f].first, n, rb);
}
static int have_font(void) { return thePort->txFont != 0; }
static void gen_text(void)
{
    int k = rr(0, 13), i, n;
    uint8_t str[64];
    Rect box;
    uint8_t txt[256];
    if (k == 12) {
        uint8_t fi[4];
        qd_font_info(fi);
        for (i = 0; i < 4; i++) expect[elen++] = fi[i];
        put8(OP_FONT_INFO); note("FONT_INFO\n");
        return;
    }
    if (!have_font() || k == 0) { c_text_font(); if (!have_font()) return; }
    if (k == 13) {                                              /* a text box: words, spaces, returns, glyphs off the font */
        rand_rect(&box, 1);
        if (rr(0, 2) == 0) { box.right = box.left + rr(1, 180); box.bottom = box.top + rr(1, 90); }
        n = rr(0, 60);
        for (i = 0; i < n; i++) {
            int r = rr(0, 9);
            if (r == 0) txt[i] = 32;
            else if (r == 1) txt[i] = 13;
            else { int ch = rr(thePort->txFont->first - 2, thePort->txFont->last + 2); txt[i] = ch < 1 ? 1 : (uint8_t)ch; }
        }
        if (rr(0, 3) == 0) { c_pen_size(); }
        if (rr(0, 3) == 0) { c_pen_pat(); }
        if (rr(0, 3) == 0) { c_back_pat(); }
        qd_text_box(&box, txt, n);
        put8(OP_TEXT_BOX); putrect(&box); put8(n); for (i = 0; i < n; i++) put8(txt[i]);
        note("TEXT_BOX %d %d %d %d %d\n", box.top, box.left, box.bottom, box.right, n);
        return;
    }
    if (k == 1) { int f = rr(0, 7); thePort->txFace = f; put8(OP_TEXT_FACE); put8(f); note("TEXT_FACE %d\n", f); return; }
    if (k == 2) { int m = rr(0, 7); thePort->txMode = m; put8(OP_TEXT_MODE); put8(m); note("TEXT_MODE %d\n", m); return; }
    if (k == 3) { thePort->txFont = 0; put8(OP_TEXT_FONT); put24(0xFF0000); note("TEXT_FONT none\n"); return; }
    if (k >= 4 && k < 10 && rr(0, 3) == 0) { if (rr(0, 2)) c_clip_rect(); else c_clip_rects(); }   /* text through a clip of its own */
    if (k == 4 && rr(0, 1)) c_move_to();
    if (k < 8) {
        int ch = rr(thePort->txFont->first - 2, thePort->txFont->last + 2);
        if (ch < 0) ch = 0;
        if (rr(0, 3) == 0) c_move_to();
        qd_draw_char(ch); put8(OP_DRAW_CHAR); put8(ch);
        note("DRAW_CHAR %d at %d %d\n", ch, thePort->pnLoc.h, thePort->pnLoc.v);
    } else if (k < 10) {
        n = rr(1, 12);
        for (i = 0; i < n; i++) { int ch = rr(thePort->txFont->first - 1, thePort->txFont->last + 1); str[i] = ch < 1 ? 1 : ch; }
        str[n] = 0;
        if (rr(0, 2) == 0) c_move_to();
        qd_draw_string(str); put8(OP_DRAW_STRING); put8(n); for (i = 0; i < n; i++) put8(str[i]);
        note("DRAW_STRING %d chars\n", n);
    } else if (k == 10) {
        int ch = rr(thePort->txFont->first - 2, thePort->txFont->last + 2), w;
        if (ch < 0) ch = 0;
        w = qd_char_width(ch);
        expect[elen++] = w & 255; expect[elen++] = (w >> 8) & 255;
        put8(OP_CHAR_WIDTH); put8(ch); note("CHAR_WIDTH %d\n", ch);
    } else {
        int w;
        n = rr(1, 20);
        for (i = 0; i < n; i++) { int ch = rr(thePort->txFont->first - 1, thePort->txFont->last + 1); str[i] = ch < 1 ? 1 : ch; }
        str[n] = 0;
        w = qd_string_width(str);
        expect[elen++] = w & 255; expect[elen++] = (w >> 8) & 255;
        put8(OP_STRING_WIDTH); put8(n); for (i = 0; i < n; i++) put8(str[i]);
        note("STRING_WIDTH %d chars\n", n);
    }
}

/* ---- polygons and arcs (level 2) ---- */
static void gen_poly(void)
{
    int k = rr(0, 11), op = rr(0, 4), n, i, kind;
    Point v[160];
    Pattern pat;
    if (k == 0) c_pen_size();
    else if (k == 1) c_pen_pat();
    else if (k == 2) c_pen_mode();
    else if (k == 3) c_pen_normal();
    else if (k == 4) { if (rr(0, 1)) c_clip_rect(); else c_clip_rects(); }
    else if (k == 5) c_back_pat();
    rand_pat(&pat);
    if (rr(0, 2) == 0) {                                      /* an arc */
        Rect r;
        short start, arc;
        static const short arcs[] = {360, -360, 90, 180, -90, -180, 1, 2, 3, 4, 270, 359, 361, 720, -32768, 32767, 45, -45};
        rand_rect(&r, 1);
        if (rr(0, 3) == 0) { r.right = r.left + rr(1, 40); r.bottom = r.top + rr(1, 40); }
        start = rr(0, 6) == 0 ? rr(-32768, 32767) : rr(-720, 720);
        arc = rr(0, 1) == 0 ? arcs[rr(0, (int)(sizeof arcs / sizeof arcs[0]) - 1)] : rr(-400, 400);
        if (rr(0, 12) == 0) arc = 0;
        qd_arc(op, &r, start, arc, &pat);
        put8(OP_FRAME_ARC + op); putrect(&r); put16(start); put16(arc);
        if (op == 4) for (i = 0; i < 8; i++) put8(pat.p[i]);
        note("ARC op %d %d %d %d %d start %d arc %d\n", op, r.top, r.left, r.bottom, r.right, start, arc);
        return;
    }
    kind = rr(0, 7);
    switch (kind) {
    case 0: case 1: n = rr(1, 8); for (i = 0; i < n; i++) { v[i].h = rcoord(world.left, world.right, 1); v[i].v = rcoord(world.top, world.bottom, 1); } break;
    case 2: {                                                  /* small, near a place */
        short h = rr(world.left, world.right), vv = rr(world.top, world.bottom);
        n = rr(3, 7);
        for (i = 0; i < n; i++) { v[i].h = h + rr(-20, 20); v[i].v = vv + rr(-20, 20); }
        break; }
    case 3:                                                    /* a grid: horizontal edges, repeated points */
        n = rr(2, 10);
        for (i = 0; i < n; i++) { v[i].h = world.left + 6 * rr(0, 14); v[i].v = world.top + 6 * rr(0, 10); }
        break;
    case 4: {                                                  /* a star */
        short h = rr(world.left, world.right), vv = rr(world.top, world.bottom), r = rr(5, 60);
        static const short sx[5] = {0, 59, -95, 95, -59}, sy[5] = {-100, 81, -31, -31, 81};
        n = 5;
        for (i = 0; i < n; i++) { v[i].h = h + sx[i] * r / 100; v[i].v = vv + sy[i] * r / 100; }
        break; }
    case 5:                                                    /* many points (more than the table keeps, now and then) */
        n = rr(0, 4) == 0 ? rr(120, 140) : rr(8, 30);
        { short h = rr(world.left, world.right), vv = rr(world.top, world.bottom);
          for (i = 0; i < n; i++) { v[i].h = h + rr(-40, 40); v[i].v = vv + rr(-40, 40); } }
        break;
    case 6: {                                                  /* a comb: more crossings in a row than the engine keeps */
        short h = rr(world.left, world.right - 60), vv = rr(world.top, world.bottom - 30);
        int teeth = rr(10, 49), w = rr(2, 6);
        n = 2 * teeth;
        for (i = 0; i < teeth; i++) { v[2 * i].h = h + i * w; v[2 * i].v = vv; v[2 * i + 1].h = h + i * w + w / 2; v[2 * i + 1].v = vv + rr(6, 30); }
        break; }
    default:                                                   /* wild coordinates */
        n = rr(3, 6);
        for (i = 0; i < n; i++) { v[i].h = rr(-3000, 3000); v[i].v = rr(-3000, 3000); }
        break;
    }
    qd_poly(op, v, n, &pat);
    put8(OP_FRAME_POLY + op); put8(n);
    for (i = 0; i < n; i++) { put16(v[i].h); put16(v[i].v); }
    if (op == 4) for (i = 0; i < 8; i++) put8(pat.p[i]);
    note("POLY op %d n %d first %d %d\n", op, n, n ? v[0].h : 0, n ? v[0].v : 0);
}

/* ---- CopyMask (level 2) ---- */
static unsigned long mask_top;          /* the masks of a scene that are written at generation time never overlap (the engine runs after all of them) */
static void gen_cmask(void)
{
    int fresh = 0;
    BitMap sb, mb;
    Rect sr, mr, dr;
    int big = rr(0, 3) == 0, rbs = big ? rr(20, 80) : rr(1, 8), hs = big ? rr(20, 100) : rr(1, 40), rbm = rr(0, 1) ? rbs : (big ? rr(20, 80) : rr(1, 8)), hm = rr(0, 1) ? hs : (big ? rr(20, 100) : rr(1, 40));
    short ls = rr(-60, 60), ts = rr(-60, 60), lm = rr(-60, 60), tm = rr(-60, 60);
    int ws = rr(rbs * 8 - 7, rbs * 8), wm = rr(rbm * 8 - 7, rbm * 8);
    if (rr(0, 2) == 0) { lm = ls; tm = ts; }
    memset(&sb, 0, sizeof sb); memset(&mb, 0, sizeof mb);
    sb.rowBytes = rbs; mb.rowBytes = rbm;
    qd_set_rect(&sb.bounds, ls, ts, ls + ws, ts + hs);
    qd_set_rect(&mb.bounds, lm, tm, lm + wm, tm + hm);
    sb.vram = rr(0x12000, 0x16000 - rbs * hs) & ~1;
    if (mask_top + (unsigned long)rbm * hm + 2 <= 0x1B000) { mb.vram = mask_top; mask_top = (mask_top + (unsigned long)rbm * hm + 1) & ~1UL; fresh = 1; }
    else { mask_top = 0x20000; mb.vram = rr(0x16000, 0x1B000 - rbm * hm) & ~1; }   /* from now on no more fresh masks: a later write must not reach back into this one */
    if (fresh && rr(0, 1)) {                                   /* the mask: bytes that are mostly solid, so that both kinds of pixel are common */
        long i;
        for (i = 0; i < (long)rbm * hm; i++) { uint8_t m = rr(0, 4) == 0 ? rr(0, 255) : rr(0, 1) ? 0xFF : 0x00; vram[mb.vram + i] = ref_vram[mb.vram + i] = m; init_vram[mb.vram + i] = m; }
    }
    sr.left = rr(ls - 8, ls + ws); sr.top = rr(ts - 8, ts + hs); sr.right = sr.left + ws; sr.bottom = sr.top + hs;
    mr.left = rr(lm - 8, lm + wm); mr.top = rr(tm - 8, tm + hm); mr.right = mr.left + wm; mr.bottom = mr.top + hm;
    if (rr(0, 2) == 0) { sr.left = ls; sr.top = ts; mr.left = lm; mr.top = tm; }
    dr.left = rr(world.left, world.right); dr.top = rr(world.top, world.bottom);
    dr.right = dr.left + (rr(0, 3) ? rr(1, ws) : rr(0, 120)); dr.bottom = dr.top + (rr(0, 3) ? rr(1, hs) : rr(0, 90));
    if (rr(0, 5) == 0) { dr.left = thePort->bits.bounds.left; dr.top = thePort->bits.bounds.top; dr.right = thePort->bits.bounds.right; dr.bottom = thePort->bits.bounds.bottom; }
    if (rr(0, 3) == 0) { if (rr(0, 2)) c_clip_rects(); else c_clip_rect(); }
    qd_copy_mask(&sb, &mb, &sr, &mr, &dr);
    put8(OP_COPY_MASK);
    put24(sb.vram); put16(rbs); putrect(&sb.bounds);
    put24(mb.vram); put16(rbm); putrect(&mb.bounds);
    putrect(&sr); putrect(&mr); putrect(&dr);
    note("COPY_MASK src %lx %d bounds %d %d %d %d rect %d %d  mask %lx %d bounds %d %d %d %d rect %d %d  dst %d %d %d %d\n", sb.vram, rbs,
         sb.bounds.top, sb.bounds.left, sb.bounds.bottom, sb.bounds.right, sr.top, sr.left, mb.vram, rbm,
         mb.bounds.top, mb.bounds.left, mb.bounds.bottom, mb.bounds.right, mr.top, mr.left, dr.top, dr.left, dr.bottom, dr.right);
}
static int exh_i;                                 /* QD_EXH: every size of oval, and of round rect with equal corners */
static void gen_shape(void)
{
    Rect r;
    int op = rr(0, 3), oval = rr(0, 2) == 0, ow, oh, k = rr(0, 9);
    if (getenv("QD_EXH")) {
        int w = 1 + (exh_i & 63), h = 1 + ((exh_i >> 6) & 63), l, t;
        op = (exh_i >> 12) & 3;
        oval = (exh_i >> 14) & 1;
        exh_i++;
        l = rr(world.left, world.right - w); t = rr(world.top, world.bottom - h);
        qd_set_rect(&r, l, t, l + w, t + h);
        if (op == 0 && rr(0, 1)) c_pen_size();
        if (oval) {
            qd_oval(op, &r);
            put8(OP_FRAME_OVAL + op); putrect(&r);
        } else {
            ow = w; oh = h;
            qd_round_rect(op, &r, ow, oh);
            put8(OP_FRAME_RRECT + op); putrect(&r); put8(ow); put8(oh);
        }
        return;
    }
    if (k == 0) c_pen_size();
    else if (k == 1) c_pen_pat();
    else if (k == 2) c_pen_mode();
    else if (k == 3) c_pen_normal();
    rand_rect(&r, 1);
    if (rr(0, 3) == 0) { r.right = r.left + rr(1, 40); r.bottom = r.top + rr(1, 40); }
    if (oval) {
        switch (op) {
        case 0: qd_oval(SHAPE_FRAME, &r); break;
        case 1: qd_oval(SHAPE_PAINT, &r); break;
        case 2: qd_oval(SHAPE_ERASE, &r); break;
        default: qd_oval(SHAPE_INVERT, &r); break;
        }
        put8(OP_FRAME_OVAL + op); putrect(&r);
        note("OVAL op %d %d %d %d %d\n", op, r.top, r.left, r.bottom, r.right);
    } else {
        ow = rr(0, 3) ? rr(0, 40) : rr(0, 255); oh = rr(0, 3) ? rr(0, 40) : rr(0, 255);
        if (rr(0, 4) == 0) oh = ow;
        qd_round_rect(op == 0 ? SHAPE_FRAME : op == 1 ? SHAPE_PAINT : op == 2 ? SHAPE_ERASE : SHAPE_INVERT, &r, ow, oh);
        put8(OP_FRAME_RRECT + op); putrect(&r); put8(ow); put8(oh);
        note("RRECT op %d %d %d %d %d ow %d oh %d\n", op, r.top, r.left, r.bottom, r.right, ow, oh);
    }
}
static void put_res16(int v) { expect[elen++] = v & 255; expect[elen++] = (v >> 8) & 255; }
static void put_res_rect(const Rect *r) { put_res16(r->top); put_res16(r->left); put_res16(r->bottom); put_res16(r->right); }
static void gen_util(void)
{
    Rect a, b, o[4];
    int k = rr(0, 7), n, i;
    short dh, dv, h, v;
    rand_rect(&a, 1);
    rand_rect(&b, 1);
    if (rr(0, 2) == 0) { b = a; qd_offset_rect(&b, rr(-4, 4), rr(-4, 4)); if (rr(0, 2) == 0) qd_inset_rect(&b, rr(-3, 3), rr(-3, 3)); }
    if (rr(0, 9) == 0) b = a;
    switch (k) {
    case 0: {
        Rect s;
        int f = qd_sect_rect(&a, &b, &s);
        expect[elen++] = f; put_res_rect(&s);
        put8(OP_SECT_RECT); putrect(&a); putrect(&b);
        break; }
    case 1: {
        Rect u;
        qd_union_rect(&a, &b, &u);
        put_res_rect(&u);
        put8(OP_UNION_RECT); putrect(&a); putrect(&b);
        break; }
    case 2:
        h = rr(world.left, world.right); v = rr(world.top, world.bottom);
        if (rr(0, 2) == 0) { h = a.left + rr(-1, 1); v = a.top + rr(-1, 1); }
        expect[elen++] = qd_pt_in_rect(h, v, &a);
        put8(OP_PT_IN_RECT); put16(h); put16(v); putrect(&a);
        break;
    case 3:
        expect[elen++] = qd_empty_rect(&a);
        put8(OP_EMPTY_RECT); putrect(&a);
        break;
    case 4:
        expect[elen++] = qd_equal_rect(&a, &b);
        put8(OP_EQUAL_RECT); putrect(&a); putrect(&b);
        break;
    case 5:
        n = qd_subtract_rect(&a, &b, o);
        expect[elen++] = n;
        for (i = 0; i < n; i++) put_res_rect(&o[i]);
        put8(OP_SUBTRACT_RECT); putrect(&a); putrect(&b);
        break;
    case 6:
        dh = rr(-50, 50); dv = rr(-50, 50);
        qd_offset_rect(&a, dh, dv);
        put_res_rect(&a);
        put8(OP_OFFSET_RECT); { Rect orig = a; qd_offset_rect(&orig, -dh, -dv); putrect(&orig); } put16(dh); put16(dv);
        break;
    default:
        dh = rr(-20, 20); dv = rr(-20, 20);
        qd_inset_rect(&a, dh, dv);
        put_res_rect(&a);
        put8(OP_INSET_RECT); { Rect orig = a; qd_inset_rect(&orig, -dh, -dv); putrect(&orig); } put16(dh); put16(dv);
        break;
    }
    note("UTIL %d\n", k);
}
#ifndef HAVE_MORE
#endif

static void random_command(int groups)
{
    for (;;) {
        int k = rr(0, 99);
        if (k < 35 && (groups & G_RECT)) { if (rr(0, 3) == 0) gen_rgn(); else c_rect(rr(0, 4)); return; }
        if (k < 45 && (groups & G_STATE)) {
            switch (rr(0, 8)) {
            case 0: c_pen_size(); break; case 1: c_pen_mode(); break; case 2: c_pen_pat(); break;
            case 3: c_back_pat(); break; case 4: c_pen_normal(); break; case 5: c_clip_rect(); break;
            case 6: c_clip_rects(); break; case 7: c_set_origin(); break; default: c_move_to(); break;
            }
            return;
        }
        if (k < 50 && (groups & G_STATE)) { if (rr(0, 1)) c_move(); else c_move_to(); return; }
        if (k < 55 && (groups & G_RECT)) { c_get_pixel(); return; }
        if (k < 65 && (groups & G_LINE)) { gen_line(); return; }
        if (k < 75 && (groups & G_SHAPE)) { gen_shape(); return; }
        if (k < 85 && (groups & G_COPY)) { gen_copy(); return; }
        if (k < 90 && (groups & G_POLY)) { gen_poly(); return; }
        if (k < 93 && (groups & G_MASK)) { gen_cmask(); return; }
        if (k < 95 && (groups & G_TEXT)) { gen_text(); return; }
        if (groups & G_UTIL) { gen_util(); return; }
        if (groups & G_RECT) { c_rect(rr(0, 4)); return; }
        if (groups & G_STATE) { c_pen_size(); return; }
        if (groups & G_LINE) { gen_line(); return; }
        return;
    }
}

#define SCRATCH_LO 0x1F000      /* the engine's own areas: not compared */

/* QD_RTL=dir: every scene that passes is also written there for the RTL testbench (tb_qd_top.v):
 *   sNNNN.cmd   the command stream           sNNNN.res   the answer bytes, one hex byte a line
 *   sNNNN.len   the number of bytes of the two
 *   sNNNN.init10 / init32   the VRAM before  sNNNN.exp10 / exp32   the VRAM after (words of 4 bytes, hex)
 * blk10 is the words 0..16383 of the VRAM (bytes 0..64K-1), blk32 the others */
static int scene_no;
static void write_words(const char *path, const uint8_t *m, int first_word)
{
    FILE *f = fopen(path, "w");
    int i;
    for (i = 0; i < 16384; i++) {
        const uint8_t *b = m + (first_word + i) * 4;
        fprintf(f, "%08x\n", b[0] | b[1] << 8 | b[2] << 16 | (unsigned)b[3] << 24);
    }
    fclose(f);
}
static void export_scene(const char *dir)
{
    char path[512];
    FILE *f;
    long i;
    snprintf(path, sizeof path, "%s/s%04d.cmd", dir, scene_no); f = fopen(path, "w");
    for (i = 0; i < slen; i++) fprintf(f, "%02x\n", stream[i]);
    fclose(f);
    snprintf(path, sizeof path, "%s/s%04d.res", dir, scene_no); f = fopen(path, "w");
    for (i = 0; i < elen; i++) fprintf(f, "%02x\n", expect[i]);
    fclose(f);
    snprintf(path, sizeof path, "%s/s%04d.init10", dir, scene_no); write_words(path, init_vram, 0);
    snprintf(path, sizeof path, "%s/s%04d.init32", dir, scene_no); write_words(path, init_vram, 16384);
    snprintf(path, sizeof path, "%s/s%04d.exp10", dir, scene_no); write_words(path, ref_vram, 0);
    snprintf(path, sizeof path, "%s/s%04d.exp32", dir, scene_no); write_words(path, ref_vram, 16384);
    snprintf(path, sizeof path, "%s/s%04d.len", dir, scene_no); f = fopen(path, "w"); fprintf(f, "%ld %ld\n", slen, elen); fclose(f);
    scene_no++;
}

#define PIC_AT 0x1FC00      /* the last 1 KB of the engine area: the scratch is 1 KB at $1F800, the copy buffer 2 KB at $1F000 */
#define PIC_ROOM 1024       /* the room of the list: PIC_AT up to the end of the VRAM */
#define PIC_MAX 200         /* the list stops growing after this many bytes (the last command, a COPY_BITS_RAM at most 750, can still go over it) */
static long pic_init_len, pic_start, pic_len, pic_elen, pic_limit;
static int pic_over;
static uint8_t pic_s2[64], pic_e2[1 << 16];
static long pic_s2len, pic_e2len;
static int run_scene(int groups, int ncmds, const char *dump)
{
    long i;
    int rb, w, h, c;
    unsigned long base;
    Rect b;
    qde_reset(&Q);
    /* the same random VRAM in both worlds */
    for (i = 0; i < VRAM_SIZE; i++) vram[i] = ref_vram[i] = (rr(0, 3) == 0) ? rr(0, 255) : (i & 1 ? 0x33 : 0xCC);
    slen = elen = logpos = 0;
    nfonts = 0;
    mask_top = 0x16000;
    if (!init_vram) init_vram = malloc(RV_SIZE);
    memcpy(init_vram, vram, VRAM_SIZE);
    FONT_AT = 0x1C000;
    if (rr(0, 4) == 0) { rb = 80; w = 640; h = 480; base = 0; }
    else {
        rb = rr(6, 40); w = rr(rb * 8 - 7, rb * 8); h = rr(20, 120); base = rr(0x2000, 0xF000) & ~1;
        if (rr(0, 5) == 0) { base = 0x10000 + (rr(0, 0xC00) & ~1); if (rr(0, 1)) FONT_AT = 0x200; }   /* the bitmap in the same 64 KB as the fonts (the copy compares low words), or above them (high words) */
        else if (rr(0, 3) == 0) { FONT_AT = 0x200; base = rr(0x3000, 0xF000) & ~1; }   /* the fonts below the bitmap: the copy runs backwards */
    }
    qd_set_rect(&b, rr(-100, 100), rr(-100, 100), 0, 0);   /* (left, top) */
    { short l = b.left, t = b.top; qd_set_rect(&b, l, t, l + w, t + h); }
    memset(&bmap, 0, sizeof bmap);
    bmap.vram = base; bmap.rowBytes = rb; bmap.bounds = b;
    qd_init_port(&port, &bmap);
    thePort = &port;
    world.left = b.left - 20; world.top = b.top - 20; world.right = b.right + 20; world.bottom = b.bottom + 20;
    put8(OP_INIT_PORT); put16(base & 0xFFFF); put8(base >> 16); put16(rb); putrect(&b);
    note("INIT_PORT base %lx rb %d bounds %d %d %d %d\n", base, rb, b.top, b.left, b.bottom, b.right);
    {
        int step = getenv("QD_STEP") != 0;
        static long cpos[4096], lpos[4096];
        static uint8_t *snap[4096];
        long from = 0;
        cpos[0] = slen; lpos[0] = logpos;
        if (step) snap[0] = malloc(SCRATCH_LO), memcpy(snap[0], ref_vram, SCRATCH_LO);
        if (getenv("QD_PIC")) {           /* QD_PIC=1: the scene is recorded (REC_BEGIN .. REC_END), checked, and then run again from the VRAM (EXEC_LIST) on a fresh engine */
            pic_init_len = slen;
            pic_limit = PIC_ROOM;
            if (atoi(getenv("QD_PIC")) == 2 && rr(0, 2) == 0) pic_limit = rr(10, 160);      /* QD_PIC=2: a third of the scenes have a limit that the list may not fit in */
            put8(OP_REC_BEGIN); put16(PIC_AT & 0xFFFF); put8(PIC_AT >> 16); put16(pic_limit);
            pic_start = slen;
        }
        for (c = 0; c < ncmds; c++) {
            random_command(groups);
            if (getenv("QD_PIC") && slen - pic_start > PIC_MAX) break;
            if (step && c + 1 < 4096) { cpos[c + 1] = slen; lpos[c + 1] = logpos; snap[c + 1] = malloc(SCRATCH_LO); memcpy(snap[c + 1], ref_vram, SCRATCH_LO); }
        }
        if (getenv("QD_CHECKSRC")) { long k; for (k = 0x12000; k < 0x1C000; k++) if (vram[k] != ref_vram[k]) { printf("SOURCE AREA differs at %05lx before the run: %02x %02x\n", k, vram[k], ref_vram[k]); break; } }
        if (step) {                       /* QD_STEP=1: run command by command and name the first one that differs */
            for (c = 0; c <= ncmds && c < 4095; c++) {
                long j;
                qde_push_cmd(&Q, stream + from, cpos[c] - from);
                from = cpos[c];
                if (qde_run(&Q, 400000000L) < 0) { printf("firmware did not come back (command %d)\n", c); break; }
                for (j = 0x12000; j < 0x1C000; j++)
                    if (vram[j] != ref_vram[j]) {
                        printf("STEP: after command %d the SOURCE AREA differs at %05lx: engine %02x reference %02x\nlast command: %.*s\n", c, j, vram[j], ref_vram[j],
                               (int)(lpos[c] - lpos[c > 0 ? c - 1 : 0]), logbuf + lpos[c > 0 ? c - 1 : 0]);
                        goto fail;
                    }
                for (j = 0; j < 0x12000; j++)
                    if (vram[j] != snap[c][j]) {
                        if (getenv("QD_DUMPDIR")) {
                            char path[512]; FILE *f;
                            snprintf(path, sizeof path, "%s/fail.cmd", getenv("QD_DUMPDIR")); f = fopen(path, "wb"); fwrite(stream, 1, cpos[c], f); fclose(f);
                            snprintf(path, sizeof path, "%s/fail.vram", getenv("QD_DUMPDIR")); f = fopen(path, "wb"); fwrite(init_vram, 1, VRAM_SIZE, f); fclose(f);
                            snprintf(path, sizeof path, "%s/fail.pos", getenv("QD_DUMPDIR")); f = fopen(path, "w"); fprintf(f, "%ld %ld\n", cpos[c > 0 ? c - 1 : 0], cpos[c]); fclose(f);
                        }
                        { long k, n = 0; for (k = 0x12000; k < 0x1C000 && n < 4; k++) if (vram[k] != ref_vram[k] && 0) { n++; } }
                        { long k, n = 0; for (k = j; k < 0x12000 && n < 24; k++) if (vram[k] != snap[c][k]) { printf("  diff %05lx engine %02x reference %02x\n", k, vram[k], snap[c][k]); n++; } }
                        printf("STEP: after command %d the VRAM differs at %05lx: engine %02x reference %02x\nlast command: %.*s\n", c, j, vram[j], snap[c][j],
                               (int)(lpos[c] - lpos[c > 0 ? c - 1 : 0]), logbuf + lpos[c > 0 ? c - 1 : 0]);
                        goto fail;
                    }
            }
            { long k, n = 0; for (k = 0x12000; k < 0x1C000 && n < 6; k++) if (vram[k] != ref_vram[k]) { printf("SOURCE AREA differs after the run at %05lx: engine %02x reference %02x\n", k, vram[k], ref_vram[k]); n++; } }
            printf("STEP: every command matched\n");
            return 0;
        }
    }
    if (getenv("QD_PIC")) {
        pic_len = slen - pic_start;
        pic_elen = elen;
        put8(OP_REC_END);
        pic_over = pic_len + 1 > pic_limit;         /* REC_END's own opcode is a byte of the record */
        if (pic_over) { expect[elen++] = 0; expect[elen++] = 0; }
        else { expect[elen++] = pic_len & 255; expect[elen++] = pic_len >> 8; }
    }
    put8(OP_SYNC);
    expect[elen++] = 0x55;
    /* run the firmware */
    qde_push_cmd(&Q, stream, slen);
    if (qde_run(&Q, 400000000L) < 0) { printf("firmware did not come back to the command loop\n"); goto fail; }
    for (i = 0; i < SCRATCH_LO; i++)
        if (vram[i] != ref_vram[i]) {
            printf("VRAM differs at %05lx: engine %02x reference %02x\n", i, vram[i], ref_vram[i]);
            goto fail;
        }
    if (Q.dir_bad) { printf("%ld of %ld blitter copies ran in the wrong direction\n", Q.dir_bad, Q.blits); goto fail; }
    if (Q.res_wr != elen || memcmp(Q.res, expect, elen)) {
        printf("results differ: engine %ld bytes, reference %ld\n", (long)Q.res_wr, elen);
        for (i = 0; i < elen && i < Q.res_wr; i++) if (Q.res[i] != expect[i]) { printf("  byte %ld engine %02x reference %02x\n", i, Q.res[i], expect[i]); break; }
        goto fail;
    }
    if (getenv("QD_PIC") && !pic_over) {
        /* the second run: a fresh engine and the VRAM as it was; INIT_PORT, then the list from the VRAM */
        uint8_t *s2 = pic_s2;
        long n = 0;
        uint8_t *e2 = pic_e2;
        long e2len = pic_elen;
        { long j; for (j = 0; j < pic_len; j++) if (vram[PIC_AT + j] != stream[pic_start + j]) { printf("REC: the list differs from the command stream at byte %ld: recorded %02x sent %02x (rn %ld ra %lx)\n", j, vram[PIC_AT + j], stream[pic_start + j], Q.rn, Q.ra); goto fail; } }
        memcpy(e2, expect, pic_elen);
        e2[e2len++] = 0x55;
        memcpy(s2, stream, pic_init_len); n = pic_init_len;
        s2[n++] = OP_EXEC_LIST; s2[n++] = PIC_AT & 255; s2[n++] = (PIC_AT >> 8) & 255; s2[n++] = PIC_AT >> 16;
        s2[n++] = pic_len & 255; s2[n++] = pic_len >> 8;
        s2[n++] = OP_SYNC;
        pic_s2len = n; pic_e2len = e2len;
        { long j; for (j = 0; j < SCRATCH_LO; j++) vram[j] = init_vram[j]; }
        qde_reset(&Q);
        qde_push_cmd(&Q, s2, n);
        if (qde_run(&Q, 400000000L) < 0) { printf("EXEC_LIST: the firmware did not come back to the command loop\n"); goto fail; }
        for (i = 0; i < SCRATCH_LO; i++)
            if (vram[i] != ref_vram[i]) { printf("EXEC_LIST: VRAM differs at %05lx: engine %02x reference %02x (list of %ld bytes)\n", i, vram[i], ref_vram[i], pic_len); goto fail; }
        if (Q.res_wr != e2len || memcmp(Q.res, e2, e2len)) {
            printf("EXEC_LIST: results differ: engine %ld bytes, expected %ld\n", (long)Q.res_wr, e2len);
            for (i = 0; i < e2len && i < Q.res_wr; i++) if (Q.res[i] != e2[i]) { printf("  byte %ld engine %02x expected %02x\n", i, Q.res[i], e2[i]); break; }
            goto fail;
        }
        if (Q.sn != 0) { printf("EXEC_LIST: %ld bytes of the list left\n", Q.sn); goto fail; }
    }
    if (getenv("QD_INSTRS")) printf("  scene: %ld engine instructions, %ld blits\n", Q.instrs, Q.blits);
    if (getenv("QD_RTL")) export_scene(getenv("QD_RTL"));
    if (getenv("QD_RTL") && getenv("QD_PIC") && !pic_over) {      /* the second run as a scene of its own: the VRAM at the start with the list in it, the same picture at the end */
        static uint8_t sv_stream[1 << 19], sv_expect[1 << 16], *ini2;
        long sv_slen = slen, sv_elen = elen;
        uint8_t *sv_init = init_vram;
        memcpy(sv_stream, stream, slen); memcpy(sv_expect, expect, elen);
        ini2 = malloc(RV_SIZE);
        memcpy(ini2, init_vram, RV_SIZE);
        memcpy(ini2 + PIC_AT, stream + pic_start, pic_len);
        init_vram = ini2;
        memcpy(stream, pic_s2, pic_s2len); slen = pic_s2len;
        memcpy(expect, pic_e2, pic_e2len); elen = pic_e2len;
        export_scene(getenv("QD_RTL"));
        init_vram = sv_init; free(ini2);
        memcpy(stream, sv_stream, sv_slen); slen = sv_slen; memcpy(expect, sv_expect, sv_elen); elen = sv_elen;
    }
    return 0;
fail:
    if (getenv("QD_DM")) {
        int a;
        for (a = 0; a < 0x100; a++) printf("%s%04x", (a & 15) ? " " : "\nDM %02x:", Q.dm[a]);
        printf("\n");
    }
    printf("--- scene log ---\n%s", logbuf);
    if (dump) { FILE *f = fopen(dump, "wb"); fwrite(stream, 1, slen, f); fclose(f); }
    return 1;
}

/* QD_COV=file.lst: the listing of qdasm; prints the source lines that never ran in this run */
static void coverage(const char *lst)
{
    FILE *f = fopen(lst, "r");
    char line[512];
    long total = 0, miss = 0;
    if (!f) return;
    while (fgets(line, sizeof line, f)) {
        unsigned pc;
        char *words, *p;
        int nw = 0, covered = 0, i;
        if (sscanf(line, "%x", &pc) != 1) continue;
        words = line + 5;
        p = words;
        for (i = 0; i < 3 && p[0] != ' ' ; i++) { nw++; p += 5; }
        for (i = 0; i < nw; i++) covered |= Q.hits[pc + i] != 0;
        total++;
        if (!covered && !strstr(line, ".word")) { miss++; printf("  not run: %s", line); }
    }
    fclose(f);
    printf("coverage: %ld of %ld source lines ran\n", total - miss, total);
}

int main(int argc, char **argv)
{
    int seed, nsc, ncmds, groups = 0x1FF, s;
    if (argc < 5) { fprintf(stderr, "usage: qd_test fw.hex SEED NSCENES NCMDS [GROUPS] [dump]\n"); return 2; }
    seed = atoi(argv[2]); nsc = atoi(argv[3]); ncmds = atoi(argv[4]);
    if (argc > 5) groups = atoi(argv[5]);
    ref_vram = malloc(RV_SIZE);
    RV = ref_vram;
    qde_load_hex(&Q, argv[1]);
    rs = seed * 2654435761u + 1;
    for (s = 0; s < nsc; s++) {
        if (run_scene(groups, ncmds, argc > 6 ? argv[6] : 0)) { printf("FAIL: scene %d of seed %d (%ld instructions in the last command run)\n", s, seed, Q.instrs); return 1; }
    }
    printf("PASS qd_test: seed %d, %d scenes x %d commands, groups %d\n", seed, nsc, ncmds, groups);
    if (getenv("QD_COV")) coverage(getenv("QD_COV"));
    return 0;
}
