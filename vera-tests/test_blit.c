/* test_blit.c - VEBRA (VERA blit-0.1 bitstream) test: the blitter, the power-on desktop, the
 * discovery frames and the interrupt, seen from the Atari.
 *
 * Standalone binary: does NOT require VERA.SYS.  Output goes through the standard Atari E:
 * handler.  Run it in atari800 started with -vebra (see Documentation/EMULATOR-TESTS.*.md), or on
 * a board with the blit-0.1 bitstream.  It needs the card right after the power-on (it checks
 * the desktop and the registers the desktop leaves), so start it from a cold start.
 *
 * Every blit is checked against a result worked out by hand (or by a pixel loop in C below), read
 * back through the VERA data port.  At the end it draws a small desktop scene (a window, a pattern,
 * lines, icons) with the blitter, to look at in the VEBRA window, and then moves the window, with
 * its content, bouncing off the edges of the screen until a key is pressed.
 *
 * Build: see Makefile (TESTBLIT.COM).
 */

#include <stdio.h>
#include <conio.h>
#include <string.h>
#include <atari.h>
#include "vera_detect.h"
#include "vera_irq.h"

#define V_ADDR_L (*(volatile unsigned char *)0xD100)
#define V_ADDR_M (*(volatile unsigned char *)0xD101)
#define V_ADDR_H (*(volatile unsigned char *)0xD102)
#define V_DATA0  (*(volatile unsigned char *)0xD103)
#define V_CTRL   (*(volatile unsigned char *)0xD105)
#define V_IEN    (*(volatile unsigned char *)0xD106)
#define V_ISR    (*(volatile unsigned char *)0xD107)
#define V_SCAN   (*(volatile unsigned char *)0xD108)
#define V_DC0    (*(volatile unsigned char *)0xD109)
#define V_DC1    (*(volatile unsigned char *)0xD10A)
#define V_DC2    (*(volatile unsigned char *)0xD10B)
#define V_DC3    (*(volatile unsigned char *)0xD10C)
#define V_L0CFG  (*(volatile unsigned char *)0xD10D)
#define V_L0TILE (*(volatile unsigned char *)0xD10F)
#define V_L0HSCH (*(volatile unsigned char *)0xD111)
#define BLT_INDEX (*(volatile unsigned char *)0xD11B)
#define BLT_DATA  (*(volatile unsigned char *)0xD11C)
#define BLT_CTRL  (*(volatile unsigned char *)0xD11D)

#define GO     0x01
#define ABORT  0x02
#define LISTGO 0x04
#define BUSY   0x80

#define INC0   0x00
#define INC1   0x10
#define INC80  0xC0

static unsigned char g_pass, g_fail, g_lines;
static const char *g_section = "";

static void section(const char *name)
{
    g_section = name;
    printf("%s ", name);
}

static void check(const char *name, unsigned char ok, unsigned int got, unsigned int exp)
{
    if (ok) {
        g_pass++;
        return;
    }
    if (g_lines >= 20) {
        printf("-- press a key --\n");
        cgetc();
        g_lines = 0;
    }
    printf("FAIL %s %s\n     got %u exp %u\n", g_section, name, got, exp);
    g_lines += 2;
    g_fail++;
}

/* ---- VRAM through ADDR0 / DATA0 ---- */
static void vset(unsigned long a, unsigned char inc)
{
    V_CTRL = 0;
    V_ADDR_L = (unsigned char)a;
    V_ADDR_M = (unsigned char)(a >> 8);
    V_ADDR_H = (unsigned char)(((a >> 16) & 1) | inc);
}

static unsigned char vpeek(unsigned long a)
{
    vset(a, INC0);
    return V_DATA0;
}

static void vpoke(unsigned long a, unsigned char v)
{
    vset(a, INC0);
    V_DATA0 = v;
}

static void vfill(unsigned long a, unsigned int n, unsigned char v)
{
    vset(a, INC1);
    while (n--) V_DATA0 = v;
}

/* ---- the blitter ---- */
static unsigned int busy_wait(void)
{
    unsigned int n = 0;
    while (BLT_CTRL & BUSY)
        if (++n == 0) return 0;         /* never ends */
    return n ? n : 1;
}

static void breg(unsigned char idx, unsigned char v)
{
    BLT_INDEX = idx;
    BLT_DATA = v;
}

