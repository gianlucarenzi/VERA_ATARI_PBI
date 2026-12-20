/* qd_bench.c - how many engine instructions and blitter runs the common commands take, on the
 * instruction set simulator (the RTL does 2.2 clocks an instruction without waits; see README.md).
 *
 *   qd_bench fw.hex
 */
#include "qde_iss.h"

static qde_t Q;
static uint8_t st[1 << 16];
static long sl;
static void p8(int v) { st[sl++] = v; }
static void p16(int v) { p8(v & 255); p8((v >> 8) & 255); }
static void rect(int t, int l, int b, int r) { p16(t); p16(l); p16(b); p16(r); }

static void init_port(void) { p8(0x01); p16(0); p8(0); p16(80); rect(0, 0, 480, 640); }
static void make_font(void);
static void run_stream(long *instrs, long *blits)
{
    memset(vram, 0x5A, 0x1F000);
    make_font();
    qde_reset(&Q);
    qde_push_cmd(&Q, st, sl);
    if (qde_run(&Q, 400000000L) < 0) { printf("firmware did not come back\n"); exit(1); }
    *instrs = Q.instrs; *blits = Q.blits;
}
/* the font: 12 pixel high, 8 wide, characters 32..127 */
static void make_font(void)
{
    int i, n = 96, at = 0x1C000;
    memset(vram + at, 0, 0x500);
    vram[at + 0] = 12; vram[at + 1] = 10; vram[at + 2] = 32; vram[at + 3] = 127; vram[at + 4] = 1;
    for (i = 0; i < n; i++) vram[at + 8 + i] = 8;
    for (i = 0; i < n * 12; i++) vram[at + 8 + n + i] = (i * 37) & 255;
}
static long base_i, base_b;
static void measure(const char *what, void (*build)(void))
{
    long i, b;
    sl = 0; init_port(); p8(0x03); rect(0, 0, 480, 640); build();
    run_stream(&i, &b);
    printf("| %-48s | %6ld | %4ld |\n", what, i - base_i, b - base_b);
}
static void b_rect_small(void) { p8(0x11); rect(100, 100, 116, 116); }
static void b_rect_big(void)   { p8(0x11); rect(0, 0, 480, 640); }
static void b_frame(void)      { p8(0x10); rect(100, 100, 300, 400); }
static void b_fill(void)       { int k; p8(0x14); rect(100, 100, 300, 400); for (k = 0; k < 8; k++) p8(0xAA); }
static void b_invert(void)     { p8(0x13); rect(50, 50, 250, 350); }
static void b_pen_size(void)   { p8(0x05); p16(2); p16(2); p8(0x10); rect(100, 100, 300, 400); }
static void b_rrect(void)      { p8(0x19 - 4 + 0); rect(100, 100, 200, 300); p8(8); p8(8); }
static void b_rrect_paint(void){ p8(0x16); rect(100, 100, 200, 300); p8(16); p8(16); }
static void b_oval_frame(void) { p8(0x19); rect(100, 100, 200, 300); }
static void b_oval_paint(void) { p8(0x1A); rect(100, 100, 300, 300); }
static void b_line_h(void)     { p8(0x0A); p16(10); p16(10); p8(0x1D); p16(400); p16(10); }
static void b_line_d(void)     { p8(0x0A); p16(10); p16(10); p8(0x1D); p16(300); p16(200); }
static void b_line_s(void)     { p8(0x0A); p16(10); p16(10); p8(0x1D); p16(60); p16(30); }
static void b_copy(void)       { p8(0x20); p16(0x8000); p8(0); p16(80); rect(0, 0, 400, 640); rect(0, 0, 200, 300); rect(100, 200, 300, 500); p8(0); }
static void b_copy_icon(void)  { p8(0x20); p16(0x8000); p8(0); p16(80); rect(0, 0, 400, 640); rect(0, 0, 32, 32); rect(100, 200, 132, 232); p8(1); }
static void b_scroll(void)     { p8(0x22); rect(100, 50, 400, 600); p16(0); p16((unsigned)-12 & 0xFFFF); }
static void b_move(void)       { p8(0x23); rect(100, 50, 300, 300); p16(40); p16(30); }
static void b_text(void)       { int k; p8(0x30); p16(0xC000); p8(1); p8(0x0A); p16(20); p16(40); p8(0x34); p8(20); for (k = 0; k < 20; k++) p8('A' + k); }
static void b_text_bold(void)  { int k; p8(0x30); p16(0xC000); p8(1); p8(0x31); p8(1); p8(0x0A); p16(20); p16(40); p8(0x34); p8(20); for (k = 0; k < 20; k++) p8('A' + k); }
static void b_char(void)       { p8(0x30); p16(0xC000); p8(1); p8(0x0A); p16(20); p16(40); p8(0x33); p8('W'); }
static void b_clip_many(void)  { int k; p8(0x04); p8(8); for (k = 0; k < 8; k++) rect(k * 60, 0, k * 60 + 60, 640); p8(0x11); rect(0, 0, 480, 640); }
static void b_sect(void)       { p8(0x40); rect(0, 0, 100, 100); rect(50, 50, 150, 150); }

