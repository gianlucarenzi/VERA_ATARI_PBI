; qd_box.s - TEXT_BOX: a box framed with the pen and erased with the background pattern, with the text of the port wrapped inside it.
;
; TEXT_BOX box n chars
;   box    the rectangle (T L B R, 16 bit): the frame is drawn with the pen inside it, the inside is erased with the
;          background pattern (mode COPY)
;   n8     how many characters follow (0..255)
;   chars  the text: in the font, face and mode of the port; words wrap at spaces, a carriage return (13) ends the line,
;          a word longer than the line is broken between characters.  The text is clipped to the inside of the frame
;          (the box inset by the pen size) and to the clip of the port.  The pen ends where the last character moved it.
; The work area is part of the shape tables (the ellipse insets): their two "which shape" tags are made invalid, so
; the next oval or round rectangle builds its table again.  The text is buffered in the VRAM scratch, at SCR + 128.

.equ TB_SAVE,  0x100        ; 33 words: the clip of the port during the text (32) and its count
.equ TB_CLIP,  0x121        ; 32 words: the clip of the port cut to the inside of the box
.equ TB_BOX,   0x141        ; 16 words of state; offsets below
.equ TB_EXT,   0x151        ; one more word: the character in hand
.equ TB_T,     0            ; the box
.equ TB_L,     1
.equ TB_B,     2
.equ TB_R,     3
.equ TB_IT,    4            ; the inside of the frame: top, left, bottom, right
.equ TB_IL,    5
.equ TB_IB,    6
.equ TB_IR,    7
.equ TB_BASE,  8            ; the baseline of the line being drawn
.equ TB_N,     9            ; characters of the text
.equ TB_I,     10           ; the next character (the word under measure, or the word being drawn)
.equ TB_J,     11           ; the first character after the word
.equ TB_W,     12           ; the width of the word
.equ TB_BL,    13           ; the VRAM address of the buffered text: lo16, bit 16
.equ TB_BH,    14
.equ TB_CW,    15           ; a character width
.equ TB_CH,    0            ; TB_EXT: the character in hand

; TB_GETCH: r0 = the index of a character of the buffered text; r0 = its byte.  r15 = 0.
tb_getch:
        LI r13, #TB_BOX
        LD r1, [r13+TB_BL]
        LD r2, [r13+TB_BH]
        CLR r15
        ADD r1, r0
        ADC r2, r15
        VSEEK0 r1, r2
        IN r0, VRD
        RET