/* registers 00-12 in order (the index steps by itself), then GO */
static void rect(unsigned long dst, unsigned char dbit, unsigned long src, unsigned char sbit,
                 int dpitch, int spitch, unsigned int w, unsigned int h,
                 unsigned char rop, unsigned char mode, unsigned char k)
{
    busy_wait();
    BLT_INDEX = 0;
    BLT_DATA = (unsigned char)dst; BLT_DATA = (unsigned char)(dst >> 8); BLT_DATA = (unsigned char)(dst >> 16);
    BLT_DATA = dbit;
    BLT_DATA = (unsigned char)src; BLT_DATA = (unsigned char)(src >> 8); BLT_DATA = (unsigned char)(src >> 16);
    BLT_DATA = sbit;
    BLT_DATA = (unsigned char)dpitch; BLT_DATA = (unsigned char)((unsigned int)dpitch >> 8);
    BLT_DATA = (unsigned char)spitch; BLT_DATA = (unsigned char)((unsigned int)spitch >> 8);
    BLT_DATA = (unsigned char)(w - 1); BLT_DATA = (unsigned char)((w - 1) >> 8);
    BLT_DATA = (unsigned char)(h - 1); BLT_DATA = (unsigned char)((h - 1) >> 8);
    BLT_DATA = rop;
    BLT_DATA = mode;
    BLT_DATA = k;
    BLT_CTRL = GO;
}

static void rect_wait(void) { busy_wait(); }

/* a line: L steps of the major axis, M of the minor one */
static void line(unsigned long dst, unsigned char dbit, int dpitch, unsigned int L, unsigned int M,
                 unsigned char mode, unsigned char rop, unsigned char k)
{
    busy_wait();
    BLT_INDEX = 0;
    BLT_DATA = (unsigned char)dst; BLT_DATA = (unsigned char)(dst >> 8); BLT_DATA = (unsigned char)(dst >> 16);
    BLT_DATA = dbit;
    BLT_INDEX = 8;
    BLT_DATA = (unsigned char)dpitch; BLT_DATA = (unsigned char)((unsigned int)dpitch >> 8);
    BLT_DATA = (unsigned char)M; BLT_DATA = (unsigned char)(M >> 8);                /* SPITCH = M */
    BLT_DATA = 0; BLT_DATA = 0;                                                      /* WM1 = 0 */
    BLT_DATA = (unsigned char)L; BLT_DATA = (unsigned char)(L >> 8);                /* HM1 = L */
    BLT_DATA = rop;
    BLT_DATA = mode;
    BLT_DATA = k;
    BLT_CTRL = GO;
}

static unsigned char blt_read(unsigned char idx)
{
    BLT_INDEX = idx;
    return BLT_DATA;
}

/* the pixel (x, y) of the 640x480 screen is bit 7 - (x & 7) of byte y * 80 + (x >> 3) */
static void pixel_set(unsigned x, unsigned y, unsigned char on)
{
    unsigned long a = (unsigned long)y * 80u + (x >> 3);
    unsigned char m = 0x80 >> (x & 7), v = vpeek(a);
    vpoke(a, on ? (v | m) : (v & (unsigned char)~m));
}

static void clear_area(unsigned long a, unsigned int n) { vfill(a, n, 0); }

/* ---- the tests ---- */

static void t_discovery(const vera_ident_t *id_in)
{
    vera_ident_t id;
    unsigned char f[4];

    id = *id_in;
    section("[1] discovery");
    check("family BLIT", id.family == VERA_FAMILY_BLIT, id.family, VERA_FAMILY_BLIT);
    check("major 0", id.major == 0, id.major, 0);
    check("minor 1", id.minor == 1, id.minor, 1);
    check("build 2", id.build == 2, id.build, 2);
    check("iface 1", id.iface == 1, id.iface, 1);
    check("caps $7F", id.caps == 0x7F, id.caps, 0x7F);
    check("nregs 23", id.nregs == 23, id.nregs, 23);
    vera_dc_frame(3, f);
    check("DCSEL 3 reads 'V'", f[0] == 'V' && f[1] == 0 && f[2] == 1 && f[3] == 2, f[0], 'V');
    V_CTRL = 2 << 1;
    check("DCSEL 2: FX_CTRL reads 0", V_DC0 == 0, V_DC0, 0);
    check("DCSEL 2: $D10A reads 0 (major)", V_DC1 == 0, V_DC1, 0);
    check("DCSEL 2: $D10C reads 2 (build)", V_DC3 == 2, V_DC3, 2);
    V_DC0 = 0xFF;                                   /* of the FX only three bits exist */
    check("FX_CTRL keeps 3 bits", V_DC0 == 0x8C, V_DC0, 0x8C);
    V_DC0 = 0;
    V_CTRL = 0;
}

