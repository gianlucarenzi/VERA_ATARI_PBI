/* qd_ref.h - reference semantics of QuickDraw-lite for qd-0.1, on a flat VRAM.
 *
 * This is the specification the engine firmware has to meet pixel for pixel.  It is a port of the
 * portable C of OpenGEOS (src/qd/draw.c, blit.c, text.c, rect.c, fillrows.c, blitrows.c, with
 * inc/og_qd.h): the same algorithms and the same short (16 bit) arithmetic, the VERA data port
 * kernels replaced by plain array accesses.  The VRAM it draws on is the pointer RV (a second array
 * apart from the one of the instruction set simulator, so the two never share a bug).
 */
#ifndef QD_REF_H
#define QD_REF_H
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RV_SIZE 131072
static uint8_t *RV;

#define QD_COPY 0
#define QD_OR 1
#define QD_XOR 2
#define QD_BIC 3
#define QD_NOT 4
#define QD_BOLD 1
#define QD_ITALIC 2
#define QD_UNDERLINE 4
#define QD_MAXCLIP 8
#define QD_MAXFONTH 24

typedef struct { short v, h; } Point;
typedef struct { short top, left, bottom, right; } Rect;
typedef struct { uint8_t p[8]; } Pattern;
typedef struct {
    const uint8_t *ram;       /* pixels in host memory (CopyBits source), or NULL: in RV */
    unsigned long vram;
    unsigned short rowBytes;
    Rect bounds;
} BitMap;
typedef struct {
    uint8_t height, ascent, first, last, rowBytes;
    const uint8_t *width, *bits;     /* host copies; the engine reads the same bytes from the VRAM */
} Font;
typedef struct {
    BitMap bits;
    Rect clip[QD_MAXCLIP];
    uint8_t nclip;
    Point pnLoc, pnSize;
    Pattern pnPat, bkPat;
    uint8_t pnMode;
    const Font *txFont;
    uint8_t txFace, txMode;
} GrafPort;

static GrafPort *thePort;
static const Pattern qd_white = {{0, 0, 0, 0, 0, 0, 0, 0}};
static const Pattern qd_black = {{255, 255, 255, 255, 255, 255, 255, 255}};

/* ---- rectangles ---- */
static void qd_set_rect(Rect *r, short l, short t, short rr, short b) { r->left = l; r->top = t; r->right = rr; r->bottom = b; }
static void qd_offset_rect(Rect *r, short dh, short dv) { r->left += dh; r->right += dh; r->top += dv; r->bottom += dv; }
static void qd_inset_rect(Rect *r, short dh, short dv) { r->left += dh; r->right -= dh; r->top += dv; r->bottom -= dv; }
static int qd_empty_rect(const Rect *r) { return r->left >= r->right || r->top >= r->bottom; }
static int qd_equal_rect(const Rect *a, const Rect *b) { return a->left == b->left && a->top == b->top && a->right == b->right && a->bottom == b->bottom; }
static int qd_pt_in_rect(short h, short v, const Rect *r) { return h >= r->left && h < r->right && v >= r->top && v < r->bottom; }
static int qd_sect_rect(const Rect *a, const Rect *b, Rect *out)
{
    short l = a->left > b->left ? a->left : b->left, t = a->top > b->top ? a->top : b->top;
    short r = a->right < b->right ? a->right : b->right, bt = a->bottom < b->bottom ? a->bottom : b->bottom;
    if (l >= r || t >= bt) { out->left = out->top = out->right = out->bottom = 0; return 0; }
    out->left = l; out->top = t; out->right = r; out->bottom = bt;
    return 1;
}
static void qd_union_rect(const Rect *a, const Rect *b, Rect *out)
{
    Rect o;
    o.left = a->left < b->left ? a->left : b->left; o.top = a->top < b->top ? a->top : b->top;
    o.right = a->right > b->right ? a->right : b->right; o.bottom = a->bottom > b->bottom ? a->bottom : b->bottom;
    *out = o;
}
static int qd_subtract_rect(const Rect *a, const Rect *b, Rect *out)
{
    Rect s;
    int n = 0;
    if (qd_empty_rect(a)) return 0;
    if (!qd_sect_rect(a, b, &s)) { out[0] = *a; return 1; }
    if (s.top > a->top) { out[n].left = a->left; out[n].top = a->top; out[n].right = a->right; out[n].bottom = s.top; ++n; }
    if (s.bottom < a->bottom) { out[n].left = a->left; out[n].top = s.bottom; out[n].right = a->right; out[n].bottom = a->bottom; ++n; }
    if (s.left > a->left) { out[n].left = a->left; out[n].top = s.top; out[n].right = s.left; out[n].bottom = s.bottom; ++n; }
    if (s.right < a->right) { out[n].left = s.right; out[n].top = s.top; out[n].right = a->right; out[n].bottom = s.bottom; ++n; }
    return n;
}

