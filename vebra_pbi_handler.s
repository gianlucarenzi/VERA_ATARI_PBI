; ============================================================================
; vebra_pbi_handler.s - PBI Device Driver ROM for the VEBRA card
;
; VEBRA = Versatile Embedded Blitter Retro Adapter: the same board as the
; VeraX16 PBI card loaded with the blit-0.1 bitstream (fpga-vera/blit-0.1):
; a fixed 640x480 1 bpp screen, a gray desktop painted after power-on, a 2D
; blitter at $D11B-$D11D, no audio.  The ROM occupies $D800-$DFFF (2 KB) when
; the card is selected via the $D1FF PBI latch.
;
; Like vera_pbi_handler.s it implements no function: every CIO vector is a
; no-op.  All it does is INIT (cold/warm start):
;   - waits for the FPGA (probe: DCSEL 63 identity byte 'V' at $D109);
;   - checks the bitstream family (DCSEL 62 = 'BLIT'); a stock VERA, or no
;     card, gets three beeps from the console speaker and is left alone;
;   - waits for BUSY ($D11D bit 7) to clear: the desktop is painted by the
;     blitter right after power-on (2.3 ms);
;   - draws a small banner on the desktop: a white box with a black frame and
;     black text in a 6x8 font (5x7 glyph + 1 blank column/row):
;         VEBRA
;         VERSATILE EMBEDDED BLITTER RETRO ADAPTER
;         FW 0.1.2  IFACE 1  CAPS $7F        (read from the card)
;
; It touches no register but the address port, DATA0 and CTRL (DCSEL back to
; 0), and VRAM only inside the banner box.  Screen: layer 0 bitmap, 1 bpp,
; 80 bytes per row from VRAM $0000, bit 7 = leftmost pixel, palette index
; 0 = black, 1 = white (the power-on state of blit-0.1).  A warm start draws
; the banner again over whatever the screen holds.
;
; Atari PBI ROM header at $D800 (Earl Rice / ANTIC Magazine format):
;   $D800-$D801  Checksum word (optional, 0 here)
;   $D802        Revision byte
;   $D803        PBI ID byte 1: ALWAYS $80 (the OS scan checks this value; the
;                device bit selected through $D1FF is independent of it)
;   $D804        Device type / flags (unused)
;   $D805-$D807  JMP to low-level I/O handler
;   $D808-$D80A  JMP to interrupt handler
;   $D80B        PBI ID byte 2: ALWAYS $91
;   $D80C        CIO device name (ASCII); CIO matches it against PBI ROMs
;   $D80D-$D80E  OPEN  vector (handler address - 1)
;   $D80F-$D810  CLOSE vector
;   $D811-$D812  GET BYTE vector
;   $D813-$D814  PUT BYTE vector
;   $D815-$D816  GET STATUS vector
;   $D817-$D818  SPECIAL vector
;   $D819-$D81B  JMP to INIT handler (called at cold/warm start)
;   $D81C        Reserved ($00)
;
; VERA register base: $D100  (PBI_ADDR)
;
; (C) 2025-2026 RetroBit Lab
; Written by Gianluca Renzi <gianlucarenzi@eurek.it>
; ============================================================================

    .setcpu "6502"

    .include "vera_common.inc"
    .include "atari.inc"

; ============================================================================
; Zero Page scratchpad addresses
; ============================================================================

TMP_PTR_LO      = $CB                   ; string being drawn / appended
TMP_PTR_HI      = $CC
TMP0            = $CD
TMP1            = $CE
TMP2            = $CF

; The floating point registers FR0-FR1 ($D4-$E1): nothing uses them while the
; OS is starting, and the Math Pack is not in the ROM space while this card is
; selected anyway.
ROWN            = $D4                   ; pixel row of the text line (0-7)
ACC             = $D5                   ; bit stream: ink = 1, MSB first
NBITS           = $D6                   ; bits in ACC (0-7)
GLYPH           = $D7                   ; glyph row being shifted out
FNT_LO          = $D8                   ; pointer into the font
FNT_HI          = $D9
ADR_LO          = $DA                   ; VRAM address of the pixel row
ADR_HI          = $DB
ID_MAJOR        = $DC                   ; read from the card (identity)
ID_MINOR        = $DD
ID_BUILD        = $DE
ID_IFACE        = $DF
ID_CAPS         = $E0