static void pt(int h, int v) { p16(h); p16(v); }
static void b_tri(void)        { p8(0x29); p8(3); pt(100, 50); pt(250, 200); pt(40, 180); }
static void b_poly8(void)      { p8(0x29); p8(8); pt(100, 50); pt(200, 80); pt(250, 150); pt(220, 250); pt(150, 300); pt(80, 260); pt(40, 180); pt(50, 100); }
static void b_poly_frame(void) { p8(0x28); p8(5); pt(100, 50); pt(250, 200); pt(40, 180); pt(100, 50); pt(160, 250); }
static void b_arc_quarter(void){ p8(0x51); rect(100, 100, 300, 300); p16(0); p16(90); }
static void b_arc_full(void)   { p8(0x51); rect(100, 100, 300, 300); p16(0); p16(360); }
static void b_arc_frame(void)  { p8(0x50); rect(100, 100, 300, 300); p16(30); p16(200); }
static void b_cmask(void)      { p8(0x24); p16(0x8000); p8(0); p16(4); rect(0, 0, 32, 32); p16(0x8100); p8(0); p16(4); rect(0, 0, 32, 32); rect(0, 0, 32, 32); rect(0, 0, 32, 32); rect(100, 100, 132, 132); }
static void b_finfo(void)      { p8(0x30); p16(0xC000); p8(1); p8(0x37); }
static void b_nop(void)        { p8(0x00); }
static void b_rec(void)        { p8(0x70); p16(0xFC00); p8(1); p16(1024); p8(0x11); rect(100, 100, 116, 116); p8(0x71); }
static void b_exec(void)       { b_rec(); p8(0x72); p16(0xFC00); p8(1); p16(9); }

int main(int argc, char **argv)
{
    long i, b;
    if (argc < 2) { fprintf(stderr, "usage: qd_bench fw.hex\n"); return 2; }
    qde_load_hex(&Q, argv[1]);
    sl = 0; init_port(); p8(0x03); rect(0, 0, 480, 640);
    run_stream(&i, &b);
    base_i = i; base_b = b;
    printf("(INIT_PORT + CLIP_RECT: %ld instructions)\n\n", base_i);
    printf("| command                                          | instrs | blits |\n|---|---:|---:|\n");
    measure("NOP", b_nop);
    measure("REC_BEGIN, PAINT_RECT 16x16, REC_END", b_rec);
    measure("the same and EXEC_LIST of the PAINT_RECT", b_exec);
    measure("PAINT_RECT 16x16", b_rect_small);
    measure("PAINT_RECT 640x480", b_rect_big);
    measure("FRAME_RECT 300x200", b_frame);
    measure("FILL_RECT 300x200 with an 8x8 pattern", b_fill);
    measure("INVERT_RECT 300x200", b_invert);
    measure("PEN_SIZE 2x2 + FRAME_RECT 300x200", b_pen_size);
    measure("FRAME_OVAL 200x100", b_oval_frame);
    measure("PAINT_OVAL 200x200", b_oval_paint);
    measure("PAINT_ROUND_RECT 200x100, corners 16", b_rrect_paint);
    measure("LINE 390 pixels, horizontal", b_line_h);
    measure("LINE 290 x 190 pixels (oblique)", b_line_d);
    measure("LINE 50 x 20 pixels (oblique)", b_line_s);
    measure("COPY_BITS 300x200, replace", b_copy);
    measure("COPY_BITS 32x32 icon, OR", b_copy_icon);
    measure("SCROLL_RECT 550x300 up by 12", b_scroll);
    measure("MOVE_RECT 250x200", b_move);
    measure("TEXT_FONT + DRAW_CHAR", b_char);
    measure("TEXT_FONT + DRAW_STRING 20 characters", b_text);
    measure("same, bold", b_text_bold);
    measure("8 clip rectangles + PAINT_RECT 640x480", b_clip_many);
    measure("SECT_RECT", b_sect);
    measure("PAINT_POLY, triangle about 150 x 150", b_tri);
    measure("PAINT_POLY, 8 vertices about 210 x 250", b_poly8);
    measure("FRAME_POLY, 4 lines", b_poly_frame);
    measure("PAINT_ARC 200 x 200, 90 degrees", b_arc_quarter);
    measure("PAINT_ARC 200 x 200, whole ellipse", b_arc_full);
    measure("FRAME_ARC 200 x 200, 200 degrees", b_arc_frame);
    measure("COPY_MASK 32 x 32", b_cmask);
    measure("GET_FONT_INFO (with TEXT_FONT)", b_finfo);
    return 0;
}