h_text_box:
        GETRECT RECT
        RD8 r0
        LI r13, #TB_BOX
        ST r0, [r13+TB_N]
        LDA r0, RECT+0              ; the box in the state (RECT is the stream's T L B R)
        ST r0, [r13+TB_T]
        LDA r0, RECT+1
        ST r0, [r13+TB_L]
        LDA r0, RECT+2
        ST r0, [r13+TB_B]
        LDA r0, RECT+3
        ST r0, [r13+TB_R]
        LI r8, #0xFFFF              ; the shape tables are the work area: make their tags rebuild them
        STA r8, IT_OW0
        STA r8, IT_OW1
        ; the text goes to the VRAM scratch at SCR + 128 (the pattern table and the glyph cell use the start of it)
        LDA r0, SCR_L
        LDA r1, SCR_H
        CLR r15
        LDI r2, #128
        ADD r0, r2
        ADC r1, r15
        AND r1, #1
        ST r0, [r13+TB_BL]
        ST r1, [r13+TB_BH]
        LD r2, [r13+TB_N]
        TST r2, r2
        BEQ tb_buffered
        VSEEK1 r0, r1
tb_rd:  RD8 r0
        OUT VWR, r0
        DEC r2
        BNE tb_rd
tb_buffered:
        ; the box: erased with the background pattern, then its frame with the pen
        LDI r0, #BKPAT
        STA r0, PL_PAT
        CLR r0
        STA r0, PL_MODE
        LOADRECT RECT
        CALL paint_local
        CALL frame_rect_local
        ; the inside of the frame: the box inset by the pen size (0 when the pen is less than 1)
        LDA r4, PNSZ_H
        LDA r5, PNSZ_V
        CLR r15
        MAXS r4, r15
        MAXS r5, r15
        LDA r0, RECT+0
        ADD r0, r5
        LDA r1, RECT+1
        ADD r1, r4
        LDA r2, RECT+2
        SUB r2, r5
        LDA r3, RECT+3
        SUB r3, r4
        LI r13, #TB_BOX
        ST r0, [r13+TB_IT]
        ST r1, [r13+TB_IL]
        ST r2, [r13+TB_IB]
        ST r3, [r13+TB_IR]
        CMP r1, r3
        JGE tb_fin                  ; empty inside
        CMP r0, r2
        JGE tb_fin
        LDA r0, FONT_OK
        TST r0, r0
        JEQ tb_fin
        LD r0, [r13+TB_N]
        TST r0, r0
        JEQ tb_fin
        ; save the port clip
        LDA r0, NCLIP
        LI r8, #TB_SAVE+32
        ST r0, [r8+0]
        LDI r8, #CLIP
        LI r9, #TB_SAVE
        LDI r10, #32
tb_sv:  LD r0, [r8+0]
        ST r0, [r9+0]
        INC r8
        INC r9
        DEC r10
        BNE tb_sv
        ; cut the clip to the inside of the box: the rectangles of the port inside it go to TB_CLIP
        LDI r8, #CLIP
        LI r9, #TB_CLIP
        LI r13, #TB_BOX
        LDA r10, NCLIP
        CLR r4
        TST r10, r10
        BEQ tb_noclip
tb_il:  LD r0, [r8+0]
        LD r1, [r8+1]
        LD r2, [r8+2]
        LD r3, [r8+3]
        LD r5, [r13+TB_IT]
        MAXS r0, r5
        LD r5, [r13+TB_IL]
        MAXS r1, r5
        LD r5, [r13+TB_IB]
        MINS r2, r5
        LD r5, [r13+TB_IR]
        MINS r3, r5
        CMP r1, r3
        BGE tb_in
        CMP r0, r2
        BGE tb_in
        ST r0, [r9+0]
        ST r1, [r9+1]
        ST r2, [r9+2]
        ST r3, [r9+3]
        ADD r9, #4
        INC r4
tb_in:  ADD r8, #4
        DEC r10
        BNE tb_il
tb_noclip:
        TST r4, r4
        JEQ tb_fin                  ; nothing of the box is visible: no text, the clip is as it was
        STA r4, NCLIP
        LDI r8, #CLIP
        LI r9, #TB_CLIP
        MOV r10, r4
        SHL r10, #2
tb_ic:  LD r0, [r9+0]
        ST r0, [r8+0]
        INC r8
        INC r9
        DEC r10
        BNE tb_ic
        ; the first line: baseline = inside top + ascent
        LI r13, #TB_BOX
        LDA r0, FT_A
        LD r1, [r13+TB_IT]
        ADD r1, r0
        ST r1, [r13+TB_BASE]
        CLR r0
        ST r0, [r13+TB_I]
tb_line:
        ; stop when the top of the line (baseline - ascent) is at or below the bottom of the inside
        LI r13, #TB_BOX
        LD r0, [r13+TB_BASE]
        LDA r1, FT_A
        SUB r0, r1
        LD r1, [r13+TB_IB]
        CMP r0, r1
        JGE tb_textdone
        LD r0, [r13+TB_IL]
        STA r0, PNLOC_H
        LD r0, [r13+TB_BASE]
        STA r0, PNLOC_V
        CALL tx_prep                ; the row of the fast path is the row of this line
tb_ch:
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        LD r1, [r13+TB_N]
        CMP r0, r1
        JGE tb_textdone
        CALL tb_getch               ; the character at i
        LI r12, #TB_EXT
        ST r0, [r12+TB_CH]
        LDI r1, #13
        CMP r0, r1
        BNE tb_sp
        LI r13, #TB_BOX             ; carriage return: the next line
        LD r0, [r13+TB_I]
        INC r0
        ST r0, [r13+TB_I]
        JMP tb_nextline
tb_sp:  LDI r1, #32
        CMP r0, r1
        BNE tb_word
        CALL draw_char              ; a space: drawn, the pen moves by its advance
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        INC r0
        ST r0, [r13+TB_I]
        JMP tb_ch
tb_word:
        ; measure the word from i: J = its end, W = its width
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        ST r0, [r13+TB_J]
        CLR r0
        ST r0, [r13+TB_W]
tb_meas:
        LI r13, #TB_BOX
        LD r0, [r13+TB_J]
        LD r1, [r13+TB_N]
        CMP r0, r1
        BGE tb_measdone
        CALL tb_getch               ; the character at j
        LDI r1, #32
        CMP r0, r1
        BEQ tb_measdone
        LDI r1, #13
        CMP r0, r1
        BEQ tb_measdone
        CALL char_width
        LI r13, #TB_BOX
        LD r1, [r13+TB_W]
        ADD r1, r0
        ST r1, [r13+TB_W]
        LD r0, [r13+TB_J]
        INC r0
        ST r0, [r13+TB_J]
        B tb_meas
tb_measdone:
        ; does it fit on the line?  pen + W <= inside right
        LI r13, #TB_BOX
        LDA r0, PNLOC_H
        LD r1, [r13+TB_W]
        ADD r0, r1
        LD r1, [r13+TB_IR]
        CMP r0, r1
        BLE tb_fits
        LDA r0, PNLOC_H             ; it does not fit: the whole word goes to the next line, but at the start of a line...
        LD r1, [r13+TB_IL]
        CMP r0, r1
        BNE tb_nextline
tb_break:
        ; ... a word longer than the line is broken: the characters that fit; the first one is drawn anyway
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        LD r1, [r13+TB_J]
        CMP r0, r1
        BGE tb_nextline
        CALL tb_getch
        LI r12, #TB_EXT
        ST r0, [r12+TB_CH]
        CALL char_width
        LI r13, #TB_BOX
        ST r0, [r13+TB_CW]
        LDA r1, PNLOC_H
        ADD r1, r0
        LD r2, [r13+TB_IR]
        CMP r1, r2
        BLE tb_br1
        LDA r1, PNLOC_H
        LD r2, [r13+TB_IL]
        CMP r1, r2
        BEQ tb_br1
        JMP tb_nextline
tb_br1: LI r12, #TB_EXT
        LD r0, [r12+TB_CH]
        CALL draw_char
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        INC r0
        ST r0, [r13+TB_I]
        B tb_break
tb_fits:
        ; draw the word: the characters i .. j - 1
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        LD r1, [r13+TB_J]
        CMP r0, r1
        BGE tb_ch
        CALL tb_getch
        CALL draw_char
        LI r13, #TB_BOX
        LD r0, [r13+TB_I]
        INC r0
        ST r0, [r13+TB_I]
        B tb_fits
tb_nextline:
        LI r13, #TB_BOX
        LD r0, [r13+TB_BASE]
        LDA r1, FT_H
        ADD r0, r1
        ST r0, [r13+TB_BASE]
        JMP tb_line
tb_textdone:
        ; put the clip of the port back
        LI r8, #TB_SAVE+32
        LD r0, [r8+0]
        STA r0, NCLIP
        LDI r8, #CLIP
        LI r9, #TB_SAVE
        LDI r10, #32
tb_rs:  LD r0, [r9+0]
        ST r0, [r8+0]
        INC r8
        INC r9
        DEC r10
        BNE tb_rs
tb_fin: JMP main