; ============================================================================
; VEBRA constants
; ============================================================================

BLIT_CTRL       = PBI_ADDR+$1D          ; read: bit 7 = BUSY
BLIT_BUSY       = $80
DCSEL_FAMILY    = $7C                   ; CTRL for DCSEL 62: 'B','L','I','T'
DCSEL_IDENT     = $7E                   ; CTRL for DCSEL 63: 'V', major, minor, build
DCSEL_BLIT      = $7A                   ; CTRL for DCSEL 61: iface, caps, nregs, 0

; The banner box, in bytes (x) and pixel rows (y); 80 bytes per row.  Centred:
; 32 bytes = 256 pixels from x = 192, 58 rows from y = 211.  The text starts
; one byte inside the box (7 pixels from the frame, as on the right side).
BOX_X           = 24
BOX_W           = 32
BOX_Y           = 211
BOX_H           = 58
BOX_ADDR        = BOX_Y * 80 + BOX_X
TEXT_X          = BOX_X + 1
LINE1_Y         = BOX_Y + 10
LINE2_Y         = BOX_Y + 24
LINE3_Y         = BOX_Y + 40

.macro TEXTLINE str, ypos
    lda #<(str)
    sta TMP_PTR_LO
    lda #>(str)
    sta TMP_PTR_HI
    lda #<((ypos) * 80 + TEXT_X)
    sta ADR_LO
    lda #>((ypos) * 80 + TEXT_X)
    sta ADR_HI
    jsr DRAW_LINE
.endmacro

.macro APPEND str
    lda #<(str)
    sta TMP_PTR_LO
    lda #>(str)
    sta TMP_PTR_HI
    jsr APPEND_STR
.endmacro

    .segment "CODE"

    .word $0000
    .byte $00
    .byte $80                   ; ID byte 1 (fixed, not the $D1FF device bit)
    .byte $00

    jmp IOVECTOR
    jmp IRQVECTOR

    .byte $91
    .byte 'B'

    .word NONEED-1
    .word NONEED-1
    .word NONEED-1
    .word NONEED-1
    .word NONEED-1
    .word NONEED-1

    jmp INIT
    .byte $00

IOVECTOR:
    clc
    rts

; Called by the OS IRQ handler with this card selected, when $D1FF shows
; our bit.  IRQ_N is level-sensitive: the source must be removed here or the
; OS will re-enter forever.  ISR bits 3-0 (VSYNC, LINE, SPRCOL, BLIT) are all
; write-1-to-clear on this bitstream (there is no audio FIFO): acknowledge the
; enabled ones, leave the others for whoever polls them.
IRQVECTOR:
    lda VERA_ISR
    and VERA_IEN
    and #$0F
    sta VERA_ISR
    rts

PBI_INIT:
INIT:
    lda #0
    sta CRITIC

    lda PDVMSK
    ora SHPDVS
    sta PDVMSK

    jsr INIT_VEBRA_SCREEN
    rts

INIT_VEBRA_SCREEN:
    jsr WAIT_VEBRA
    bcc @VebraUp
    ; No VEBRA: do not touch a dead bus or the screen of another bitstream,
    ; but make the failure noticeable.  A colour on the ANTIC screen does not
    ; work: the OS re-initialises the colour shadows after the PBI INIT.  Use
    ; the console speaker instead (three ~120 ms beeps at ~1 kHz).
    jmp VEBRA_FAIL_BEEP
@VebraUp:
    jsr READ_IDENTITY
    jsr BUILD_INFO_LINE
    jsr DRAW_BOX
    TEXTLINE StrTitle, LINE1_Y
    TEXTLINE StrName, LINE2_Y
    TEXTLINE LBUFF, LINE3_Y
    rts

