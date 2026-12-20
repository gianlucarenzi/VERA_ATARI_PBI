/* test_qd.c - VERAQD (VERA qd-0.1 bitstream) test: the QuickDraw engine, the power-on desktop, the
 * discovery frames, the FIFOs, the cursor and the interrupt, seen from the Atari.
 *
 * Standalone binary: does NOT require VERA.SYS.  Output goes through the standard Atari E:
 * handler.  Run it in atari800 started with -veraqd (see Documentation/EMULATOR-TESTS.*.md), or on
 * a board with the qd-0.1 bitstream.  It needs the card right after the power-on (it checks
 * the desktop the engine paints), so start it from a cold start.
 *
 * Every command is checked against a result worked out by hand, read back through the VERA data
 * port or as the answer of GET_PIXEL.  The text test copies the character set of the Atari ROM into
 * the VRAM as a QuickDraw font and compares the glyphs it draws with the ROM.  At the end it draws a
 * small desktop scene (a window, a pattern, ovals, a button, text), shows the cursor and moves it
 * over the screen, bouncing, until a key is pressed.
 *
 * Build: see Makefile (TESTQD.COM).
 */

#include <stdio.h>
#include <conio.h>
#include <string.h>
#include <atari.h>
#include "vera_detect.h"
#include "vera_irq.h"

#define R(a) (*(volatile unsigned char *)(a))
#define V_ADDR_L R(0xD100)
#define V_ADDR_M R(0xD101)
#define V_ADDR_H R(0xD102)
#define V_DATA0  R(0xD103)
#define V_CTRL   R(0xD105)
#define V_IEN    R(0xD106)
#define V_ISR    R(0xD107)
#define V_DC0    R(0xD109)
#define QD_FIFO  R(0xD10D)
#define QD_STAT  R(0xD10E)
#define QD_FREE  R(0xD10F)
#define QD_RCNT  R(0xD110)
#define FW_ADDRL R(0xD111)
#define FW_ADDRH R(0xD112)
#define CUR_CTRL R(0xD115)
#define CUR_XL   R(0xD116)
#define CUR_XH   R(0xD117)
#define CUR_YL   R(0xD118)
#define CUR_YH   R(0xD119)

#define ST_BUSY   0x80
#define ST_HALTED 0x40
#define ST_RESULT 0x20
#define ST_EMPTY  0x08

#define SCR_W 640
#define SCR_H 480
#define ROWB  80
#define FONT_AT 0xA000u         /* the font built from the ROM: 872 bytes, past the bitmap (38400 bytes) */
#define CUR_AT  0x9800u         /* the cursor image: 64 bytes, a multiple of 64 */

/* the opcodes */
#define OP_INIT_PORT   0x01
#define OP_CLIP_RECT   0x03
#define OP_PEN_SIZE    0x05
#define OP_PEN_PAT     0x07
#define OP_MOVE_TO     0x0A
#define OP_FRAME_RECT  0x10
#define OP_PAINT_RECT  0x11
#define OP_ERASE_RECT  0x12
#define OP_INVERT_RECT 0x13
#define OP_FILL_RECT   0x14
#define OP_FRAME_RRECT 0x15
#define OP_PAINT_RRECT 0x16
#define OP_FRAME_OVAL  0x19
#define OP_PAINT_OVAL  0x1A
#define OP_LINE_TO     0x1D
#define OP_GET_PIXEL   0x1F
#define OP_TEXT_FONT   0x30
#define OP_DRAW_STRING 0x34
#define OP_CHAR_WIDTH  0x35
#define OP_STRING_WIDTH 0x36
#define OP_FONT_INFO   0x37
#define OP_SECT_RECT   0x40
#define OP_CURSOR_POS  0x68
#define OP_CURSOR_SHAPE 0x69
#define OP_CURSOR_SHOW 0x6A
#define OP_IRQ         0x6E
#define OP_VERSION     0x6F
#define OP_REC_BEGIN   0x70
#define OP_REC_END     0x71
#define OP_EXEC_LIST   0x72
#define OP_SYNC        0x7E
#define OP_ECHO        0x7F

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

/* ---- the command stream ---- */
static unsigned char cb[48];
static unsigned char cn;