/* ---- one byte of a drawing ---- */
static uint8_t qd_edge(uint8_t old, uint8_t v, uint8_t m, int op)
{
    if (op == QD_COPY) return (old & ~m) | (v & m);
    if (op == QD_OR) return old | (v & m);
    if (op == QD_XOR) return old ^ (v & m);
    return old & ~(v & m);
}
static uint8_t rotl8(uint8_t v, int s) { return s ? (uint8_t)((v << s) | (v >> (8 - s))) : v; }

/* rows of destination bytes: a pattern byte per row (fillrows.c) */
static void fill_rows(unsigned long a, unsigned rb, int rows, int n, uint8_t lm, uint8_t rm, int op, int pi, const uint8_t *pp, int fs, uint8_t inv)
{
    for (; rows; --rows) {
        uint8_t v = rotl8(pp[pi], fs) ^ inv;
        int i;
        pi = (pi + 1) & 7;
        for (i = 0; i < n; i++) {
            uint8_t m = 0xFF;
            if (i == 0) m = lm;
            if (i == n - 1) m &= rm;
            RV[(a + i) & (RV_SIZE - 1)] = qd_edge(RV[(a + i) & (RV_SIZE - 1)], v, m, op);
        }
        a += rb;
    }
}

static const uint8_t lmask[8] = {0xFF, 0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01};
static const uint8_t rmask[8] = {0x80, 0xC0, 0xE0, 0xF0, 0xF8, 0xFC, 0xFE, 0xFF};

/* pixels x0..x1-1, y0..y1-1 of the port's bitmap (draw.c fill_px) */
static void fill_px(short x0, short y0, short x1, short y1, const Pattern *pat, int mode)
{
    const BitMap *bm = &thePort->bits;
    fill_rows(bm->vram + (unsigned)(y0) * bm->rowBytes + (x0 >> 3), bm->rowBytes, y1 - y0, ((x1 - 1) >> 3) - (x0 >> 3) + 1,
              lmask[x0 & 7], rmask[(x1 - 1) & 7], mode & 3, (uint8_t)(y0 + bm->bounds.top) & 7, pat->p,
              bm->bounds.left & 7, (mode & QD_NOT) ? 0xFF : 0);
}

static void paint_one(const Rect *c, const Pattern *pat, int mode)
{
    const BitMap *bm = &thePort->bits;
    short w = bm->bounds.right - bm->bounds.left, h = bm->bounds.bottom - bm->bounds.top;
    short x0 = c->left - bm->bounds.left, y0 = c->top - bm->bounds.top, x1 = c->right - bm->bounds.left, y1 = c->bottom - bm->bounds.top;
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > w) x1 = w;
    if (y1 > h) y1 = h;
    if (x0 >= x1 || y0 >= y1) return;
    fill_px(x0, y0, x1, y1, pat, mode);
}

static void qd_paint_local(const Rect *r, const Pattern *pat, int mode)
{
    int i;
    Rect c;
    for (i = 0; i < thePort->nclip; ++i)
        if (qd_sect_rect(r, &thePort->clip[i], &c)) paint_one(&c, pat, mode);
}

/* ---- port, pen ---- */
static void qd_init_port(GrafPort *port, const BitMap *bits)
{
    port->bits = *bits;
    port->clip[0] = bits->bounds;
    port->nclip = 1;
    port->pnLoc.h = bits->bounds.left;
    port->pnLoc.v = bits->bounds.top;
    port->pnSize.h = port->pnSize.v = 1;
    port->pnPat = qd_black;
    port->bkPat = qd_white;
    port->pnMode = QD_COPY;
    port->txFont = 0;
    port->txFace = 0;
    port->txMode = QD_OR;
}
static void qd_set_origin(short h, short v)
{
    BitMap *b = &thePort->bits;
    short w = b->bounds.right - b->bounds.left, hh = b->bounds.bottom - b->bounds.top;
    b->bounds.left = h; b->bounds.top = v; b->bounds.right = h + w; b->bounds.bottom = v + hh;
}
static void qd_clip_rect(const Rect *r) { thePort->clip[0] = *r; thePort->nclip = 1; }
static void qd_clip_rects(const Rect *rs, int n)
{
    int i;
    if (n > QD_MAXCLIP) n = QD_MAXCLIP;
    for (i = 0; i < n; ++i) thePort->clip[i] = rs[i];
    thePort->nclip = n;
}
static void qd_pen_normal(void) { thePort->pnSize.h = thePort->pnSize.v = 1; thePort->pnMode = QD_COPY; thePort->pnPat = qd_black; }