static void t_desktop(void)
{
    unsigned char r;
    unsigned int i, bad = 0;

    section("[2] desktop");
    check("not BUSY", (BLT_CTRL & BUSY) == 0, BLT_CTRL, 0);
    check("DC_VIDEO = $11", V_DC0 == 0x11, V_DC0, 0x11);
    check("L0_CONFIG = $04 (bitmap 1 bpp)", V_L0CFG == 0x04, V_L0CFG, 0x04);
    check("L0_TILEBASE = $01 (640 wide)", V_L0TILE == 0x01, V_L0TILE, 0x01);
    V_CTRL = 1 << 1;
    check("HSTOP = 160 (640)", V_DC1 == 160, V_DC1, 160);
    check("VSTOP = 240 (480)", V_DC3 == 240, V_DC3, 240);
    V_CTRL = 0;
    vset(0, INC80);                                 /* down a column of bytes: $AA, $55, $AA... */
    for (i = 0; i < 480; i++) {
        r = V_DATA0;
        if (r != ((i & 1) ? 0x55 : 0xAA)) bad++;
    }
    check("480 rows of the checkerboard", bad == 0, bad, 0);
    vset(79, INC80);
    bad = 0;
    for (i = 0; i < 480; i++)
        if (V_DATA0 != ((i & 1) ? 0x55 : 0xAA)) bad++;
    check("last column too", bad == 0, bad, 0);
    /* the registers the desktop leaves */
    check("DST = 80", blt_read(0) == 0x50 && blt_read(1) == 0 && blt_read(2) == 0, blt_read(0), 0x50);
    check("DPITCH = 160", blt_read(8) == 160 && blt_read(9) == 0, blt_read(8), 160);
    check("WM1 = 639", blt_read(12) == 0x7F && blt_read(13) == 2, blt_read(12), 0x7F);
    check("HM1 = 239", blt_read(14) == 0xEF && blt_read(15) == 0, blt_read(14), 0xEF);
    check("ROP = C, K = $55", blt_read(16) == 0x0C && blt_read(18) == 0x55, blt_read(16), 0x0C);
    BLT_INDEX = 0x10;
    r = BLT_DATA; r = BLT_DATA;
    check("index steps on read: $12", BLT_INDEX == 0x12, BLT_INDEX, 0x12);
}

static void t_window(void)
{
    unsigned char i, ok;

    section("[3] window");
    breg(3, 0xFF);   check("DBIT keeps 3 bits", blt_read(3) == 7, blt_read(3), 7);
    breg(0x0D, 0xFF); check("WM1 high keeps 4 bits", blt_read(0x0D) == 0x0F, blt_read(0x0D), 0x0F);
    breg(0x10, 0xFF); check("ROP keeps 4 bits", blt_read(0x10) == 0x0F, blt_read(0x10), 0x0F);
    breg(0x11, 0xFF); check("MODE keeps 5 bits", blt_read(0x11) == 0x1F, blt_read(0x11), 0x1F);
    breg(0x13, 0xFF); check("PAT_L keeps bits 7:3", blt_read(0x13) == 0xF8, blt_read(0x13), 0xF8);
    breg(0x16, 0xFF); check("PHASE keeps 3 bits", blt_read(0x16) == 7, blt_read(0x16), 7);
    breg(0x17, 0x55); check("index 23 reads 0", blt_read(0x17) == 0, blt_read(0x17), 0);
    breg(0x3F, 0x55); check("index 63 reads 0", blt_read(0x3F) == 0, blt_read(0x3F), 0);
    BLT_INDEX = 0x3F; BLT_DATA = 0;
    check("index wraps at 64", BLT_INDEX == 0, BLT_INDEX, 0);
    BLT_INDEX = 0x40 | 5;
    check("index is 6 bits", BLT_INDEX == 5, BLT_INDEX, 5);
    BLT_INDEX = 0;
    for (i = 0; i < 23; i++) BLT_DATA = i + 1;
    ok = 1;
    BLT_INDEX = 0;
    for (i = 0; i < 23; i++) {
        unsigned char v = BLT_DATA, want = i + 1;
        if (i == 2 || i == 6 || i == 21) want &= 1;
        else if (i == 3 || i == 7 || i == 22) want &= 7;
        else if (i == 13 || i == 15 || i == 16) want &= 15;
        else if (i == 17) want &= 31;
        else if (i == 19) want &= 0xF8;
        if (v != want) ok = 0;
    }
    check("23 registers read back", ok, i, 0);
    breg(0x10, 0x0C);
    breg(0x11, 0x00);
}

static void t_fill(void)
{
    section("[4] fill");
    clear_area(0x2000, 400);
    rect(0x2000, 3, 0, 0, 80, 0, 20, 2, 0x0C, 0, 0xFF);
    rect_wait();
    check("row 0 byte 0", vpeek(0x2000) == 0x1F, vpeek(0x2000), 0x1F);
    check("row 0 byte 1", vpeek(0x2001) == 0xFF, vpeek(0x2001), 0xFF);
    check("row 0 byte 2", vpeek(0x2002) == 0xFE, vpeek(0x2002), 0xFE);
    check("row 0 byte 3 untouched", vpeek(0x2003) == 0x00, vpeek(0x2003), 0);
    check("row 1 byte 0", vpeek(0x2050) == 0x1F, vpeek(0x2050), 0x1F);
    check("row 2 untouched", vpeek(0x20A0) == 0x00, vpeek(0x20A0), 0);

    rect(0x2000, 3, 0, 0, 80, 0, 20, 2, 0x06, 0, 0xFF);      /* XOR: back to 0 */
    rect_wait();
    check("XOR restores", vpeek(0x2000) == 0 && vpeek(0x2001) == 0 && vpeek(0x2002) == 0, vpeek(0x2001), 0);

    vfill(0x2100, 16, 0xF0);
    rect(0x2100, 0, 0, 0, 8, 0, 16, 1, 0x02, 0, 0x3C);       /* dst AND NOT src */
    rect_wait();
    check("ROP 2", vpeek(0x2100) == 0xC0 && vpeek(0x2101) == 0xC0, vpeek(0x2100), 0xC0);

    /* a constant is aligned to the screen bytes, not to the rectangle */
    clear_area(0x2200, 4);
    rect(0x2200, 4, 0, 0, 80, 0, 4, 1, 0x0C, 0, 0xA5);
    rect_wait();
    check("K aligned to the screen", vpeek(0x2200) == 0x05, vpeek(0x2200), 0x05);
}