static void c_begin(unsigned char op) { cn = 0; cb[cn++] = op; }
static void c8(unsigned char v) { cb[cn++] = v; }
static void c16(int v) { cb[cn++] = (unsigned char)v; cb[cn++] = (unsigned char)((unsigned)v >> 8); }
static void c_rect(int t, int l, int b, int r) { c16(t); c16(l); c16(b); c16(r); }
static void c_addr(unsigned int a) { c16((int)a); c8(0); }

static void send_buf(const unsigned char *p, unsigned char n)
{
    unsigned char i;

    while (QD_FREE < n)
        ;
    for (i = 0; i < n; i++)
        QD_FIFO = p[i];
}

static void c_send(void)
{
    send_buf(cb, cn);
}

/* wait for the engine to be idle: 0 when it is not */
static unsigned char qd_wait(void)
{
    unsigned int n = 0;

    while (QD_STAT & ST_BUSY)
        if (++n == 0)
            return 0;
    return 1;
}

/* one byte of the answer, -1 when none comes */
static int qd_get(void)
{
    unsigned int n = 0;

    while (QD_RCNT == 0)
        if (++n == 0)
            return -1;
    return QD_FIFO;
}

static void rect_cmd(unsigned char op, int t, int l, int b, int r)
{
    c_begin(op);
    c_rect(t, l, b, r);
    c_send();
}

static void init_port(void)
{
    c_begin(OP_INIT_PORT);
    c_addr(0);
    c16(ROWB);
    c_rect(0, 0, SCR_H, SCR_W);
    c_send();
}

static int get_pixel(int h, int v)
{
    c_begin(OP_GET_PIXEL);
    c16(h);
    c16(v);
    c_send();
    return qd_get();
}

/* ---- VRAM through ADDR0 / DATA0 ---- */
static void vset(unsigned long a, unsigned char inc)
{
    V_CTRL = 0;
    V_ADDR_L = (unsigned char)a;
    V_ADDR_M = (unsigned char)(a >> 8);
    V_ADDR_H = (unsigned char)((inc << 4) | ((a >> 16) & 1));
}

static unsigned char vget(unsigned long a)
{
    vset(a, 0);
    return V_DATA0;
}

/* the bytes b0 to b1 - 1 of the rows v0 to v1 - 1 of the 1 bpp screen are all x */
static unsigned char rows_are(int v0, int v1, int b0, int b1, unsigned char x)
{
    int v, b;

    for (v = v0; v < v1; v++) {
        vset((unsigned long)v * ROWB + b0, 1);
        for (b = b0; b < b1; b++)
            if (V_DATA0 != x)
                return 0;
    }
    return 1;
}

/* ---- the tests ---- */

static void t_discovery(const vera_ident_t *id)
{
    unsigned char f[4];

    section("[1] discovery");
    check("family QD", id->family == VERA_FAMILY_QD, id->family, VERA_FAMILY_QD);
    vera_dc_frame(63, f);
    check("DCSEL 63 'V',0,1,1", f[0] == 'V' && f[1] == 0 && f[2] == 1 && f[3] == 1, f[3], 1);
    vera_dc_frame(62, f);
    check("DCSEL 62 'QDRW'", f[0] == 'Q' && f[1] == 'D' && f[2] == 'R' && f[3] == 'W', f[0], 'Q');
    vera_dc_frame(61, f);
    check("DCSEL 61 iface 1", f[0] == 1, f[0], 1);
    check("DCSEL 61 caps $FF", f[1] == 0xFF, f[1], 0xFF);
    check("DCSEL 61 bytes 2, 3 are 0", f[2] == 0 && f[3] == 0, f[2], 0);
    V_CTRL = 0;
    check("DC_VIDEO bit 1:0 = VGA", (V_DC0 & 3) == 1, V_DC0, 1);
    printf("ok\n");
}

