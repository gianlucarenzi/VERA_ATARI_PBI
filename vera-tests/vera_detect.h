#ifndef VERA_DETECT_H
#define VERA_DETECT_H

#include <stdio.h>
#include <stdlib.h>

/*
 * Unique identifier for the VeraX16 PBI video card.
 * 'V' (0x56) | 'X' (0x58) — returned by vera_detect() on success.
 */
#define VERA_CARD_ID  ((unsigned int)0x5658)

/*
 * The card is a PBI device: its registers answer only while its bit ($80)
 * is set in $D1FF (Atari PBI rule), and while it is set the card's ROM
 * replaces the Math Pack at $D800-$DFFF (no floating point, cc65 does not
 * use it).  vera_select() selects it for the rest of the program: the card
 * out of PDVMSK, so the OS no longer deselects it in SIO / CIO / IRQ (its
 * ROM handles none of them), and SHPDVS (the OS shadow of $D1FF) = $80, so
 * VERA.SYS and the VBI keep it selected.  vera_release() (at exit) gives it
 * back to the OS with the Math Pack.
 */
#define VERA_PDVMSK   (*(volatile unsigned char *)0x0247)
#define VERA_SHPDVS   (*(volatile unsigned char *)0x0248)
#define VERA_PBI_SEL  (*(volatile unsigned char *)0xD1FF)
#define VERA_PBI_BIT  0x80

static unsigned char vera_pdvmsk_saved;

static void vera_release(void)
{
    VERA_PDVMSK = vera_pdvmsk_saved;
    VERA_PBI_SEL = VERA_SHPDVS = 0;
}

/* once per program (vera_detect): the second call would save the cleared mask */
static void vera_select(void)
{
    vera_pdvmsk_saved = VERA_PDVMSK;
    VERA_PDVMSK = vera_pdvmsk_saved & (unsigned char)~VERA_PBI_BIT;
    VERA_PBI_SEL = VERA_SHPDVS = VERA_PBI_BIT;
}

/*
 * vera_detect() — probe the VeraX16 PBI video card at $D100.
 *
 * Selects DCSEL=63 (CTRL=$7E) and checks the identity bytes: $D109 = 'V',
 * $D10A = major version >= 47 (the FX firmware generation: 47.0.2 reads
 * 'V',47,0,0, 48.0.1 reads 'V',48,0,1).  Unlike a write/read-back probe
 * this cannot be fooled by an undriven bus echoing the last written value
 * (the written $7E never equals 'V').  CTRL is restored to 0 afterwards.
 * The card is selected first (vera_select) and stays selected when found.
 *
 * Returns VERA_CARD_ID (0x5658, 'VX') when the card responds correctly,
 * 0 otherwise (card absent, still configuring, or emulator not started
 * with -verax16).
 */
static unsigned int vera_detect(void)
{
    volatile unsigned char * const ctrl = (volatile unsigned char *)0xD105;
    unsigned char v, m;

    vera_select();
    *ctrl = 0x7E;
    v = *(volatile unsigned char *)0xD109;
    m = *(volatile unsigned char *)0xD10A;
    *ctrl = 0x00;
    if (v != 'V' || m < 47) {
        vera_release();
        return 0;
    }
    atexit(vera_release);

    /* Restore VRAM address registers to a safe state */
    *(volatile unsigned char *)0xD100 = 0x00;
    *(volatile unsigned char *)0xD101 = 0x00;
    *(volatile unsigned char *)0xD102 = 0x00;

    return VERA_CARD_ID;
}

/*
 * Which bitstream is on the card, and which version.
 *
 * Every bitstream answers the same frame at DCSEL 63 (CTRL = $7E), read at
 * $D109-$D10C: 'V', major, minor, build.  vera_detect() above accepts only the
 * stock FX firmware (major >= 47: FX, audio, composite).  The blit bitstream
 * (fpga-vera/blit-x.y: 640x480 1 bpp 2D accelerator, no audio, no FX, no NTSC)
 * reads 'V', 0, minor, build there, and two more frames tell it apart:
 *
 *   DCSEL 62 (CTRL = $7C)  'B','L','I','T'  the family.  A stock VERA reads its
 *                                           own 'V',major,minor,build there.
 *   DCSEL 61 (CTRL = $7A)  iface, caps, nregs, 0
 *        iface  version of the blitter register interface; it grows when a
 *               register changes incompatibly, so a driver written for iface 1
 *               must refuse iface 2
 *        caps   what is built in (VERA_BLIT_CAP_*), to adapt to later bitstreams
 *        nregs  number of blitter registers (indexes 0..nregs-1 exist)
 */
#define VERA_FAMILY_NONE   0   /* no VERA, or an older one without DCSEL 63 */
#define VERA_FAMILY_STOCK  1   /* 47.x / 48.x firmware */
#define VERA_FAMILY_BLIT   2   /* blit bitstream */
#define VERA_FAMILY_QD     3   /* qd bitstream (QuickDraw engine: fpga-vera/qd-x.y), DCSEL 62 reads 'Q','D','R','W';
                                * DCSEL 61: iface, caps (bit 0 engine, 1 cursor, 2 640x480 1 bpp display, 3 engine
                                * interrupt, 4 power-on desktop, 5 firmware loader, 6 raw blitter, 7 programmable) */

