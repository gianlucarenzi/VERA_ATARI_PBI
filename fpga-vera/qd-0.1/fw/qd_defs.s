; qd_defs.s - data memory map, constants and macros of the QDE firmware.
;
; Data memory: 512 words.  The first 256 are reached with LDA / STA (absolute); the
; routines address tables with LD / ST and a base register.

; ---- temporaries of the command handlers (they live for one command)
.equ T0,        0x00
.equ T1,        0x01
.equ T2,        0x02
.equ T3,        0x03
.equ T4,        0x04
.equ T5,        0x05
.equ T6,        0x06
.equ T7,        0x07
.equ T8,        0x08
.equ T9,        0x09
.equ T10,       0x0A
.equ T11,       0x0B
.equ T12,       0x0C
.equ T13,       0x0D
.equ T14,       0x0E
.equ T15,       0x0F

; ---- the GrafPort: PORT_WORDS words, saved / loaded as a block (SET_PORT, SAVE_PORT)
.equ PORT,      0x10
.equ BM_L,      0x10    ; VRAM address of row 0 of the bitmap, bits 15:0
.equ BM_H,      0x11    ; bit 16
.equ ROWB,      0x12    ; bytes per row
.equ BND_T,     0x13    ; bounds (local coordinates of the pixels)
.equ BND_L,     0x14
.equ BND_B,     0x15
.equ BND_R,     0x16
.equ NCLIP,     0x17
.equ CLIP,      0x18    ; 8 rectangles T L B R: 0x18 .. 0x37
.equ PNLOC_H,   0x38
.equ PNLOC_V,   0x39
.equ PNSZ_H,    0x3A
.equ PNSZ_V,    0x3B
.equ PNMODE,    0x3C
.equ TXFACE,    0x3D
.equ TXMODE,    0x3E
.equ FONT_L,    0x3F    ; VRAM address of the font block, bits 15:0
.equ FONT_H,    0x40    ; bit 16
.equ FONT_OK,   0x41    ; 1 when a font is set
.equ PNPAT,     0x44    ; pen pattern: 8 words, one byte each
.equ BKPAT,     0x4C    ; background pattern
.equ PORT_END,  0x54
.equ PORT_WORDS, 0x44   ; PORT_END - PORT

; ---- the font in use (decoded from the block in the VRAM by TEXT_FONT)
.equ FT_H,      0x58    ; height
.equ FT_A,      0x59    ; ascent
.equ FT_FIRST,  0x5A
.equ FT_LAST,   0x5B
.equ FT_RB,     0x5C    ; bytes per glyph row
.equ FT_WT_L,   0x5D    ; VRAM address of the advance table
.equ FT_WT_H,   0x5E
.equ FT_BI_L,   0x5F    ; VRAM address of the first glyph
.equ FT_BI_H,   0x60