static void t_power_on(void)
{
    section("[2] power-on desktop");
    check("idle", qd_wait(), QD_STAT, 0);
    check("status: CMD_EMPTY, not halted", (QD_STAT & (ST_EMPTY | ST_HALTED | ST_BUSY | ST_RESULT)) == ST_EMPTY, QD_STAT, ST_EMPTY);
    check("ISR bit 3: the engine became idle", (V_ISR & 8) != 0, V_ISR, 8);
    V_ISR = 8;
    check("ISR bit 3 cleared by writing 1", (V_ISR & 8) == 0, V_ISR, 0);
    check("desktop row 0 = $AA", vget(0) == 0xAA, vget(0), 0xAA);
    check("desktop row 1 = $55", vget(ROWB) == 0x55, vget(ROWB), 0x55);
    check("desktop last row", vget(479UL * ROWB + 79) == 0x55, vget(479UL * ROWB + 79), 0x55);
    check("free = 255", QD_FREE == 255, QD_FREE, 255);
    check("no answer waiting", QD_RCNT == 0, QD_RCNT, 0);
    printf("ok\n");
}

static void t_engine(void)
{
    int a, b;

    section("[3] engine");
    c_begin(OP_ECHO); c8(0x5A); c_send();
    check("ECHO $5A", qd_get() == 0x5A, 0, 0x5A);
    c_begin(OP_ECHO); c8(0xA5); c_send();
    check("ECHO $A5", qd_get() == 0xA5, 0, 0xA5);
    c_begin(OP_SYNC); c_send();
    check("SYNC answers $55", qd_get() == 0x55, 0, 0x55);
    c_begin(OP_VERSION); c_send();
    a = qd_get();
    b = qd_get();
    check("GET_VERSION = $0101 (interface 1, pictures)", a == 1 && b == 1, (unsigned int)a, 1);
    c_begin(OP_ECHO); c8(1); c_send();      /* the answers come in order, even a burst */
    c_begin(OP_ECHO); c8(2); c_send();
    c_begin(OP_ECHO); c8(3); c_send();
    a = qd_get(); b = qd_get();
    check("three answers in order", a == 1 && b == 2 && qd_get() == 3, (unsigned int)a, 1);
    qd_wait();
    check("no answer left", QD_RCNT == 0 && !(QD_STAT & ST_RESULT), QD_RCNT, 0);
    printf("ok\n");
}

static void t_rects(void)
{
    static const unsigned char pat[8] = { 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55 };
    unsigned char i;

    section("[4] rectangles");
    init_port();
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    qd_wait();
    check("ERASE_RECT: first and last byte", vget(0) == 0 && vget(479UL * ROWB + 79) == 0, vget(0), 0);
    rect_cmd(OP_PAINT_RECT, 10, 16, 20, 48);
    qd_wait();
    check("PAINT_RECT: inside", rows_are(10, 20, 2, 6, 0xFF), vget(10UL * ROWB + 2), 0xFF);
    check("PAINT_RECT: around it", rows_are(9, 10, 0, 80, 0) && rows_are(20, 21, 0, 80, 0) &&
          rows_are(10, 20, 0, 2, 0) && rows_are(10, 20, 6, 80, 0), 0, 0);
    rect_cmd(OP_FRAME_RECT, 30, 100, 60, 164);
    check("FRAME_RECT corners", get_pixel(100, 30) == 1 && get_pixel(163, 59) == 1, 0, 1);
    check("FRAME_RECT inside / outside", get_pixel(120, 45) == 0 && get_pixel(99, 30) == 0 && get_pixel(164, 59) == 0, 0, 0);
    c_begin(OP_FILL_RECT);
    c_rect(70, 0, 78, 16);
    for (i = 0; i < 8; i++)
        c8(pat[i]);
    c_send();
    qd_wait();
    check("FILL_RECT pattern rows", vget(70UL * ROWB) == 0xAA && vget(71UL * ROWB + 1) == 0x55 &&
          vget(77UL * ROWB) == 0x55, vget(70UL * ROWB), 0xAA);
    rect_cmd(OP_INVERT_RECT, 70, 0, 78, 16);
    qd_wait();
    check("INVERT_RECT undoes it", vget(70UL * ROWB) == 0x55 && vget(71UL * ROWB + 1) == 0xAA, vget(70UL * ROWB), 0x55);
    c_begin(OP_CLIP_RECT);
    c_rect(0, 0, SCR_H, 320);
    c_send();
    rect_cmd(OP_PAINT_RECT, 100, 310, 110, 330);
    check("clip: inside", get_pixel(319, 105) == 1, 0, 1);
    check("clip: outside", get_pixel(320, 105) == 0, 0, 0);
    c_begin(OP_CLIP_RECT);
    c_rect(0, 0, SCR_H, SCR_W);
    c_send();
    c_begin(OP_SECT_RECT);
    c_rect(0, 0, 10, 10);
    c_rect(5, 5, 20, 20);
    c_send();
    {
        unsigned char r[9], k;
        int v;

        for (k = 0; k < 9; k++) {
            v = qd_get();
            r[k] = (unsigned char)v;
        }
        check("SECT_RECT", r[0] == 1 && r[1] == 5 && r[3] == 5 && r[5] == 10 && r[7] == 10, r[0], 1);
    }
    printf("ok\n");
}