; Wait for the FPGA to finish configuring from flash (tens to hundreds of
; ms after power-on; the card has no reset input, only an internal POR), then
; check the bitstream and wait for the desktop.
; Probe = DCSEL 63 identity byte at $D109 ('V').  Do NOT probe by write/read
; of ADDR_L: an undriven bus can echo the last written value.
; Timeout ~0.3 s for each wait.  Returns C=0 if a VEBRA answered and is idle,
; C=1 otherwise; CTRL is back to DCSEL 0 whenever the bus answered.
WAIT_VEBRA:
    ldx #$FF
@Outer:
    ldy #$00
@Inner:
    lda #DCSEL_IDENT
    sta VERA_CTRL_REG
    lda VERA_DC_VIDEO           ; $D109 = 'V' in bank 63
    cmp #'V'
    beq @Found
    dey
    bne @Inner
    dex
    bne @Outer
    sec
    rts
@Found:
    lda #DCSEL_FAMILY           ; 'B','L','I','T' = the blit bitstreams
    sta VERA_CTRL_REG
    ldx #3
@Family:
    lda VERA_DC_VIDEO,x
    cmp StrBlit,x
    bne @NotBlit
    dex
    bpl @Family
    lda #VERA_DCSEL0
    sta VERA_CTRL_REG
    ldx #$FF
@BusyOuter:
    ldy #$00
@BusyInner:
    lda BLIT_CTRL               ; the power-on desktop is being painted
    and #BLIT_BUSY
    beq @Idle
    dey
    bne @BusyInner
    dex
    bne @BusyOuter
    sec                         ; BUSY never cleared
    rts
@Idle:
    clc
    rts
@NotBlit:
    lda #VERA_DCSEL0
    sta VERA_CTRL_REG
    sec
    rts

; Release (DCSEL 63) and interface (DCSEL 61) of the bitstream, into ZP.
READ_IDENTITY:
    lda #DCSEL_IDENT
    sta VERA_CTRL_REG
    lda VERA_DC_HSCALE          ; $D10A
    sta ID_MAJOR
    lda VERA_DC_VSCALE          ; $D10B
    sta ID_MINOR
    lda VERA_DC_BORDER          ; $D10C
    sta ID_BUILD
    lda #DCSEL_BLIT
    sta VERA_CTRL_REG
    lda VERA_DC_VIDEO           ; $D109
    sta ID_IFACE
    lda VERA_DC_HSCALE          ; $D10A
    sta ID_CAPS
    lda #VERA_DCSEL0
    sta VERA_CTRL_REG
    rts

; Three beeps on the console speaker (CONSOL bit 3, as the OS key click).
; ~1 kHz, ~120 ms each, ~100 ms apart; timing stretches a little with ANTIC
; DMA.  Uses A, X, Y, TMP0.
VEBRA_FAIL_BEEP:
    ldy #3
@beep:
    lda #120                    ; 120 periods of ~1 ms
    sta TMP0
@period:
    lda #$08
    sta CONSOL
    jsr BEEP_HALF
    lda #$00
    sta CONSOL
    jsr BEEP_HALF
    dec TMP0
    bne @period
    lda #200                    ; ~100 ms of silence
    sta TMP0
@gap:
    jsr BEEP_HALF
    dec TMP0
    bne @gap
    dey
    bne @beep
    rts

BEEP_HALF:                      ; ~0.5 ms at 1.79 MHz
    ldx #180
@d: dex
    bne @d
    rts

; ----------------------------------------------------------------------------
; The info line is built in LBUFF ($0580, the floating point line buffer),
; NUL terminated: "FW m.n.b  IFACE i  CAPS $cc".  X is the index into it.
; ----------------------------------------------------------------------------
BUILD_INFO_LINE:
    ldx #0
    APPEND StrFw
    lda ID_MAJOR
    jsr APPEND_DEC
    lda #'.'
    jsr PUTCH
    lda ID_MINOR
    jsr APPEND_DEC
    lda #'.'
    jsr PUTCH
    lda ID_BUILD
    jsr APPEND_DEC
    APPEND StrIface
    lda ID_IFACE
    jsr APPEND_DEC
    APPEND StrCaps
    lda ID_CAPS
    jsr APPEND_HEX
    lda #0
    sta LBUFF,x
    rts

APPEND_STR:                     ; append the string at TMP_PTR
    ldy #0