static void t_pattern(void)
{
    unsigned char i, ok = 1;

    section("[5] pattern");
    vset(0x3000, INC1);
    for (i = 0; i < 8; i++) V_DATA0 = 1 << i;
    clear_area(0x2300, 8 * 80);
    busy_wait();
    breg(0x13, 0x00); breg(0x14, 0x30); breg(0x15, 0x00);    /* PAT = $3000 */
    breg(0x16, 0);                                           /* PHASE */
    rect(0x2300, 0, 0, 0, 80, 0, 16, 8, 0x0C, 1, 0);         /* MODE 1 = pattern */
    rect_wait();
    for (i = 0; i < 8; i++)
        if (vpeek(0x2300 + (unsigned long)i * 80) != (1 << i) || vpeek(0x2301 + (unsigned long)i * 80) != (1 << i)) ok = 0;
    check("8 rows of the pattern", ok, 0, 1);
    breg(0x16, 3);                                  /* the first row uses pattern row 3 */
    BLT_CTRL = GO;
    rect_wait();
    check("PHASE 3", vpeek(0x2300) == 8 && vpeek(0x2300 + 80) == 16, vpeek(0x2300), 8);
    breg(0x16, 0);
    breg(0x11, 0);
}

static void t_copy(void)
{
    unsigned char i, ok;

    section("[6] copy");
    vset(0x2400, INC1); V_DATA0 = 0xA5; V_DATA0 = 0x5A; V_DATA0 = 0xFF;
    clear_area(0x2480, 8);
    rect(0x2480, 3, 0x2400, 0, 80, 80, 16, 1, 0x0C, 2, 0);   /* 16 pixels, shifted by 3 */
    rect_wait();
    check("shifted copy byte 0", vpeek(0x2480) == 0x14, vpeek(0x2480), 0x14);
    check("shifted copy byte 1", vpeek(0x2481) == 0xAB, vpeek(0x2481), 0xAB);
    check("shifted copy byte 2", vpeek(0x2482) == 0x40, vpeek(0x2482), 0x40);

    /* scroll up: the destination is before the source, forward */
    for (i = 0; i < 6; i++) vfill(0x2500 + (unsigned long)i * 80, 8, i + 1);
    rect(0x2500, 0, 0x2500 + 80, 0, 80, 80, 64, 5, 0x0C, 2, 0);
    rect_wait();
    ok = 1;
    for (i = 0; i < 5; i++) if (vpeek(0x2500 + (unsigned long)i * 80 + 3) != i + 2) ok = 0;
    check("scroll up (forward)", ok, 0, 1);

    /* scroll down: the destination is after the source: REVX, the last row, negative pitches */
    for (i = 0; i < 6; i++) vfill(0x2700 + (unsigned long)i * 80, 8, i + 1);
    rect(0x2700 + 5 * 80, 0, 0x2700 + 4 * 80, 0, -80, -80, 64, 5, 0x0C, 2 | 4, 0);
    rect_wait();
    ok = 1;
    check("scroll down row 0", vpeek(0x2700 + 3) == 1, vpeek(0x2700 + 3), 1);
    for (i = 1; i < 6; i++) if (vpeek(0x2700 + (unsigned long)i * 80 + 3) != i) ok = 0;
    check("scroll down (REVX)", ok, 0, 1);

    /* a copy with ROP: OR */
    clear_area(0x2900, 4); vfill(0x2910, 2, 0x0F);
    vpoke(0x2900, 0xC0);
    rect(0x2900, 0, 0x2910, 0, 80, 80, 8, 1, 0x0E, 2, 0);
    rect_wait();
    check("ROP E (OR)", vpeek(0x2900) == 0xCF, vpeek(0x2900), 0xCF);
}