static void t_shapes(void)
{
    section("[5] lines and shapes");
    init_port();
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    c_begin(OP_MOVE_TO); c16(200); c16(100); c_send();
    c_begin(OP_LINE_TO); c16(300); c16(100); c_send();
    check("horizontal line", get_pixel(250, 100) == 1 && get_pixel(250, 101) == 0 && get_pixel(250, 99) == 0, 0, 1);
    c_begin(OP_MOVE_TO); c16(200); c16(120); c_send();
    c_begin(OP_LINE_TO); c16(264); c16(184); c_send();
    check("diagonal line", get_pixel(232, 152) == 1 && get_pixel(233, 152) == 0, 0, 1);
    rect_cmd(OP_PAINT_OVAL, 200, 300, 264, 364);
    check("PAINT_OVAL centre", get_pixel(332, 232) == 1, 0, 1);
    check("PAINT_OVAL corner", get_pixel(300, 200) == 0 && get_pixel(363, 263) == 0, 0, 0);
    rect_cmd(OP_FRAME_OVAL, 300, 300, 364, 428);
    check("FRAME_OVAL: edge on, centre off", get_pixel(300, 332) == 1 && get_pixel(364, 332) == 0, 0, 1);
    c_begin(OP_PAINT_RRECT);
    c_rect(300, 100, 340, 200);
    c8(16); c8(16);
    c_send();
    check("PAINT_ROUNDRECT: centre on, corner off", get_pixel(150, 320) == 1 && get_pixel(100, 300) == 0, 0, 1);
    c_begin(OP_PEN_SIZE); c16(3); c16(3); c_send();
    c_begin(OP_MOVE_TO); c16(400); c16(400); c_send();
    c_begin(OP_LINE_TO); c16(450); c16(400); c_send();
    check("pen 3x3 line is 3 rows thick", get_pixel(420, 400) == 1 && get_pixel(420, 402) == 1 && get_pixel(420, 403) == 0 && get_pixel(420, 399) == 0, 0, 1);
    c_begin(OP_PEN_SIZE); c16(1); c16(1); c_send();
    printf("ok\n");
}

/* the ATASCII character c as the screen code of the ROM character set */
static unsigned int rom_glyph(unsigned char c)
{
    return 0xE000u + (unsigned int)(c < 96 ? c - 32 : c) * 8u;
}

static void build_font(void)
{
    unsigned int c, r;
    unsigned char *g;

    vset(FONT_AT, 1);
    V_DATA0 = 8; V_DATA0 = 7; V_DATA0 = 32; V_DATA0 = 127;      /* height, ascent, first, last */
    V_DATA0 = 1; V_DATA0 = 0; V_DATA0 = 0; V_DATA0 = 0;         /* one byte a glyph row */
    for (c = 32; c < 128; c++)
        V_DATA0 = 8;                                            /* the advances */
    for (c = 32; c < 128; c++) {
        g = (unsigned char *)rom_glyph((unsigned char)c);
        for (r = 0; r < 8; r++)
            V_DATA0 = g[r];
    }
}