#define VERA_BLIT_CAP_BLIT     0x01   /* blitter at $D11B-$D11D */
#define VERA_BLIT_CAP_PATTERN  0x02   /* 8x8 pattern source */
#define VERA_BLIT_CAP_COPY     0x04   /* copy with shift, ROP, REVX */
#define VERA_BLIT_CAP_IRQ      0x08   /* blit-done interrupt: IEN / ISR bit 3 */
#define VERA_BLIT_CAP_DESKTOP  0x10   /* after reset: 50% gray 640x480 1 bpp desktop in VRAM $0000-$95FF,
                                       * layer 0 and VGA on; BUSY ($D11D bit 7) until it is painted */
#define VERA_BLIT_CAP_LIST     0x20   /* command list: LISTGO ($D11D bit 2) plays 4-byte entries from VRAM at DST */
#define VERA_BLIT_CAP_LINE     0x40   /* oblique line: MODE bit 3 LINE, bit 4 YMAJ (HM1 = L, SPITCH = M, WM1 = 0) */

typedef struct {
    unsigned char family;              /* VERA_FAMILY_* */
    unsigned char major, minor, build; /* release of the bitstream (DCSEL 63) */
    unsigned char iface;               /* blit: version of the blitter interface */
    unsigned char caps;                /* blit: VERA_BLIT_CAP_* */
    unsigned char nregs;               /* blit: number of blitter registers */
} vera_ident_t;

/* the four bytes of a DCSEL group, CTRL restored to 0 */
static void vera_dc_frame(unsigned char dcsel, unsigned char *out)
{
    volatile unsigned char * const ctrl = (volatile unsigned char *)0xD105;
    *ctrl = (unsigned char)(dcsel << 1);
    out[0] = *(volatile unsigned char *)0xD109;
    out[1] = *(volatile unsigned char *)0xD10A;
    out[2] = *(volatile unsigned char *)0xD10B;
    out[3] = *(volatile unsigned char *)0xD10C;
    *ctrl = 0x00;
}

/* Fills *id; the card must be selected already (vera_select).  Returns the family. */
static unsigned char vera_identify(vera_ident_t *id)
{
    unsigned char f[4];

    id->family = VERA_FAMILY_NONE;
    id->major = id->minor = id->build = id->iface = id->caps = id->nregs = 0;
    vera_dc_frame(63, f);
    if (f[0] != 'V') return VERA_FAMILY_NONE;
    id->major = f[1]; id->minor = f[2]; id->build = f[3];

    vera_dc_frame(62, f);
    if (f[0] == 'B' && f[1] == 'L' && f[2] == 'I' && f[3] == 'T') {
        id->family = VERA_FAMILY_BLIT;
        vera_dc_frame(61, f);
        id->iface = f[0]; id->caps = f[1]; id->nregs = f[2];
    } else if (f[0] == 'Q' && f[1] == 'D' && f[2] == 'R' && f[3] == 'W') {
        id->family = VERA_FAMILY_QD;
        vera_dc_frame(61, f);
        id->iface = f[0]; id->caps = f[1];
    } else if (id->major >= 47) {
        id->family = VERA_FAMILY_STOCK;
    }
    return id->family;
}

/*
 * vera_detect_blit() — like vera_detect() but for the blit bitstream: selects
 * the card, accepts only the family 'BLIT' and fills *id.  Returns VERA_CARD_ID,
 * or 0 (card released) on a stock VERA or no card.  The caller checks id->iface
 * and id->caps for what it needs.
 */
static unsigned int vera_detect_blit(vera_ident_t *id)
{
    vera_select();
    if (vera_identify(id) != VERA_FAMILY_BLIT) {
        vera_release();
        return 0;
    }
    atexit(vera_release);
    *(volatile unsigned char *)0xD100 = 0x00;
    *(volatile unsigned char *)0xD101 = 0x00;
    *(volatile unsigned char *)0xD102 = 0x00;
    return VERA_CARD_ID;
}

/*
 * vera_detect_qd() — like vera_detect_blit() but for the qd bitstream (family 'QDRW'): *id has iface and caps.
 */
static unsigned int vera_detect_qd(vera_ident_t *id)
{
    vera_select();
    if (vera_identify(id) != VERA_FAMILY_QD) {
        vera_release();
        return 0;
    }
    atexit(vera_release);
    *(volatile unsigned char *)0xD100 = 0x00;
    *(volatile unsigned char *)0xD101 = 0x00;
    *(volatile unsigned char *)0xD102 = 0x00;
    return VERA_CARD_ID;
}

/*
 * vera_detect_any() — selects the card and tells which bitstream it has (for a
 * program that supports both).  Returns the family; the card is released when
 * it is VERA_FAMILY_NONE, and stays selected (released at exit) otherwise.
 */
static unsigned char vera_detect_any(vera_ident_t *id)
{
    vera_select();
    if (vera_identify(id) == VERA_FAMILY_NONE) {
        vera_release();
        return VERA_FAMILY_NONE;
    }
    atexit(vera_release);
    *(volatile unsigned char *)0xD100 = 0x00;
    *(volatile unsigned char *)0xD101 = 0x00;
    *(volatile unsigned char *)0xD102 = 0x00;
    return id->family;
}

/*
 * vera_require() — fatal guard for programs that need the VeraX16 card.
 *
 * Prints an error and calls exit(1) when the card is absent.
 * Returns VERA_CARD_ID on success.
 */
static unsigned int vera_require(void)
{
    unsigned int id = vera_detect();
    if (!id) {
        printf("ERROR: VeraX16 PBI card not found ($D100 not responding).\n");
        printf("Launch with: -verax16 -verax16-rom vera_pbi_handler.rom\n");
        exit(1);
    }
    return id;
}

#endif /* VERA_DETECT_H */