; ---- engine globals
.equ SCR_L,     0x64    ; VRAM scratch (8 aligned): pattern table, glyph cell
.equ SCR_H,     0x65
.equ HOME_L,    0x66    ; where the current port is saved
.equ HOME_H,    0x67
.equ HOME_OK,   0x68
.equ BUF_L,     0x69    ; VRAM buffer for CopyBits from RAM
.equ BUF_H,     0x6A
.equ PL_PAT,    0x6B    ; paint_local: DM address of the 8 word pattern
.equ PL_MODE,   0x6C    ; paint_local: mode
.equ PL_KIND,   0x6D    ; 0: the pattern is a constant byte, 1: a table
.equ RECT,      0x70    ; a rectangle in use (4 words)
.equ RECT2,     0x74
.equ RECT3,     0x78
.equ PIECES,    0x80    ; up to 8 rectangles (copy bits): 0x80 .. 0x9F
.equ CPAT_BLACK, 0xA0   ; 8 words 255
.equ CPAT_WHITE, 0xA8   ; 8 words 0 (data memory starts at zero)
; copy_bits working variables 0xB0 .. 0xCF
.equ SB_L,      0xB0    ; the source bitmap: VRAM address (lo16, bit 16), bytes per row, bounds T L B R
.equ SB_H,      0xB1
.equ SB_RB,     0xB2
.equ SB_BT,     0xB3
.equ SB_BL,     0xB4
.equ SB_BB,     0xB5
.equ SB_BR,     0xB6
.equ SR_T,      0xB7    ; the source rectangle
.equ SR_L,      0xB8
.equ SR_B,      0xB9
.equ SR_R,      0xBA
.equ DR_T,      0xBB    ; the destination rectangle
.equ DR_L,      0xBC
.equ DR_B,      0xBD
.equ DR_R,      0xBE
.equ CB_MODE,   0xBF
.equ CB_DXS,    0xC0
.equ CB_DYS,    0xC1
.equ CB_N,      0xC2
.equ CB_USED,   0xC3
.equ CB_DH,     0xC4
.equ CB_DV,     0xC5
.equ AV_T,      0xC6
.equ AV_L,      0xC7
.equ AV_B,      0xC8
.equ AV_R,      0xC9
.equ CB_I,      0xCA
.equ CB_K,      0xCB
.equ GF_OK,      0xCC    ; glyph fast path of draw_char (tx_prep sets it once per DRAW_CHAR / DRAW_STRING):
.equ GF_ECL,     0xCD    ;   1 = the cells of this command go straight to the blitter; the one clip rectangle
.equ GF_ECR,     0xCE    ;   inside the bounds: left, right; VRAM address of the row of cells; ROP; bytes of a glyph
.equ GF_DL,      0xCF
.equ GF_DH,      0xDC
.equ GF_ROP,     0xDD
.equ GF_GSZ,     0xDE
.equ STR_N,     0xDA    ; draw_string / string_width: characters left
.equ STR_W,     0xDB    ; string_width: the sum
.equ IT_OW0,     0xF0    ; ellipse tables: the shape each slot holds (ow, oh; ow = 0: none yet)
.equ IT_OH0,     0xF1
.equ IT_OW1,     0xF2
.equ IT_OH1,     0xF3
.equ RS_OW,      0xF4   ; round_shape variables
.equ RS_OH,      0xF5
.equ RS_IW,      0xF6
.equ RS_IH,      0xF7
.equ RS_OP,      0xF8
.equ RS_Y,       0xF9
.equ RS_HI,      0xFA
.equ RS_OL,      0xFB
.equ RS_ORR,     0xFC
.equ RS_IL,      0xFD
.equ RS_IR,      0xFE
.equ RX_PTR,     0xFF   ; extent: the rectangle in use
.equ IT_TAB,     0x100  ; 2 tables of 128 insets (data memory 0x100 .. 0x1FF)
.equ REST_N,    0xDF    ; rect_sub: the number of rectangles it left in REST
.equ REST,      0xE0    ; 4 rectangles: 0xE0 .. 0xEF
.equ LN_X,      0xD0    ; line: the current point, the end, deltas, steps, error
.equ LN_Y,      0xD1
.equ LN_X1,     0xD2
.equ LN_Y1,     0xD3
.equ LN_DX,     0xD4
.equ LN_DY,     0xD5
.equ LN_SX,     0xD6
.equ LN_SY,     0xD7
.equ LN_ERR,    0xD8

; ---- the blitter registers (index in the window)
.equ B_DST,     0x00
.equ B_DPITCH,  0x08
.equ B_WM1,     0x0C
.equ B_ROP,     0x10
.equ B_PHASE,   0x16

; ---- default values
.equ DEF_SCR_L,  0xF800     ; scratch at VRAM $1F800
.equ DEF_SCR_H,  1
.equ DEF_BUF_L,  0xF000     ; copy-from-RAM buffer at $1F000 (2 KB)
.equ DEF_BUF_H,  1

; ---- macros
.macro RD16 r
    INW \r, GETB
.endm
.macro RD8 r
    IN \r, GETB
.endm
.macro WR16 r
    OUTW PUTB, \r
.endm
.macro WR8 r
    OUT PUTB, \r
.endm
; read a rectangle (T L B R, 16 bit each) from the command stream to data memory d .. d+3
.macro GETRECT d
    INW r0, GETB
    STA r0, \d
    INW r0, GETB
    STA r0, \d+1
    INW r0, GETB
    STA r0, \d+2
    INW r0, GETB
    STA r0, \d+3
.endm
; seek the VRAM unit to (lo, hi bit) with the increment +1; clobbers hi
.macro VSEEK1 lo, hi
    OUT VAL, \lo
    AND \hi, #1
    ADD \hi, #2
    OUT VAH, \hi
.endm
; seek with no increment
.macro VSEEK0 lo, hi
    OUT VAL, \lo
    AND \hi, #1
    OUT VAH, \hi
.endm
; t = rotl8(v, s) ; v: byte, s: register with the count; t temp.  result in v (byte)
.macro ROTL8 v, s, t
    ZEXT \v
    MOV \t, \v
    SWAP \t
    OR \t, \v
    SHL \t, \s
    SHR \t, #8
    MOV \v, \t
.endm
; blitter window: index
.macro BSET n, t
    LDI \t, #\n
    OUT BIDX, \t
.endm