static void t_text(void)
{
    unsigned char r, ok;
    int a, b;

    section("[6] text");
    build_font();
    init_port();
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    c_begin(OP_TEXT_FONT); c_addr(FONT_AT); c_send();
    c_begin(OP_CHAR_WIDTH); c8('H'); c_send();
    a = qd_get(); b = qd_get();
    check("CHAR_WIDTH = 8 (two bytes)", a == 8 && b == 0, (unsigned int)a, 8);
    c_begin(OP_STRING_WIDTH); c8(2); c8('H'); c8('i'); c_send();
    a = qd_get(); b = qd_get();
    check("STRING_WIDTH(Hi) = 16", a == 16 && b == 0, (unsigned int)a, 16);
    c_begin(OP_FONT_INFO); c_send();
    a = qd_get(); b = qd_get();
    check("GET_FONT_INFO ascent 7 descent 1", a == 7 && b == 1, (unsigned int)a, 7);
    qd_get(); qd_get();
    c_begin(OP_MOVE_TO); c16(16); c16(40); c_send();       /* the baseline: the glyph rows are 33-40 */
    c_begin(OP_DRAW_STRING); c8(2); c8('H'); c8('i'); c_send();
    qd_wait();
    ok = 1;
    for (r = 0; r < 8; r++) {
        if (vget(((unsigned long)33 + r) * ROWB + 2) != *(unsigned char *)(rom_glyph('H') + r)) ok = 0;
        if (vget(((unsigned long)33 + r) * ROWB + 3) != *(unsigned char *)(rom_glyph('i') + r)) ok = 0;
    }
    check("DRAW_STRING 'Hi' = the ROM glyphs", ok, vget(33UL * ROWB + 2), *(unsigned char *)rom_glyph('H'));
    check("nothing above or below", rows_are(32, 33, 0, 80, 0) && rows_are(41, 42, 0, 80, 0), 0, 0);
    c_begin(OP_DRAW_STRING); c8(1); c8('!'); c_send();
    qd_wait();
    check("the pen moved by the advances", vget(33UL * ROWB + 4) == *(unsigned char *)rom_glyph('!'), vget(33UL * ROWB + 4), 0);
    printf("ok\n");
}

static void t_fifo(void)
{
    unsigned int i;

    section("[7] FIFO, halt");
    QD_STAT = 1;                                               /* HALT */
    check("HALTED, not busy", (QD_STAT & (ST_HALTED | ST_BUSY)) == ST_HALTED, QD_STAT, ST_HALTED);
    for (i = 0; i < 300; i++)
        QD_FIFO = 0;                                           /* NOPs wait in the FIFO */
    check("QD_FREE counts what is left", QD_FREE == 211, QD_FREE, 211);
    check("CMD_EMPTY clear", (QD_STAT & ST_EMPTY) == 0, QD_STAT, 0);
    QD_STAT = 0;                                               /* run */
    check("runs again", (QD_STAT & ST_HALTED) == 0, QD_STAT, 0);
    check("drained", qd_wait() && QD_FREE == 255 && (QD_STAT & ST_EMPTY), QD_STAT, ST_EMPTY);
    FW_ADDRL = 0x34; FW_ADDRH = 0x02;
    check("FW_ADDR reads back", FW_ADDRL == 0x34 && FW_ADDRH == 0x02, FW_ADDRL, 0x34);
    printf("ok\n");
}

static void t_cursor(void)
{
    section("[8] cursor");
    CUR_CTRL = 0;
    CUR_XL = 0x34; CUR_XH = 0x02; CUR_YL = 0x56; CUR_YH = 0x01;
    check("CUR_X reads back", CUR_XL == 0x34 && CUR_XH == 0x02, CUR_XL, 0x34);
    check("CUR_Y reads back", CUR_YL == 0x56 && CUR_YH == 0x01, CUR_YL, 0x56);
    CUR_XH = 0xFF;
    check("CUR_X high bits: 3 only", CUR_XH == 0x07, CUR_XH, 7);
    c_begin(OP_CURSOR_POS); c16(300); c16(200); c_send();
    qd_wait();
    check("CURSOR_POS goes to the registers", CUR_XL == (300 & 255) && CUR_XH == 1 && CUR_YL == 200 && CUR_YH == 0, CUR_XL, 300 & 255);
    c_begin(OP_CURSOR_SHOW); c8(1); c_send();
    qd_wait();
    check("CURSOR_SHOW on", CUR_CTRL == 1, CUR_CTRL, 1);
    c_begin(OP_CURSOR_SHOW); c8(0); c_send();
    qd_wait();
    check("CURSOR_SHOW off", CUR_CTRL == 0, CUR_CTRL, 0);
    c_begin(OP_CURSOR_POS); c16(-5); c16(-7); c_send();
    qd_wait();
    check("negative position (two's complement)", CUR_XL == 0xFB && CUR_XH == 7 && CUR_YL == 0xF9 && CUR_YH == 7, CUR_XL, 0xFB);
    printf("ok\n");
}