static void t_line(void)
{
    unsigned char i, ok = 1;

    section("[7] line");
    clear_area(0x2A00, 16);
    line(0x2A00, 0, 80, 15, 0, 0x08, 0x0C, 0xFF);            /* horizontal, 16 pixels */
    rect_wait();
    check("horizontal line", vpeek(0x2A00) == 0xFF && vpeek(0x2A01) == 0xFF && vpeek(0x2A02) == 0, vpeek(0x2A00), 0xFF);

    clear_area(0x2B00, 8 * 80);
    line(0x2B00, 0, 80, 7, 7, 0x08, 0x0C, 0xFF);             /* 45 degrees */
    rect_wait();
    for (i = 0; i < 8; i++)
        if (vpeek(0x2B00 + (unsigned long)i * 80) != (0x80 >> i)) ok = 0;
    check("45 degree line", ok, 0, 1);

    clear_area(0x2D00, 8 * 80);
    line(0x2D00 + 7 * 80, 7, -80, 7, 7, 0x08 | 4, 0x0C, 0xFF);   /* up and to the left (REVX) */
    rect_wait();
    ok = 1;
    for (i = 0; i < 8; i++)
        if (vpeek(0x2D00 + (unsigned long)(7 - i) * 80) != (1 << i)) ok = 0;
    check("line up-left", ok, 0, 1);

    clear_area(0x3100, 6 * 80);
    line(0x3100, 0, 80, 4, 0, 0x08 | 0x10, 0x0C, 0xFF);      /* vertical: y major */
    rect_wait();
    ok = 1;
    for (i = 0; i < 5; i++) if (vpeek(0x3100 + (unsigned long)i * 80) != 0x80) ok = 0;
    check("vertical line", ok && vpeek(0x3100 + 5 * 80) == 0, ok, 1);

    /* a shallow slope: 16 pixels in x, 4 in y */
    clear_area(0x3300, 5 * 80);
    line(0x3300, 0, 80, 15, 4, 0x08, 0x0C, 0xFF);
    rect_wait();
    {
        unsigned int cnt = 0, y;
        for (y = 0; y < 5; y++) {
            unsigned char a = vpeek(0x3300 + (unsigned long)y * 80), b = vpeek(0x3301 + (unsigned long)y * 80);
            for (i = 0; i < 8; i++) { cnt += (a >> i) & 1; cnt += (b >> i) & 1; }
        }
        check("slope: 16 pixels set", cnt == 16, cnt, 16);
        check("slope: first and last", (vpeek(0x3300) & 0x80) && (vpeek(0x3300 + 4 * 80 + 1) & 0x01), vpeek(0x3300), 0x80);
    }
}

static void t_list(void)
{
    static const unsigned char list[] = {
        0x03,0x00,0,0,  0x0C,0x00,0,0,  0x0D,0x00,0,0,  0x00,0x00,0,0,  0x01,0x40,0,0,  0x02,0x00,0,0,
        0x08,0x50,0,0,  0x09,0x00,0,0,  0x0E,0x07,0,0,  0x0F,0x00,0,0,  0x0A,0x07,0,0,  0x0B,0x00,0,0,
        0x10,0x00,0,0,  0xD1,0x08,0,0
    };
    unsigned char i, ok = 1;
    static const unsigned char want[8] = { 0x2A, 0x15, 0x8A, 0x45, 0xA2, 0x51, 0xA8, 0x54 };

    section("[8] list");
    busy_wait();
    V_ISR = 0x0F;
    vset(0x9800, INC1);
    for (i = 0; i < sizeof list; i++) V_DATA0 = list[i];
    BLT_INDEX = 0; BLT_DATA = 0x00; BLT_DATA = 0x98; BLT_DATA = 0x00;      /* DST = the list */
    BLT_CTRL = LISTGO;
    check("list ends", busy_wait() != 0, 0, 1);
    for (i = 0; i < 8; i++)
        if (vpeek(0x4000 + (unsigned long)i * 80) != want[i]) ok = 0;
    check("the 45 degree line of the list", ok, vpeek(0x4000), 0x2A);
    check("the pixel below is untouched", vpeek(0x4000 + 8 * 80) == 0xAA, vpeek(0x4000 + 8 * 80), 0xAA);
    check("the list raises the interrupt", (V_ISR & 8) != 0, V_ISR, 8);
    check("index left at the last entry", BLT_INDEX == 0x11, BLT_INDEX, 0x11);
    check("registers hold what the list wrote", blt_read(0x0E) == 7 && blt_read(0x11) == 0x08, blt_read(0x0E), 7);
    V_ISR = 0x08;
}