static void qd_paint_rect(const Rect *r) { if (thePort->pnSize.h > 0 && thePort->pnSize.v > 0) qd_paint_local(r, &thePort->pnPat, thePort->pnMode); }
static void qd_erase_rect(const Rect *r) { qd_paint_local(r, &thePort->bkPat, QD_COPY); }
static void qd_invert_rect(const Rect *r) { qd_paint_local(r, &qd_black, QD_XOR); }
static void qd_fill_rect(const Rect *r, const Pattern *pat) { qd_paint_local(r, pat, QD_COPY); }
static void qd_frame_rect(const Rect *r)
{
    short pw = thePort->pnSize.h, ph = thePort->pnSize.v;
    Rect t;
    if (qd_empty_rect(r) || pw <= 0 || ph <= 0) return;
    if (r->right - r->left <= 2 * pw || r->bottom - r->top <= 2 * ph) { qd_paint_local(r, &thePort->pnPat, thePort->pnMode); return; }
    qd_set_rect(&t, r->left, r->top, r->right, r->top + ph); qd_paint_local(&t, &thePort->pnPat, thePort->pnMode);
    qd_set_rect(&t, r->left, r->bottom - ph, r->right, r->bottom); qd_paint_local(&t, &thePort->pnPat, thePort->pnMode);
    qd_set_rect(&t, r->left, r->top + ph, r->left + pw, r->bottom - ph); qd_paint_local(&t, &thePort->pnPat, thePort->pnMode);
    qd_set_rect(&t, r->right - pw, r->top + ph, r->right, r->bottom - ph); qd_paint_local(&t, &thePort->pnPat, thePort->pnMode);
}

/* ---- simplified regions: a list of rectangles in the command stream ---- */
static void qd_frame_rgn(const Rect *rs, int n) { int i; for (i = 0; i < n; ++i) qd_frame_rect(&rs[i]); }
static void qd_paint_rgn(const Rect *rs, int n) { int i; for (i = 0; i < n; ++i) qd_paint_rect(&rs[i]); }
static void qd_erase_rgn(const Rect *rs, int n) { int i; for (i = 0; i < n; ++i) qd_erase_rect(&rs[i]); }
static void qd_invert_rgn(const Rect *rs, int n) { int i; for (i = 0; i < n; ++i) qd_invert_rect(&rs[i]); }
static void qd_fill_rgn(const Pattern *pat, const Rect *rs, int n) { int i; for (i = 0; i < n; ++i) qd_paint_local(&rs[i], pat, QD_COPY); }
static int qd_pt_in_rgn(short h, short v, const Rect *rs, int n)
{
    int i;
    for (i = 0; i < n; ++i) if (qd_pt_in_rect(h, v, &rs[i])) return 1;
    return 0;
}

/* ---- round rectangles and ovals (draw.c) ---- */
static int ell_inset(int ow, int oh, int k)
{
    /* the inset of row k (0 = top) of an ow x oh ellipse: m the largest integer with m^2 oh^2 <= ow^2 (oh^2 - ay^2), ay = |2k + 1 - oh|,
     * the pixels with |2j + 1 - ow| <= m are in: inset (ow - m) / 2, or 0 from m >= ow - 1.  (OpenGEOS walks it with additions only.) */
    long ay, m;
    unsigned long lim;
    if ((unsigned char)(oh - 1 - k) < k) k = oh - 1 - k;
    ay = (long)oh - 1 - 2 * (long)k;
    if (ay < 0) ay = -ay;
    lim = (unsigned long)ow * ow * ((unsigned long)oh * oh - (unsigned long)(ay * ay));
    for (m = 0; (unsigned long)(m + 1) * (m + 1) * (unsigned long)oh * oh <= lim; ++m) {}
    return m >= (unsigned char)(ow - 1) ? 0 : (int)((ow - m) >> 1);
}
static void extent(const Rect *r, int ow, int oh, short y, short *l, short *rt)
{
    short w = r->right - r->left, h = r->bottom - r->top, i = y - r->top;
    int tr, br, inset = 0;
    if (w < ow) ow = w;
    if (h < oh) oh = h;
    if (ow && oh) {
        tr = oh >> 1;
        br = oh - tr;
        if (i < tr) inset = ell_inset(ow, oh, i);
        else if (i >= h - br) inset = ell_inset(ow, oh, oh - (h - i));
    }
    *l = r->left + inset;
    *rt = r->right - inset;
}
static void span(short l, short y, short r, const Pattern *pat, int mode)
{
    Rect s;
    if (l >= r) return;
    s.left = l; s.top = y; s.right = r; s.bottom = y + 1;
    qd_paint_local(&s, pat, mode);
}
#define SHAPE_FRAME 0
#define SHAPE_PAINT 1
#define SHAPE_ERASE 2
#define SHAPE_INVERT 3
static void round_shape(const Rect *r, int ow, int oh, int op)
{
    const Pattern *pat = &thePort->pnPat;
    int mode = thePort->pnMode;
    short y, ol, orr, il, ir, pw = thePort->pnSize.h, ph = thePort->pnSize.v;
    Rect in;
    int iw = 0, ih = 0, has_inner = 0;
    if (qd_empty_rect(r)) return;
    if (op == SHAPE_ERASE) { pat = &thePort->bkPat; mode = QD_COPY; }
    else if (op == SHAPE_INVERT) { pat = &qd_black; mode = QD_XOR; }
    else if (pw <= 0 || ph <= 0) return;
    if (op == SHAPE_FRAME) {
        in = *r;
        qd_inset_rect(&in, pw, ph);
        has_inner = !qd_empty_rect(&in);
        iw = ow > 2 * pw ? ow - 2 * pw : 0;
        ih = oh > 2 * ph ? oh - 2 * ph : 0;
    }
    for (y = r->top; y < r->bottom; ++y) {
        extent(r, ow, oh, y, &ol, &orr);
        if (has_inner && y >= in.top && y < in.bottom) {
            extent(&in, iw, ih, y, &il, &ir);
            if (il < ol) il = ol;
            if (ir > orr) ir = orr;
            if (il >= ir) span(ol, y, orr, pat, mode);
            else { span(ol, y, il, pat, mode); span(ir, y, orr, pat, mode); }
        } else span(ol, y, orr, pat, mode);
    }
}
static int dim255(short v) { return v > 255 ? 255 : (v > 0 ? v : 0); }
static void qd_round_rect(int op, const Rect *r, int ow, int oh) { round_shape(r, ow, oh, op); }
static void qd_oval(int op, const Rect *r) { round_shape(r, dim255(r->right - r->left), dim255(r->bottom - r->top), op); }