static void t_irq(void)
{
    unsigned char before;
    unsigned int n;

    section("[9] irq");
    qd_wait();
    vera_irq_install();
    vera_irq_take();
    V_ISR = 0x0F;
    before = vera_irq_count[3];
    vera_irq_enable(VERA_IRQ_AFLOW);                           /* IEN bit 3 is the engine's here */
    check("IEN bit 3 reads back", (V_IEN & 0x08) == 0x08, V_IEN, 8);
    check("no interrupt while idle", vera_irq_count[3] == before, vera_irq_count[3], before);
    c_begin(OP_ECHO); c8(7); c_send();
    for (n = 0; n < 4000 && vera_irq_count[3] == before; n++)
        ;
    check("a command ran: one interrupt", (unsigned char)(vera_irq_count[3] - before) == 1,
          (unsigned char)(vera_irq_count[3] - before), 1);
    qd_get();
    check("flag recorded", (vera_irq_take() & VERA_IRQ_AFLOW) != 0, 0, 8);
    check("the hook masked IEN bit 3", (V_IEN & 0x08) == 0, V_IEN, 0);
    V_ISR = 0x08;
    check("ISR bit 3 cleared by writing 1", (V_ISR & 8) == 0, V_ISR, 0);
    /* the IRQ command raises it without a command in the engine afterwards */
    c_begin(OP_IRQ); c_send();
    qd_wait();
    for (n = 0; n < 2000; n++)
        ;
    check("IRQ command: ISR bit 3", (V_ISR & 8) != 0, V_ISR, 8);
    V_ISR = 0x08;
    vera_irq_disable(VERA_IRQ_AFLOW);
    vera_irq_remove();
    printf("ok\n");
}

static unsigned long jiffies(void)
{
    return ((unsigned long)R(0x12) << 16) | ((unsigned long)R(0x13) << 8) | R(0x14);
}

static void bench(void)
{
    static unsigned char paint[9], move[6], str[23];
    unsigned long t0;
    unsigned int i;

    printf("[10] speed (a jiffy is 20 ms)\n");
    init_port();
    c_begin(OP_PAINT_RECT); c_rect(0, 0, SCR_H, SCR_W);
    memcpy(paint, cb, 9);
    c_begin(OP_MOVE_TO); c16(8); c16(40);
    memcpy(move, cb, 5);
    c_begin(OP_DRAW_STRING); c8(20);
    memcpy(cb + cn, "QuickDraw on the VERA!", 20); cn += 20;
    memcpy(str, cb, 22);
    c_begin(OP_TEXT_FONT); c_addr(FONT_AT); c_send();
    qd_wait();
    t0 = jiffies();
    for (i = 0; i < 25; i++)
        send_buf(paint, 9);
    qd_wait();
    printf("  25 x PAINT_RECT of the screen: %lu jiffies\n", jiffies() - t0);
    t0 = jiffies();
    for (i = 0; i < 50; i++) {
        send_buf(move, 5);
        send_buf(str, 22);
    }
    qd_wait();
    printf("  50 x DRAW_STRING of 20 characters: %lu jiffies\n", jiffies() - t0);
    printf("  (the CPU feeds 9 and 27 bytes a command)\n");
}

/* ---- the scene ---- */
static void text(int h, int v, const char *s)
{
    unsigned char n = (unsigned char)strlen(s);

    c_begin(OP_MOVE_TO); c16(h); c16(v); c_send();
    c_begin(OP_DRAW_STRING); c8(n);
    memcpy(cb + cn, s, n); cn += n;
    c_send();
}

static void set_cursor_image(void)
{
    static const unsigned int arrow[16] = {
        0x8000, 0xC000, 0xE000, 0xF000, 0xF800, 0xFC00, 0xFE00, 0xFF00,
        0xFF80, 0xFC00, 0xDC00, 0x8E00, 0x0E00, 0x0700, 0x0700, 0x0300
    };
    unsigned char r;
    unsigned int m;

    vset(CUR_AT, 1);
    for (r = 0; r < 16; r++) {
        V_DATA0 = (unsigned char)(arrow[r] >> 8);
        V_DATA0 = (unsigned char)arrow[r];
    }
    for (r = 0; r < 16; r++) {                                 /* the mask: the arrow and one pixel around it */
        m = arrow[r] | (arrow[r] >> 1) | (arrow[r] << 1);
        if (r > 0) m |= arrow[r - 1];
        if (r < 15) m |= arrow[r + 1];
        V_DATA0 = (unsigned char)(m >> 8);
        V_DATA0 = (unsigned char)m;
    }
    c_begin(OP_CURSOR_SHAPE); c_addr(CUR_AT); c_send();
    c_begin(OP_CURSOR_SHOW); c8(1); c_send();
}