static void t_busy(void)
{
    unsigned int n = 0, lines = 0, last;

    section("[9] busy");
    V_ISR = 0x0F;
    rect(0, 0, 0, 0, 80, 0, 640, 480, 0x06, 0, 0xFF);        /* invert the whole screen: ~9.3 ms */
    check("BUSY right after GO", (BLT_CTRL & BUSY) != 0, BLT_CTRL, BUSY);
    BLT_INDEX = 0x12;                                         /* the index is locked while BUSY */
    check("index write ignored while BUSY", BLT_INDEX == 0x13, BLT_INDEX, 0x13);
    BLT_DATA = 0x77;                                          /* ignored too */
    check("registers readable while BUSY", BLT_INDEX == 0x13, BLT_INDEX, 0x13);
    check("ISR bit 3 clear while working", (V_ISR & 8) == 0, V_ISR, 0);
    last = V_SCAN;
    while (BLT_CTRL & BUSY) {                                 /* raster lines while BUSY: 31250 lines/s */
        unsigned char s = V_SCAN;
        if (s != (unsigned char)last) { lines += (unsigned char)(s - last); last = s; }
        if (++n == 0) break;
    }
    check("K unchanged by the write while BUSY", blt_read(0x12) == 0xFF, blt_read(0x12), 0xFF);
    check("XOR screen takes ~290 raster lines", lines >= 230 && lines <= 400, lines, 290);
    check("done: ISR bit 3 (IEN is 0)", (V_ISR & 8) != 0, V_ISR, 8);
    V_ISR = 0x08;
    check("ISR bit 3 clears by writing 1", (V_ISR & 8) == 0, V_ISR, 0);

    rect(0, 0, 0, 0, 80, 0, 640, 480, 0x06, 0, 0xFF);        /* put the desktop back */
    rect_wait();
    check("desktop is back", vpeek(0) == 0xAA && vpeek(80) == 0x55 && vpeek(0x95FF) == 0x55, vpeek(0), 0xAA);
    V_ISR = 0x08;

    /* ABORT */
    rect(0, 0, 0, 0, 80, 0, 640, 480, 0x06, 0, 0xFF);
    BLT_CTRL = ABORT;
    check("ABORT clears BUSY at once", (BLT_CTRL & BUSY) == 0, BLT_CTRL, 0);
    check("ABORT raises no interrupt", (V_ISR & 8) == 0, V_ISR, 0);
    rect(0, 0, 0, 0, 160, 0, 640, 240, 0x0C, 0, 0xAA);        /* the desktop again, whatever the abort left */
    rect_wait();
    rect(80, 0, 0, 0, 160, 0, 640, 240, 0x0C, 0, 0x55);
    rect_wait();
    V_ISR = 0x08;
}

/* The interrupt: the bit 3 of IEN / ISR is the BLIT ("AFLOW" of the stock VERA).  The hook of
 * vera_irq.s treats it as a source that cannot be acknowledged by the hook: it records it and
 * masks it in IEN; the program clears ISR bit 3 itself (write 1) and enables it again. */
static void t_irq(void)
{
    unsigned char before;
    unsigned int n;

    section("[10] irq");
    vera_irq_install();
    vera_irq_take();
    V_ISR = 0x0F;
    before = vera_irq_count[3];
    vera_irq_enable(VERA_IRQ_AFLOW);
    check("IEN bit 3 reads back", (V_IEN & 0x08) == 0x08, V_IEN, 8);
    check("no interrupt while idle", vera_irq_count[3] == before, vera_irq_count[3], before);

    rect(0x2000, 0, 0, 0, 80, 0, 8, 1, 0x0C, 0, 0);
    rect_wait();
    for (n = 0; n < 2000 && vera_irq_count[3] == before; n++)
        ;
    check("blit done: one interrupt", (unsigned char)(vera_irq_count[3] - before) == 1,
          (unsigned char)(vera_irq_count[3] - before), 1);
    check("flag recorded", (vera_irq_take() & VERA_IRQ_AFLOW) != 0, 0, 8);
    check("the hook masked IEN bit 3", (V_IEN & 0x08) == 0, V_IEN, 0);
    check("ISR bit 3 still set", (V_ISR & 8) != 0, V_ISR, 8);
    V_ISR = 0x08;
    check("ISR bit 3 cleared by writing 1", (V_ISR & 8) == 0, V_ISR, 0);

    /* ABORT is not a completion: no interrupt */
    before = vera_irq_count[3];
    vera_irq_enable(VERA_IRQ_AFLOW);
    rect(0, 0, 0, 0, 80, 0, 640, 480, 0x06, 0, 0xFF);
    BLT_CTRL = ABORT;
    for (n = 0; n < 2000; n++)
        ;
    check("ABORT: no interrupt", vera_irq_count[3] == before && (V_ISR & 8) == 0, vera_irq_count[3], before);
    rect(0, 0, 0, 0, 160, 0, 640, 240, 0x0C, 0, 0xAA);        /* the desktop again, whatever the abort left */
    rect_wait();
    rect(80, 0, 0, 0, 160, 0, 640, 240, 0x0C, 0, 0x55);
    rect_wait();
    for (n = 0; n < 2000; n++)
        ;
    V_ISR = 0x08;
    vera_irq_disable(VERA_IRQ_AFLOW);
    vera_irq_remove();
}