@Loop:
    lda (TMP_PTR_LO),y
    beq @Done
    sta LBUFF,x
    inx
    iny
    bne @Loop
@Done:
    rts

APPEND_DEC:                     ; A = 0-255, decimal without leading zeros
    ldy #0
@Hundreds:
    cmp #100
    bcc @HundredsDone
    sbc #100                    ; carry is set
    iny
    bne @Hundreds
@HundredsDone:
    sty TMP0
    ldy #0
@Tens:
    cmp #10
    bcc @TensDone
    sbc #10
    iny
    bne @Tens
@TensDone:
    sty TMP1
    sta TMP2
    lda TMP0
    beq @NoHundreds
    jsr PUTDIGIT
    jmp @PutTens                ; a hundreds digit forces the tens digit
@NoHundreds:
    lda TMP1
    beq @PutOnes
@PutTens:
    lda TMP1
    jsr PUTDIGIT
@PutOnes:
    lda TMP2
    jmp PUTDIGIT

APPEND_HEX:                     ; A = byte, two hex digits
    pha
    lsr a
    lsr a
    lsr a
    lsr a
    jsr @Nibble
    pla
    and #$0F
@Nibble:
    cmp #10
    bcc @Digit
    adc #('A' - 10 - 1)         ; carry is set
    jmp PUTCH
@Digit:
    adc #'0'                    ; carry is clear
    jmp PUTCH

PUTDIGIT:                       ; A = 0-9
    clc
    adc #'0'
PUTCH:                          ; append A to LBUFF at X
    sta LBUFF,x
    inx
    rts

; ----------------------------------------------------------------------------
; The banner box: white (1 bits), 1 pixel black frame.  ADDR_H is set once:
; auto-increment by 1, bit 16 = 0.
; ----------------------------------------------------------------------------
DRAW_BOX:
    lda #VERA_INC1
    sta VERA_ADDR_H
    lda #<BOX_ADDR
    sta ADR_LO
    lda #>BOX_ADDR
    sta ADR_HI
    lda #0
    sta TMP0                    ; box row
@Row:
    lda ADR_LO
    sta VERA_ADDR_L
    lda ADR_HI
    sta VERA_ADDR_M
    lda TMP0
    beq @Edge                   ; top row: all frame
    cmp #(BOX_H - 1)
    beq @Edge                   ; bottom row: all frame
    lda #$7F                    ; left frame pixel
    sta VERA_DATA0
    lda #$FF
    ldx #(BOX_W - 2)
@Middle:
    sta VERA_DATA0
    dex
    bne @Middle
    lda #$FE                    ; right frame pixel
    sta VERA_DATA0
    jmp @Next
@Edge:
    lda #$00
    ldx #BOX_W
@Frame:
    sta VERA_DATA0
    dex
    bne @Frame
@Next:
    jsr NEXT_ROW
    inc TMP0
    lda TMP0
    cmp #BOX_H
    bne @Row
    rts

NEXT_ROW:                       ; ADR += 80, the next pixel row
    clc
    lda ADR_LO
    adc #80
    sta ADR_LO
    bcc @Done
    inc ADR_HI
@Done:
    rts

; ----------------------------------------------------------------------------
; One line of text: the string at TMP_PTR, its first pixel row at ADR (byte
; aligned), 8 pixel rows.
; ----------------------------------------------------------------------------
DRAW_LINE:
    lda #0
    sta ROWN
@Row:
    lda ADR_LO
    sta VERA_ADDR_L
    lda ADR_HI
    sta VERA_ADDR_M
    jsr STREAM_ROW
    jsr NEXT_ROW
    inc ROWN
    lda ROWN
    cmp #8
    bne @Row
    rts

; One pixel row of the string, written left to right with the address
; auto-increment.  Each character is 6 pixels wide, so the pixels are packed
; as a bit stream: ink bits are shifted into ACC and every 8 bits a byte goes
; out, inverted (ink = 0 on the white box).  No read-modify-write, no row
; buffer.  Characters $20-$5F; lowercase draws as uppercase.
STREAM_ROW:
    lda #0
    sta ACC
    sta NBITS
    sta TMP1                    ; index into the string