static void scene(void)
{
    static const unsigned char gray[8] = { 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55 };
    unsigned char i;

    init_port();
    c_begin(OP_FILL_RECT);
    c_rect(0, 0, SCR_H, SCR_W);
    for (i = 0; i < 8; i++) c8(gray[i]);
    c_send();
    c_begin(OP_TEXT_FONT); c_addr(FONT_AT); c_send();
    /* a window: a shadow, white body, a frame, a title bar */
    rect_cmd(OP_PAINT_RECT, 64, 104, 304, 504);
    rect_cmd(OP_ERASE_RECT, 58, 96, 298, 496);
    rect_cmd(OP_FRAME_RECT, 58, 96, 298, 496);
    rect_cmd(OP_PAINT_RECT, 59, 97, 77, 495);
    rect_cmd(OP_ERASE_RECT, 62, 104, 74, 184);                 /* a gap in the bar for the title */
    text(112, 72, "VERAQD");
    c_begin(OP_PEN_SIZE); c16(2); c16(2); c_send();
    rect_cmd(OP_FRAME_RECT, 62, 104, 74, 184);
    c_begin(OP_PEN_SIZE); c16(1); c16(1); c_send();
    text(112, 100, "QuickDraw in the FPGA: rectangles,");
    text(112, 112, "ovals, lines, round rectangles and");
    text(112, 124, "text, drawn by the engine of the card.");
    rect_cmd(OP_FRAME_OVAL, 140, 120, 220, 220);
    rect_cmd(OP_PAINT_OVAL, 160, 140, 200, 200);
    c_begin(OP_MOVE_TO); c16(240); c16(220); c_send();
    c_begin(OP_LINE_TO); c16(300); c16(150); c_send();
    c_begin(OP_LINE_TO); c16(360); c16(220); c_send();
    c_begin(OP_LINE_TO); c16(420); c16(150); c_send();
    c_begin(OP_FRAME_RRECT);
    c_rect(250, 360, 280, 480);
    c8(14); c8(14);
    c_send();
    text(384, 270, "OK");
    text(112, 276, "press a key");
    set_cursor_image();
}

static void bounce(void)
{
    int x = 40, y = 330, dx = 3, dy = 2;

    while (!kbhit()) {
        x += dx; y += dy;
        if (x < 0 || x > SCR_W - 16) { dx = -dx; x += dx; }
        if (y < 0 || y > SCR_H - 16) { dy = -dy; y += dy; }
        CUR_XL = (unsigned char)x; CUR_XH = (unsigned char)((unsigned)x >> 8);
        CUR_YL = (unsigned char)y; CUR_YH = (unsigned char)((unsigned)y >> 8);
        {
            unsigned char t = R(0x14);

            while (R(0x14) == t)                              /* one step a frame */
                ;
        }
    }
    cgetc();
}

/* pictures: REC_BEGIN .. REC_END write the commands to the VRAM as the engine takes them, EXEC_LIST runs them again from there */
#define PIC_AT 0xFC00u          /* $1FC00: the last kilobyte of the engine's area (the high bit goes in the next byte) */