/* The scene, drawn with the blitter once the checks are done: a System 6 style window
 * on the gray desktop, 400x302 pixels at (48, 40): drop shadow, frame, a title bar with the
 * 8x8 pattern and a close box, a row of icons, a fan of lines of every slope, two lines
 * going up, and an inverted selection across them.  Everything stays inside the window and
 * the screen.  The pattern and the icon live in VRAM above the picture ($9800, $A000).
 * Black = 0 bits: a constant 0 with ROP C, ink of the icons cleared with ROP 2 (D & ~S). */
#define PAT_ADDR   0x9800UL
#define ICON_ADDR  0xA000UL

static void fillrect(unsigned long dst, unsigned char dbit, unsigned int w, unsigned int h,
                     unsigned char rop, unsigned char k)
{
    rect(dst, dbit, 0, 0, 80, 0, w, h, rop, 0, k);
    rect_wait();
}

static void scene(void)
{
    static const unsigned char icon[8] = { 0x3C, 0x42, 0xA5, 0x81, 0xA5, 0x99, 0x42, 0x3C };
    unsigned int i;

    vset(PAT_ADDR, INC1);                                      /* 50% pattern: 8 rows of one byte */
    for (i = 0; i < 8; i++) V_DATA0 = (i & 1) ? 0x55 : 0xAA;
    vset(ICON_ADDR, INC1);                                     /* the icon: 8 rows of one byte */
    for (i = 0; i < 8; i++) V_DATA0 = icon[i];

    fillrect(80UL * 46 + 6, 6, 400, 302, 0x0C, 0x00);          /* shadow, 6 pixels down and right */
    fillrect(80UL * 40 + 6, 0, 400, 302, 0x0C, 0xFF);          /* the window: white */
    fillrect(80UL * 40 + 6, 0, 400, 2, 0x0C, 0x00);            /* frame: top, bottom, left, right */
    fillrect(80UL * 340 + 6, 0, 400, 2, 0x0C, 0x00);
    fillrect(80UL * 40 + 6, 0, 2, 302, 0x0C, 0x00);
    fillrect(80UL * 40 + 55, 6, 2, 302, 0x0C, 0x00);

    breg(0x13, (unsigned char)PAT_ADDR); breg(0x14, (unsigned char)(PAT_ADDR >> 8)); breg(0x15, 0);
    rect(80UL * 42 + 6, 2, 0, 0, 80, 0, 396, 18, 0x0C, 1, 0);  /* title bar: pattern, inside the frame */
    rect_wait();
    fillrect(80UL * 60 + 6, 0, 400, 1, 0x0C, 0x00);            /* rule under the title bar */
    fillrect(80UL * 44 + 7, 1, 13, 13, 0x0C, 0x00);            /* close box: frame, then white */
    fillrect(80UL * 45 + 7, 2, 11, 11, 0x0C, 0xFF);

    for (i = 0; i < 6; i++) {                                  /* icons, each one bit further right */
        rect(80UL * 80 + 8 + 4 * i, (unsigned char)i, ICON_ADDR, 0, 80, 1, 8, 8, 0x02, 2, 0);
        rect_wait();
    }

    /* the fan: from (96, 130), black lines (ROP C, constant 0) */
    line(80UL * 130 + 12, 0, 80, 140, 0, 0x08, 0x0C, 0x00);    /* flat */
    rect_wait();
    line(80UL * 130 + 12, 0, 80, 140, 40, 0x08, 0x0C, 0x00);   /* shallow */
    rect_wait();
    line(80UL * 130 + 12, 0, 80, 120, 120, 0x08, 0x0C, 0x00);  /* 45 degrees */
    rect_wait();
    line(80UL * 130 + 12, 0, 80, 120, 45, 0x18, 0x0C, 0x00);   /* steep (Y major) */
    rect_wait();
    line(80UL * 130 + 12, 0, 80, 120, 0, 0x18, 0x0C, 0x00);    /* vertical */
    rect_wait();
    line(80UL * 320 + 37, 4, -80, 120, 100, 0x08, 0x0C, 0x00);        /* up and to the right */
    rect_wait();
    line(80UL * 300 + 52, 0, -80, 130, 90, 0x08 | 4, 0x0C, 0x00);     /* up and to the left (REVX) */
    rect_wait();

    fillrect(80UL * 250 + 32, 0, 140, 40, 0x06, 0xFF);         /* a selection: XOR inverts what is under it */
}

/* ---- the bounce: the window travels over the desktop, with its content ----
 *
 * Two screens in VRAM, BUF0 (the one of the power-on desktop) and BUF1, are shown one after the
 * other by changing the bitmap base of layer 0 (L0_TILEBASE) at the VSYNC, so every picture shown
 * is complete: a blit takes a few milliseconds, longer than the vertical blank, and drawing on the
 * screen being scanned tears it.  One frame:
 *
 *   - in the screen that is not shown (the back one, which still has the window where it was two
 *     frames ago) the blitter copies the window, with its shadow (WIN_W x WIN_H pixels), from the
 *     screen that is shown to the new place, bit by bit (the shift of SBIT - DBIT);
 *   - the part of the old place it does not cover is painted again with the 50% pattern, in two
 *     strips (PHASE = the row of the screen where each strip starts);
 *   - at the VSYNC the back screen becomes the one shown.
 *
 * The two screens do not overlap, so the copy always runs forwards (the overlapping, backward
 * copy, REVX, is in [6]).  The step is odd on both axes, so the sum is even and the checkerboard
 * of the two gray corners of the copied rectangle (beside the shadow) keeps its phase. */