/* ---- lines ---- */
static void pen_rect(short x, short y)
{
    Rect r;
    r.left = x; r.top = y; r.right = x + thePort->pnSize.h; r.bottom = y + thePort->pnSize.v;
    qd_paint_local(&r, &thePort->pnPat, thePort->pnMode);
}
static void draw_line(short x0, short y0, short x1, short y1)
{
    short dx, dy, sx, sy, err, e2;
    Rect r;
    if (thePort->pnSize.h <= 0 || thePort->pnSize.v <= 0) return;
    if (y0 == y1 || x0 == x1) {
        r.left = x0 < x1 ? x0 : x1; r.top = y0 < y1 ? y0 : y1;
        r.right = (x0 > x1 ? x0 : x1) + thePort->pnSize.h; r.bottom = (y0 > y1 ? y0 : y1) + thePort->pnSize.v;
        qd_paint_local(&r, &thePort->pnPat, thePort->pnMode);
        return;
    }
    dx = x1 > x0 ? x1 - x0 : x0 - x1;
    dy = y1 > y0 ? y0 - y1 : y1 - y0;
    sx = x0 < x1 ? 1 : -1;
    sy = y0 < y1 ? 1 : -1;
    err = dx + dy;
    for (;;) {
        pen_rect(x0, y0);
        if (x0 == x1 && y0 == y1) break;
        e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}
static void qd_line_to(short h, short v) { draw_line(thePort->pnLoc.h, thePort->pnLoc.v, h, v); thePort->pnLoc.h = h; thePort->pnLoc.v = v; }
static void qd_line(short dh, short dv) { qd_line_to(thePort->pnLoc.h + dh, thePort->pnLoc.v + dv); }
static int qd_get_pixel(short h, short v)
{
    const BitMap *bm = &thePort->bits;
    short x = h - bm->bounds.left, y = v - bm->bounds.top;
    if (x < 0 || y < 0 || x >= bm->bounds.right - bm->bounds.left || y >= bm->bounds.bottom - bm->bounds.top) return 0;
    return (RV[(bm->vram + (unsigned long)y * bm->rowBytes + (x >> 3)) & (RV_SIZE - 1)] >> (7 - (x & 7))) & 1;
}

/* ---- CopyBits (blit.c, blitrows.c) ---- */
static short fdiv8(short v) { return (short)(v >> 3); }
static void blit_rows_ref(const BitMap *src, short x0, short y0, short x1, short y1, short dxs, short dys, int mode)
{
    const BitMap *dst = &thePort->bits;
    int b0 = (uint8_t)(x0 >> 3), b1 = (uint8_t)((x1 - 1) >> 3), nb = (uint8_t)(b1 - b0 + 1);
    short sb0 = fdiv8((short)(8 * b0 + dxs)), last = (short)(src->rowBytes - 1), from, to, y, srow;
    int down, ncopy, off, r = dxs & 7, rr = 8 - r, i, rows = y1 - y0, op = mode & 3;
    uint8_t inv = (mode & QD_NOT) ? 0xFF : 0, lm = 0xFF >> (x0 & 7), rm = 0xFF << (7 - ((x1 - 1) & 7));
    unsigned long da, sa;
    long dstep, sstep;
    uint8_t sbuf[96];

    down = (src->ram == 0 && src->vram == dst->vram && dys < 0);
    y = down ? (short)(y1 - 1) : y0;
    srow = (short)(y + dys);
    from = sb0 < 0 ? 0 : sb0;
    to = (short)(sb0 + nb);
    if (to > last) to = last;
    ncopy = to >= from ? to - from + 1 : 0;
    off = from - sb0;
    da = dst->vram + (unsigned long)y * dst->rowBytes + b0;
    sa = src->vram + (unsigned long)srow * src->rowBytes + (unsigned)from;
    dstep = down ? -(long)dst->rowBytes : (long)dst->rowBytes;
    sstep = down ? -(long)src->rowBytes : (long)src->rowBytes;
    {
        const uint8_t *sp = src->ram ? src->ram + (long)srow * src->rowBytes + (unsigned)from : 0;
        for (; rows; --rows) {
            memset(sbuf, 0, nb + 1);
            for (i = 0; i < ncopy; i++) sbuf[off + i] = src->ram ? sp[i] : RV[(sa + i) & (RV_SIZE - 1)];
            for (i = 0; i < nb; i++) {
                uint8_t v = r ? (uint8_t)((uint8_t)(sbuf[i] << r) | (uint8_t)(sbuf[i + 1] >> rr)) : sbuf[i], m = 0xFF;
                v ^= inv;
                if (i == 0) m = lm;
                if (i == nb - 1) m &= rm;
                RV[(da + i) & (RV_SIZE - 1)] = qd_edge(RV[(da + i) & (RV_SIZE - 1)], v, m, op);
            }
            da += dstep; sa += sstep;
            if (sp) sp += sstep;
        }
    }
}
static void qd_copy_bits(const BitMap *src, const Rect *srcRect, const Rect *dstRect, int mode)
{
    Rect wr[QD_MAXCLIP];
    const BitMap *db = &thePort->bits;
    short w = dstRect->right - dstRect->left, h = dstRect->bottom - dstRect->top, dh, dv, dxs, dys, pw, ph;
    Rect s, avail, c, px, rd;
    int i, j, k, n, used, same, ok;
    if (w <= 0 || h <= 0) return;
    s.left = srcRect->left; s.top = srcRect->top; s.right = s.left + w; s.bottom = s.top + h;
    dh = dstRect->left - s.left; dv = dstRect->top - s.top;
    if (!qd_sect_rect(&s, &src->bounds, &avail)) return;
    qd_offset_rect(&avail, dh, dv);
    dxs = db->bounds.left - src->bounds.left - dh;
    dys = db->bounds.top - src->bounds.top - dv;
    pw = db->bounds.right - db->bounds.left; ph = db->bounds.bottom - db->bounds.top;
    n = 0;
    for (i = 0; i < thePort->nclip; ++i) {
        if (!qd_sect_rect(&avail, &thePort->clip[i], &c)) continue;
        px.left = c.left - db->bounds.left; px.top = c.top - db->bounds.top; px.right = c.right - db->bounds.left; px.bottom = c.bottom - db->bounds.top;
        if (px.left < 0) px.left = 0;
        if (px.top < 0) px.top = 0;
        if (px.right > pw) px.right = pw;
        if (px.bottom > ph) px.bottom = ph;
        if (px.left < px.right && px.top < px.bottom) wr[n++] = px;
    }
    same = (n > 1 && !src->ram && !db->ram && src->vram == db->vram);
    used = 0;
    for (k = 0; k < n; ++k) {
        i = k;
        if (same) {
            for (i = 0; i < n; ++i) {
                if (used & (1 << i)) continue;
                ok = 1;
                for (j = 0; j < n && ok; ++j)
                    if (j != i && !(used & (1 << j))) {
                        rd = wr[j];
                        qd_offset_rect(&rd, dxs, dys);
                        if (qd_sect_rect(&wr[i], &rd, &c)) ok = 0;
                    }
                if (ok) break;
            }
            if (i == n) for (i = 0; used & (1 << i); ++i) {}
            used |= 1 << i;
        }
        blit_rows_ref(src, wr[i].left, wr[i].top, wr[i].right, wr[i].bottom, dxs, dys, mode);
    }
}
static void qd_scroll_rect(const Rect *r, short dh, short dv)
{
    Rect d, sr, rest[4];
    int n, i;
    d = *r;
    qd_offset_rect(&d, dh, dv);
    if (qd_sect_rect(&d, r, &d)) {
        BitMap self;
        sr = d;
        qd_offset_rect(&sr, -dh, -dv);
        self = thePort->bits;
        self.ram = 0;
        qd_copy_bits(&self, &sr, &d, QD_COPY);
        n = qd_subtract_rect(r, &d, rest);
    } else { rest[0] = *r; n = 1; }
    for (i = 0; i < n; ++i) qd_erase_rect(&rest[i]);
}
static void qd_move_rect(const Rect *r, short dh, short dv)
{
    Rect d = *r;
    BitMap self = thePort->bits;
    self.ram = 0;
    qd_offset_rect(&d, dh, dv);
    qd_copy_bits(&self, r, &d, QD_COPY);
}

/* ---- text (text.c) ---- */
static int glyph_ok(const Font *f, int ch) { return f && ch >= f->first && ch <= f->last; }
static int qd_char_width(int ch)
{
    const Font *f = thePort->txFont;
    int w;
    if (!glyph_ok(f, ch)) return 0;
    w = f->width[ch - f->first];
    if (thePort->txFace & QD_BOLD) ++w;
    return w;
}
static int qd_string_width(const uint8_t *s)
{
    int w = 0;
    if (!thePort->txFont) return 0;
    for (; *s; ++s) w += qd_char_width(*s);       /* the same as strw: advance + bold for the glyphs the font has */
    return w & 0xFFFF;
}
static void shr3(uint8_t *c, int s)
{
    if (!s) return;
    c[2] = (uint8_t)((c[2] >> s) | (c[1] << (8 - s)));
    c[1] = (uint8_t)((c[1] >> s) | (c[0] << (8 - s)));
    c[0] = (uint8_t)(c[0] >> s);
}
static void qd_draw_char(int ch)
{
    const Font *f = thePort->txFont;
    int face = thePort->txFace;
    int adv, h, a, rb, r, extra, cw, sh;
    const uint8_t *g;
    uint8_t cell[QD_MAXFONTH * 3], *c;
    BitMap bm;
    Rect src, dst;
    if (!glyph_ok(f, ch) || f->height > QD_MAXFONTH) return;
    adv = f->width[ch - f->first]; h = f->height; a = f->ascent; rb = f->rowBytes;
    g = f->bits + (unsigned)(ch - f->first) * h * rb;
    memset(&bm, 0, sizeof bm);
    if (!(face & (QD_ITALIC | QD_BOLD))) {
        bm.ram = g; bm.rowBytes = rb; cw = adv;
    } else {
        for (r = 0; r < h; ++r) {
            uint8_t t0, t1, t2;
            c = cell + r * 3;
            c[0] = g[0]; c[1] = rb > 1 ? g[1] : 0; c[2] = 0;
            g += rb;
            if ((face & QD_ITALIC) && r < a) { sh = (a - 1 - r) >> 2; shr3(c, sh); }
            if (face & QD_BOLD) {
                t0 = c[0] >> 1; t1 = (c[1] >> 1) | (c[0] << 7); t2 = (c[2] >> 1) | (c[1] << 7);
                c[0] |= t0; c[1] |= t1; c[2] |= t2;
            }
        }
        extra = ((face & QD_BOLD) ? 1 : 0) + ((face & QD_ITALIC) ? ((a - 1) >> 2) : 0);
        cw = adv + extra;
        if (cw > 24) cw = 24;
        bm.ram = cell; bm.rowBytes = 3;
    }
    qd_set_rect(&bm.bounds, 0, 0, cw, h);
    src = bm.bounds;
    qd_set_rect(&dst, thePort->pnLoc.h, thePort->pnLoc.v - a, thePort->pnLoc.h + cw, thePort->pnLoc.v - a + h);
    qd_copy_bits(&bm, &src, &dst, thePort->txMode);
    if (face & QD_UNDERLINE) {
        qd_set_rect(&dst, thePort->pnLoc.h, thePort->pnLoc.v + 1, thePort->pnLoc.h + adv + ((face & QD_BOLD) ? 1 : 0), thePort->pnLoc.v + 2);
        qd_paint_local(&dst, &qd_black, thePort->txMode);
    }
    thePort->pnLoc.h = thePort->pnLoc.h + adv + ((face & QD_BOLD) ? 1 : 0);
}
static void qd_draw_string(const uint8_t *s) { while (*s) qd_draw_char(*s++); }

/* TEXT_BOX: frame, erase, wrapped text clipped to the inside of the frame */
static void qd_text_box(const Rect *box, const uint8_t *s, int n)
{
    Rect in, saved[QD_MAXCLIP], cut[QD_MAXCLIP], t;
    int savedn = thePort->nclip, m = 0, i = 0, j, w, ch, cw;
    const Font *f = thePort->txFont;
    short ph, pv, base;
    qd_erase_rect(box);
    qd_frame_rect(box);
    ph = thePort->pnSize.h > 0 ? thePort->pnSize.h : 0;
    pv = thePort->pnSize.v > 0 ? thePort->pnSize.v : 0;
    in.left = (short)(box->left + ph); in.right = (short)(box->right - ph);
    in.top = (short)(box->top + pv); in.bottom = (short)(box->bottom - pv);
    if (in.left >= in.right || in.top >= in.bottom) return;
    if (!f || n <= 0) return;
    for (i = 0; i < savedn; i++) {
        saved[i] = thePort->clip[i];
        if (qd_sect_rect(&saved[i], &in, &t)) cut[m++] = t;
    }
    if (m == 0) return;
    for (i = 0; i < m; i++) thePort->clip[i] = cut[i];
    thePort->nclip = (uint8_t)m;
    base = (short)(in.top + f->ascent);
    i = 0;
    while ((short)(base - f->ascent) < in.bottom) {
        thePort->pnLoc.h = in.left;
        thePort->pnLoc.v = base;
        for (;;) {
            if (i >= n) { thePort->nclip = (uint8_t)savedn; for (j = 0; j < savedn; j++) thePort->clip[j] = saved[j]; return; }
            ch = s[i];
            if (ch == 13) { ++i; break; }
            if (ch == 32) { qd_draw_char(ch); ++i; continue; }
            j = i; w = 0;
            while (j < n && s[j] != 32 && s[j] != 13) { w += qd_char_width(s[j]); ++j; }
            if ((short)(thePort->pnLoc.h + w) <= in.right) {
                while (i < j) qd_draw_char(s[i++]);
            } else if (thePort->pnLoc.h != in.left) {
                break;
            } else {
                for (;;) {
                    if (i >= j) break;
                    cw = qd_char_width(s[i]);
                    if ((short)(thePort->pnLoc.h + cw) > in.right && thePort->pnLoc.h != in.left) break;
                    qd_draw_char(s[i++]);
                }
                break;
            }
        }
        base = (short)(base + f->height);
    }
    thePort->nclip = (uint8_t)savedn;
    for (i = 0; i < savedn; i++) thePort->clip[i] = saved[i];
}

/* ---- font info (level 2) ---- */
static void qd_font_info(uint8_t out[4])
{
    const Font *f = thePort->txFont;
    int i, n;
    out[0] = out[1] = out[2] = out[3] = 0;
    if (!f) return;
    out[0] = f->ascent;
    out[1] = (uint8_t)(f->height - f->ascent);
    n = f->last - f->first + 1;
    for (i = 0; i < n; i++) if (f->width[i] > out[2]) out[2] = f->width[i];
}

/* ---- polygons and arcs (level 2) ----
 * Polygon fill: the even-odd rule on pixel centres.  On the row y the edge a -> b (a.y < b.y after ordering, a.y <= y < b.y)
 * crosses at x = a.x + ceil(((2t + 1) dx - dy) / (2 dy)) with t = y - a.y.  The crossings (32 at most, in edge order) are
 * sorted and the spans between the pairs are painted.  At most QD_PMAX points are kept. */
#define QD_PMAX 125
static long long ceil_div(long long a, long long b) { return a >= 0 ? (a + b - 1) / b : -((-a) / b); }
static void poly_rows(const Point *v, int n, const Pattern *pat, int mode)
{
    int e, y, y0, y1, k, nc;
    long long xs[32];
    short ymin, ymax;
    const BitMap *bm = &thePort->bits;
    if (n > QD_PMAX) n = QD_PMAX;
    if (n < 1) return;
    ymin = ymax = v[0].v;
    for (e = 1; e < n; e++) { if (v[e].v < ymin) ymin = v[e].v; if (v[e].v > ymax) ymax = v[e].v; }
    y0 = ymin > bm->bounds.top ? ymin : bm->bounds.top;
    y1 = ymax < bm->bounds.bottom ? ymax : bm->bounds.bottom;
    for (y = y0; y < y1; y++) {
        nc = 0;
        for (e = 0; e < n; e++) {
            Point a = v[e], b = v[(e + 1) % n], t;
            long long dx, dy, x;
            if (a.v == b.v) continue;
            if (a.v > b.v) { t = a; a = b; b = t; }
            if (y < a.v || y >= b.v) continue;
            dx = b.h - a.h; dy = b.v - a.v;
            x = a.h + ceil_div((2LL * (y - a.v) + 1) * dx - dy, 2 * dy);
            if (nc < 32) {
                int j = nc++;
                while (j > 0 && xs[j - 1] > x) { xs[j] = xs[j - 1]; j--; }
                xs[j] = x;
            }
        }
        for (k = 0; k + 1 < nc; k += 2)
            if (xs[k] < xs[k + 1]) {
                Rect r;
                qd_set_rect(&r, (short)xs[k], y, (short)xs[k + 1], y + 1);
                qd_paint_local(&r, pat, mode);
            }
    }
}
/* op: 0 frame 1 paint 2 erase 3 invert 4 fill */
static void qd_poly(int op, const Point *v, int n, const Pattern *fill)
{
    int i;
    if (n > QD_PMAX) n = QD_PMAX;
    switch (op) {
    case 0:
        for (i = 0; i + 1 < n; i++) draw_line(v[i].h, v[i].v, v[i + 1].h, v[i + 1].v);
        break;
    case 1: if (thePort->pnSize.h > 0 && thePort->pnSize.v > 0) poly_rows(v, n, &thePort->pnPat, thePort->pnMode); break;
    case 2: poly_rows(v, n, &thePort->bkPat, QD_COPY); break;
    case 3: poly_rows(v, n, &qd_black, QD_XOR); break;
    default: poly_rows(v, n, fill, QD_COPY); break;
    }
}
static const short arc_sin[91] = {0,286,572,857,1143,1428,1713,1997,2280,2563,2845,3126,3406,3686,3964,4240,4516,4790,5063,5334,5604,5872,6138,6402,6664,6924,7182,7438,7692,7943,8192,8438,8682,8923,9162,9397,9630,9860,10087,10311,10531,10749,10963,11174,11381,11585,11786,11982,12176,12365,12551,12733,12911,13085,13255,13421,13583,13741,13894,14044,14189,14330,14466,14598,14726,14849,14968,15082,15191,15296,15396,15491,15582,15668,15749,15826,15897,15964,16026,16083,16135,16182,16225,16262,16294,16322,16344,16362,16374,16382,16384};
/* the point of the ellipse of the rectangle at an angle (0 = up, clockwise), as the pen position / polygon vertex */
static short arc_cv(int factor, int size, int origin) { return (short)(origin + (int)(((unsigned)size * (unsigned)factor + 16384u) >> 15)); }
static void arc_factors(int ang, int *fa, int *fb)
{
    int q = ang / 90, b = ang % 90, t1 = arc_sin[b], t2 = arc_sin[90 - b];
    switch (q) {
    case 0: *fa = 16384 + t1; *fb = 16384 - t2; break;
    case 1: *fa = 16384 + t2; *fb = 16384 + t1; break;
    case 2: *fa = 16384 - t1; *fb = 16384 + t2; break;
    default: *fa = 16384 - t2; *fb = 16384 - t1; break;
    }
}
static void qd_arc(int op, const Rect *r, short start, short arc, const Pattern *fill)
{
    Point v[QD_PMAX + 4];
    int n = 0, w = r->right - r->left, h = r->bottom - r->top, a, a0, ang, rem, fa, fb;
    short s = start;
    if (w < 1 || h < 1 || arc == 0) return;
    a = arc;
    if (a < 0) { s = (short)(s + a); a = -a; }
    if (a > 360) a = 360;
    a0 = ((s % 360) + 360) % 360;
    if (a == 360 && op < 4 && w < 256 && h < 256) { qd_oval(op, r); return; }
    if (op == 0) {
        w -= thePort->pnSize.h; h -= thePort->pnSize.v;
        if (w < 0) w = 0;
        if (h < 0) h = 0;
    } else if (a < 360) {
        v[n].h = arc_cv(16384, w, r->left); v[n].v = arc_cv(16384, h, r->top); n++;
    }
    ang = a0; rem = a;
    for (;;) {
        int step;
        arc_factors(ang, &fa, &fb);
        v[n].h = arc_cv(fa, w, r->left); v[n].v = arc_cv(fb, h, r->top); n++;
        if (!rem) break;
        step = rem < 6 ? rem : 6;
        ang += step; if (ang >= 360) ang -= 360;
        rem -= step;
    }
    qd_poly(op, v, n, fill);
}


/* ---- CopyMask (level 2) ----
 * Where the mask is black (1) the pixel of the source replaces the pixel of the port.  The size is dstRect's, srcRect and maskRect give
 * the top left; a pixel is touched only when it is inside the clip and the bitmap of the port and exists in both the source and the mask.
 * Both bitmaps are in the VRAM; a width of more than 16384 pixels is not drawn. */
static int bm_pixel(const BitMap *b, int x, int y)
{
    int px = x - b->bounds.left, py = y - b->bounds.top;
    return (RV[(b->vram + (unsigned long)py * b->rowBytes + (px >> 3)) & (RV_SIZE - 1)] >> (7 - (px & 7))) & 1;
}
static int in_bounds(const BitMap *b, int x, int y) { return x >= b->bounds.left && x < b->bounds.right && y >= b->bounds.top && y < b->bounds.bottom; }
static void qd_copy_mask(const BitMap *src, const BitMap *msk, const Rect *sr, const Rect *mr, const Rect *dr)
{
    BitMap *db = &thePort->bits;
    int x, y, i, c;
    if (dr->right - dr->left > 16384) return;
    for (y = dr->top; y < dr->bottom; y++)
        for (x = dr->left; x < dr->right; x++) {
            int sx = sr->left + (x - dr->left), sy = sr->top + (y - dr->top), mx = mr->left + (x - dr->left), my = mr->top + (y - dr->top);
            int px, py;
            unsigned long a;
            if (!in_bounds(db, x, y) || !in_bounds(src, sx, sy) || !in_bounds(msk, mx, my)) continue;
            for (c = i = 0; i < thePort->nclip; i++) if (qd_pt_in_rect(x, y, &thePort->clip[i])) c = 1;
            if (!c || !bm_pixel(msk, mx, my)) continue;
            px = x - db->bounds.left; py = y - db->bounds.top;
            a = (db->vram + (unsigned long)py * db->rowBytes + (px >> 3)) & (RV_SIZE - 1);
            if (bm_pixel(src, sx, sy)) RV[a] |= 0x80 >> (px & 7); else RV[a] &= ~(0x80 >> (px & 7));
        }
}

#endif