static void t_pictures(void)
{
    int a, b, len;

    section("[10] pictures");
    qd_wait();
    init_port();
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    c_begin(OP_REC_BEGIN); c16((int)PIC_AT); c8(1); c16(1024); c_send();           /* room for 1024 bytes */
    rect_cmd(OP_PAINT_RECT, 10, 10, 30, 50);                                   /* 9 bytes */
    rect_cmd(OP_INVERT_RECT, 20, 20, 40, 60);                                  /* 9 bytes */
    c_begin(OP_GET_PIXEL); c16(15); c16(15); c_send();                         /* 5 bytes: the pixel is answered while recording */
    c_begin(OP_REC_END); c_send();
    a = qd_get();
    check("the pixel while recording", a == 1, (unsigned int)a, 1);
    a = qd_get(); b = qd_get();
    len = a | (b << 8);
    check("REC_END: 23 bytes recorded", len == 23, (unsigned int)len, 23);
    qd_wait();
    check("picture is on the screen as drawn", get_pixel(15, 15) == 1 && get_pixel(25, 25) == 0 && get_pixel(55, 35) == 1 && get_pixel(5, 5) == 0, 0, 0);
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    check("wiped", get_pixel(15, 15) == 0 && get_pixel(55, 35) == 0, 0, 0);
    c_begin(OP_EXEC_LIST); c16((int)PIC_AT); c8(1); c16(len); c_send();
    a = qd_get();
    check("EXEC_LIST: the pixel the list reads", a == 1, (unsigned int)a, 1);
    check("EXEC_LIST: the picture again", get_pixel(15, 15) == 1 && get_pixel(25, 25) == 0 && get_pixel(55, 35) == 1 && get_pixel(5, 5) == 0, 0, 0);
    check("EXEC_LIST: nothing outside it", rows_are(0, 10, 0, ROWB, 0) && rows_are(41, 480, 0, ROWB, 0), 0, 0);
    /* a list under a clip: the clip is the caller's, the list draws only inside it */
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    rect_cmd(OP_CLIP_RECT, 12, 12, 24, 24);
    c_begin(OP_EXEC_LIST); c16((int)PIC_AT); c8(1); c16(len); c_send();
    qd_get();
    rect_cmd(OP_CLIP_RECT, 0, 0, SCR_H, SCR_W);
    check("EXEC_LIST under a clip", get_pixel(15, 15) == 1 && get_pixel(11, 15) == 0 && get_pixel(55, 35) == 0 && get_pixel(25, 25) == 0, 0, 0);
    /* a record that does not fit: what is sent is drawn all the same, REC_END answers 0 (the list is not complete), and the next record starts clean */
    rect_cmd(OP_ERASE_RECT, 0, 0, SCR_H, SCR_W);
    c_begin(OP_REC_BEGIN); c16((int)PIC_AT); c8(1); c16(18); c_send();             /* room for 18: two rectangles are 18 and the REC_END opcode is the 19th */
    rect_cmd(OP_PAINT_RECT, 10, 10, 30, 50);
    rect_cmd(OP_PAINT_RECT, 60, 60, 80, 90);
    c_begin(OP_REC_END); c_send();
    a = qd_get(); b = qd_get();
    check("REC_END of a record that did not fit: 0", (a | (b << 8)) == 0, (unsigned int)(a | (b << 8)), 0);
    qd_wait();
    check("what was sent was drawn all the same", get_pixel(15, 15) == 1 && get_pixel(70, 70) == 1, 0, 0);
    c_begin(OP_REC_BEGIN); c16((int)PIC_AT); c8(1); c16(10); c_send();             /* the same room, one rectangle: it fits (9 and the REC_END opcode) */
    rect_cmd(OP_PAINT_RECT, 10, 10, 30, 50);
    c_begin(OP_REC_END); c_send();
    a = qd_get(); b = qd_get();
    check("REC_END of a record that fits, after one that did not: 9", (a | (b << 8)) == 9, (unsigned int)(a | (b << 8)), 9);
    qd_wait();
    check("no answer left", QD_RCNT == 0, QD_RCNT, 0);
    printf("ok\n");
}

int main(void)
{
    vera_ident_t id;

    printf("VERAQD QuickDraw engine test\n");
    printf("============================\n");

    if (!vera_detect_qd(&id)) {
        printf("ERROR: no VERAQD (qd-0.1) card found.\n");
        printf("Cold start with: -veraqd\n");
        return 1;
    }
    t_discovery(&id);
    t_power_on();
    t_engine();
    t_rects();
    t_shapes();
    t_text();
    t_fifo();
    t_cursor();
    t_irq();
    t_pictures();
    bench();

    printf("\nPASS %u, FAIL %u\n", g_pass, g_fail);
    printf(g_fail ? "TEST FAILED\n" : "ALL TESTS PASSED\n");
    scene();
    printf("(the scene is on the VERAQD screen)\n");
    printf("-- press a key --\n");
    bounce();
    return g_fail != 0;
}