@Char:
    ldy TMP1
    lda (TMP_PTR_LO),y
    beq @End
    inc TMP1
    cmp #$60
    bcc @Upper
    and #$5F
@Upper:
    sec
    sbc #$20
    and #$3F                    ; glyph number 0-63
    pha
    asl a
    asl a
    asl a                       ; (number & 31) * 8
    clc
    adc ROWN
    tay                         ; + the pixel row
    pla
    lsr a
    lsr a
    lsr a
    lsr a
    lsr a                       ; 0 = FontLow, 1 = FontHigh (256 bytes on)
    clc
    adc #>FontLow
    sta FNT_HI
    lda #<FontLow
    sta FNT_LO
    lda (FNT_LO),y
    sta GLYPH
    ldx #6                      ; 5 glyph pixels + 1 blank
@Bit:
    asl GLYPH                   ; C = pixel
    rol ACC
    inc NBITS
    lda NBITS
    cmp #8
    bne @NextBit
    lda ACC
    eor #$FF
    sta VERA_DATA0
    lda #0
    sta ACC
    sta NBITS
@NextBit:
    dex
    bne @Bit
    jmp @Char
@End:
    lda NBITS
    beq @Done                   ; ended on a byte boundary
@Pad:                           ; complete the last byte with blank pixels
    asl ACC
    inc NBITS
    lda NBITS
    cmp #8
    bne @Pad
    lda ACC
    eor #$FF
    sta VERA_DATA0
@Done:
    rts

NONEED:
    lda #$00
    sta CRITIC
    ldy #1
    sec
    rts                         ; the OS deselects the card ($D1FF) after the call

StrBlit:
    .byte "BLIT"                ; DCSEL 62
StrTitle:
    .asciiz "VEBRA"
StrName:
    .asciiz "VERSATILE EMBEDDED BLITTER RETRO ADAPTER"
StrFw:
    .asciiz "FW "
StrIface:
    .asciiz "  IFACE "
StrCaps:
    .asciiz "  CAPS $"

; Font 6x8: ASCII $20-$5F, 8 bytes per character, one byte per pixel row.  The
; glyph is 5x7 in bits 7-3 of rows 0-6; bits 2-0 and row 7 are blank (bit 2 is
; the space between characters, the stream takes bits 7-2).  FontHigh follows
; FontLow without a gap: the string routine relies on it.
FontLow:
    .byte $00,$00,$00,$00,$00,$00,$00,$00  ; $20 (space)
    .byte $20,$20,$20,$20,$20,$00,$20,$00  ; $21 !
    .byte $50,$50,$50,$00,$00,$00,$00,$00  ; $22 "
    .byte $50,$50,$F8,$50,$F8,$50,$50,$00  ; $23 #
    .byte $20,$78,$A0,$70,$28,$F0,$20,$00  ; $24 $
    .byte $C0,$C8,$10,$20,$40,$98,$18,$00  ; $25 %
    .byte $60,$90,$A0,$40,$A8,$90,$68,$00  ; $26 &
    .byte $20,$20,$40,$00,$00,$00,$00,$00  ; $27 '
    .byte $10,$20,$40,$40,$40,$20,$10,$00  ; $28 (
    .byte $40,$20,$10,$10,$10,$20,$40,$00  ; $29 )
    .byte $00,$20,$A8,$70,$A8,$20,$00,$00  ; $2A *
    .byte $00,$20,$20,$F8,$20,$20,$00,$00  ; $2B +
    .byte $00,$00,$00,$00,$60,$20,$40,$00  ; $2C ,
    .byte $00,$00,$00,$F8,$00,$00,$00,$00  ; $2D -
    .byte $00,$00,$00,$00,$00,$60,$60,$00  ; $2E .
    .byte $00,$08,$10,$20,$40,$80,$00,$00  ; $2F /
    .byte $70,$88,$98,$A8,$C8,$88,$70,$00  ; $30 0
    .byte $20,$60,$20,$20,$20,$20,$70,$00  ; $31 1
    .byte $70,$88,$08,$10,$20,$40,$F8,$00  ; $32 2
    .byte $F8,$10,$20,$10,$08,$88,$70,$00  ; $33 3
    .byte $10,$30,$50,$90,$F8,$10,$10,$00  ; $34 4
    .byte $F8,$80,$F0,$08,$08,$88,$70,$00  ; $35 5
    .byte $30,$40,$80,$F0,$88,$88,$70,$00  ; $36 6
    .byte $F8,$08,$10,$20,$40,$40,$40,$00  ; $37 7
    .byte $70,$88,$88,$70,$88,$88,$70,$00  ; $38 8
    .byte $70,$88,$88,$78,$08,$10,$60,$00  ; $39 9
    .byte $00,$60,$60,$00,$60,$60,$00,$00  ; $3A :
    .byte $00,$60,$60,$00,$60,$20,$40,$00  ; $3B ;
    .byte $10,$20,$40,$80,$40,$20,$10,$00  ; $3C <
    .byte $00,$00,$F8,$00,$F8,$00,$00,$00  ; $3D =
    .byte $40,$20,$10,$08,$10,$20,$40,$00  ; $3E >
    .byte $70,$88,$08,$10,$20,$00,$20,$00  ; $3F ?