#define WIN_X0  48
#define WIN_Y0  40
#define WIN_W   406             /* 400 + the shadow */
#define WIN_H   308             /* 302 + the shadow */
#define STEP    3
#define BUF0    0x00000UL
#define BUF1    0x0A800UL       /* a multiple of 2 KB, above the pattern and the icon */

static void wait_vsync(void)
{
    unsigned int n = 0;

    V_ISR = 0x01;                               /* VSYNC: write 1 clears (polled, IEN not needed) */
    while (!(V_ISR & 0x01))
        if (++n == 0) return;                   /* no video clock: do not hang */
}

/* layer 0, bitmap at base (a multiple of 2 KB), 640 pixels wide */
static void show(unsigned long base)
{
    V_L0TILE = (unsigned char)(((base >> 11) << 2) | 0x01);
}

static void fillpat(unsigned long base, int x, int y, unsigned int w, unsigned int h)
{
    if (!w || !h) return;
    busy_wait();                                /* registers are ignored while BUSY */
    breg(0x16, (unsigned char)(y & 7));
    rect(base + 80UL * y + (x >> 3), (unsigned char)(x & 7), 0, 0, 80, 0, w, h, 0x0C, 1, 0);
    rect_wait();
}

/* the window is at (px,py) in the screen "from" and at (qx,qy) in the screen "to": put it at
 * (nx,ny) in "to" */
static void draw_next(unsigned long from, unsigned long to, int px, int py, int qx, int qy,
                      int nx, int ny)
{
    int ex = nx - qx, ey = ny - qy;
    unsigned int ax = ex < 0 ? -ex : ex, ay = ey < 0 ? -ey : ey;

    rect(to + 80UL * ny + (nx >> 3), (unsigned char)(nx & 7),
         from + 80UL * py + (px >> 3), (unsigned char)(px & 7),
         80, 80, WIN_W, WIN_H, 0x0C, 2, 0);
    rect_wait();
    /* the desktop uncovered: the rows above or below, then the columns at the side */
    fillpat(to, qx, ey > 0 ? qy : ny + WIN_H, WIN_W, ay);
    fillpat(to, ex > 0 ? qx : nx + WIN_W, ey > 0 ? ny : qy, ax, WIN_H - ay);
}

static void bounce(void)
{
    unsigned long front = BUF0, back = BUF1, t;
    int x = WIN_X0, y = WIN_Y0;                 /* the window in the screen that is shown */
    int qx = x, qy = y;                         /* the window in the other one */
    int dx = STEP, dy = STEP, nx, ny;

    rect(BUF1, 0, BUF0, 0, 80, 80, 640, 480, 0x0C, 2, 0);       /* two identical screens */
    rect_wait();
    while (kbhit()) cgetc();
    while (!kbhit()) {
        nx = x + dx;
        ny = y + dy;
        if (nx < 0 || nx > 640 - WIN_W) { dx = -dx; nx = x + dx; }      /* the sides: bounce */
        if (ny < 0 || ny > 480 - WIN_H) { dy = -dy; ny = y + dy; }      /* top and bottom */
        draw_next(front, back, x, y, qx, qy, nx, ny);
        wait_vsync();
        show(back);
        t = front; front = back; back = t;
        qx = x; qy = y;
        x = nx; y = ny;
    }
    cgetc();
    if (front != BUF0) {                        /* leave the picture where the card expects it */
        rect(BUF0, 0, front, 0, 80, 80, 640, 480, 0x0C, 2, 0);
        rect_wait();
        wait_vsync();
        show(BUF0);
    }
}

int main(void)
{
    vera_ident_t id;

    printf("VEBRA blitter test\n");
    printf("==================\n");

    if (!vera_detect_blit(&id)) {
        printf("ERROR: no VEBRA (blit-0.1) card found.\n");
        printf("Cold start with: -vebra\n");
        return 1;
    }
    t_discovery(&id);
    t_desktop();
    t_window();
    t_fill();
    t_pattern();
    t_copy();
    t_line();
    t_list();
    t_busy();
    t_irq();
    scene();

    printf("\nPASS %u, FAIL %u\n", g_pass, g_fail);
    printf(g_fail ? "TEST FAILED\n" : "ALL TESTS PASSED\n");
    printf("(the window bounces on the VEBRA screen)\n");
    printf("-- press a key --\n");
    bounce();
    return g_fail != 0;
}