FontHigh:
    .byte $70,$88,$B8,$A8,$B8,$80,$70,$00  ; $40 @
    .byte $70,$88,$88,$F8,$88,$88,$88,$00  ; $41 A
    .byte $F0,$88,$88,$F0,$88,$88,$F0,$00  ; $42 B
    .byte $70,$88,$80,$80,$80,$88,$70,$00  ; $43 C
    .byte $E0,$90,$88,$88,$88,$90,$E0,$00  ; $44 D
    .byte $F8,$80,$80,$F0,$80,$80,$F8,$00  ; $45 E
    .byte $F8,$80,$80,$F0,$80,$80,$80,$00  ; $46 F
    .byte $70,$88,$80,$B8,$88,$88,$78,$00  ; $47 G
    .byte $88,$88,$88,$F8,$88,$88,$88,$00  ; $48 H
    .byte $70,$20,$20,$20,$20,$20,$70,$00  ; $49 I
    .byte $38,$10,$10,$10,$10,$90,$60,$00  ; $4A J
    .byte $88,$90,$A0,$C0,$A0,$90,$88,$00  ; $4B K
    .byte $80,$80,$80,$80,$80,$80,$F8,$00  ; $4C L
    .byte $88,$D8,$A8,$A8,$88,$88,$88,$00  ; $4D M
    .byte $88,$88,$C8,$A8,$98,$88,$88,$00  ; $4E N
    .byte $70,$88,$88,$88,$88,$88,$70,$00  ; $4F O
    .byte $F0,$88,$88,$F0,$80,$80,$80,$00  ; $50 P
    .byte $70,$88,$88,$88,$A8,$90,$68,$00  ; $51 Q
    .byte $F0,$88,$88,$F0,$A0,$90,$88,$00  ; $52 R
    .byte $78,$80,$80,$70,$08,$08,$F0,$00  ; $53 S
    .byte $F8,$20,$20,$20,$20,$20,$20,$00  ; $54 T
    .byte $88,$88,$88,$88,$88,$88,$70,$00  ; $55 U
    .byte $88,$88,$88,$88,$88,$50,$20,$00  ; $56 V
    .byte $88,$88,$88,$A8,$A8,$D8,$88,$00  ; $57 W
    .byte $88,$88,$50,$20,$50,$88,$88,$00  ; $58 X
    .byte $88,$88,$50,$20,$20,$20,$20,$00  ; $59 Y
    .byte $F8,$08,$10,$20,$40,$80,$F8,$00  ; $5A Z
    .byte $70,$40,$40,$40,$40,$40,$70,$00  ; $5B [
    .byte $00,$80,$40,$20,$10,$08,$00,$00  ; $5C \
    .byte $70,$10,$10,$10,$10,$10,$70,$00  ; $5D ]
    .byte $20,$50,$88,$00,$00,$00,$00,$00  ; $5E ^
    .byte $00,$00,$00,$00,$00,$00,$F8,$00  ; $5F _
