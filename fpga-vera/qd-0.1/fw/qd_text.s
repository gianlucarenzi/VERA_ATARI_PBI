; qd_text.s - text.  A font is a block in the VRAM:
;     +0 height  +1 ascent  +2 first char  +3 last char  +4 bytes per glyph row (1 or 2)  +5..+7 0
;     +8 advance width of each char first..last (n = last - first + 1 bytes)
;     +8+n the glyph bitmaps: n glyphs of height * rowbytes bytes, leftmost pixel = bit 7
; A glyph is drawn as a CopyBits of its bitmap; bold and italic build the cell in the scratch area first.

; TEXT_FONT lo16 hi8: select the font whose block is there (hi8 = 255: no font)
h_text_font:
        RD16 r0
        RD8 r1
        LDI r2, #255
        CMP r1, r2
        BNE tf_set
        CLR r2
        STA r2, FONT_OK
        JMP main
tf_set: STA r0, FONT_L
        STA r1, FONT_H
        LDI r2, #1
        STA r2, FONT_OK
        CALL font_load
        JMP main

h_text_face:
        RD8 r0
        STA r0, TXFACE
        JMP main
h_text_mode:
        RD8 r0
        STA r0, TXMODE
        JMP main

; font_load: decode the header of the font at FONT_L / FONT_H
font_load:
        LDA r0, FONT_L
        LDA r1, FONT_H
        VSEEK1 r0, r1
        IN r2, VRD
        STA r2, FT_H
        IN r2, VRD
        STA r2, FT_A
        IN r3, VRD
        STA r3, FT_FIRST
        IN r4, VRD
        STA r4, FT_LAST
        IN r2, VRD
        STA r2, FT_RB
        CLR r15
        LDA r0, FONT_L
        LDA r1, FONT_H
        ADD r0, #8
        ADC r1, r15
        STA r0, FT_WT_L
        STA r1, FT_WT_H
        SUB r4, r3
        INC r4                      ; n
        ADD r0, r4
        ADC r1, r15
        STA r0, FT_BI_L
        STA r1, FT_BI_H
        RET

; char_width: r0 = char -> r0 = its advance (+1 when bold), 0 when the font has no such glyph
char_width:
        LDA r1, FONT_OK
        TST r1, r1
        BEQ cwz
        LDA r1, FT_FIRST
        CMP r0, r1
        BLT cwz
        LDA r2, FT_LAST
        CMP r0, r2
        BGT cwz
        SUB r0, r1
        LDA r3, FT_WT_L
        LDA r4, FT_WT_H
        ADD r3, r0
        CLR r15
        ADC r4, r15
        VSEEK0 r3, r4
        IN r0, VRD
        LDA r1, TXFACE
        AND r1, #1
        ADD r0, r1
        RET
cwz:    CLR r0
        RET

h_char_width:
        RD8 r0
        CALL char_width
        WR16 r0
        JMP main

h_string_width:
        RD8 r0
        STA r0, STR_N
        CLR r0
        STA r0, STR_W
sw_l:   LDA r0, STR_N
        TST r0, r0
        JEQ sw_d
        DEC r0
        STA r0, STR_N
        RD8 r0
        CALL char_width
        LDA r1, STR_W
        ADD r1, r0
        STA r1, STR_W
        B sw_l
sw_d:   LDA r0, STR_W
        WR16 r0
        JMP main

h_draw_string:
        RD8 r0
        STA r0, STR_N
ds_l:   LDA r0, STR_N
        TST r0, r0
        JEQ main
        DEC r0
        STA r0, STR_N
        RD8 r0
        CALL draw_char
        B ds_l

h_draw_char:
        RD8 r0
        CALL draw_char
        JMP main

; draw_char: r0 = char; the pen moves by its advance.  Nothing happens when the font has no such glyph.
draw_char:
        LDA r1, FONT_OK
        TST r1, r1
        JEQ dc_ret
        LDA r1, FT_FIRST
        CMP r0, r1
        JLT dc_ret
        LDA r2, FT_LAST
        CMP r0, r2
        JGT dc_ret
        LDA r2, FT_H
        CMP r2, #24
        JGT dc_ret
        SUB r0, r1                  ; index of the glyph
        LDA r3, FT_WT_L
        LDA r4, FT_WT_H
        ADD r3, r0
        CLR r15
        ADC r4, r15
        VSEEK0 r3, r4
        IN r5, VRD                  ; adv
        STA r5, T11
        LDA r6, FT_H                ; the glyph: BI + index * height * rowbytes
        MUL r0, r6
        LDA r6, FT_RB
        MUL r0, r6
        MFH r7
        LDA r3, FT_BI_L
        ADD r0, r3
        LDA r3, FT_BI_H
        ADC r7, r3
        STA r0, T12
        STA r7, T13
        LDA r8, TXFACE
        MOV r9, r8
        AND r9, #3
        BNE dc_styled
        STA r0, SB_L                ; a plain glyph is copied straight from the font
        STA r7, SB_H
        LDA r1, FT_RB
        STA r1, SB_RB
        STA r5, T14                 ; cw = adv
        JMP dc_copy
dc_styled:                          ; bold / italic: the cell (3 bytes per row) is built in the scratch area
        LDA r14, FT_A
        CLR r2
        MOV r3, r8
        AND r3, #1
        ADD r2, r3                  ; bold: +1
        MOV r3, r8
        AND r3, #2
        BEQ dcs_n
        MOV r4, r14
        DEC r4
        SHR r4, #2
        ADD r2, r4                  ; italic: + (ascent - 1) >> 2
dcs_n:  ADD r2, r5
        CMP r2, #24
        BLE dcs_c
        LDI r2, #24
dcs_c:  STA r2, T14                 ; cw
        LDA r1, T12
        LDA r2, T13
        LDA r3, SCR_L
        LDA r4, SCR_H
        CLR r0                      ; row
dcs_row:
        OUT VAL, r1                 ; the glyph row
        MOV r7, r2
        AND r7, #1
        ADD r7, #2
        OUT VAH, r7
        IN r5, VRD
        CLR r7
        LDA r9, FT_RB
        CMP r9, #1
        BLE dcs_1
        IN r7, VRD
dcs_1:  SWAP r5
        OR r5, r7                   ; A = c0:c1
        CLR r6                      ; B = c2
        MOV r9, r8
        AND r9, #2
        BEQ dcs_nb
        CMP r0, r14
        BGE dcs_nb                  ; italic only above the baseline
        MOV r10, r14
        DEC r10
        SUB r10, r0
        SHR r10, #2                 ; s
        SHR r6, r10
        LDI r11, #8
        SUB r11, r10
        MOV r12, r5
        SHL r12, r11
        OR r6, r12
        ZEXT r6
        SHR r5, r10
dcs_nb: MOV r9, r8
        AND r9, #1
        BEQ dcs_w
        MOV r11, r5                 ; bold: v | v >> 1
        SHR r11, #1
        MOV r12, r6
        SHR r12, #1
        MOV r13, r5
        SHL r13, #7
        OR r12, r13
        ZEXT r12
        OR r6, r12
        OR r5, r11
dcs_w:  OUT VAL, r3                 ; the cell row
        MOV r7, r4
        AND r7, #1
        ADD r7, #2
        OUT VAH, r7
        MOV r7, r5
        SWAP r7
        OUT VWR, r7
        OUT VWR, r5
        OUT VWR, r6
        LDA r7, FT_RB
        ADD r1, r7
        ADC r2, r15
        ADD r3, #3
        ADC r4, r15
        INC r0
        LDA r7, FT_H
        CMP r0, r7
        BLT dcs_row
        LDA r0, SCR_L
        STA r0, SB_L
        LDA r0, SCR_H
        STA r0, SB_H
        LDI r0, #3
        STA r0, SB_RB
dc_copy:
        CLR r0
        STA r0, SB_BT
        STA r0, SB_BL
        STA r0, SR_T
        STA r0, SR_L
        LDA r1, FT_H
        STA r1, SB_BB
        STA r1, SR_B
        LDA r2, T14
        STA r2, SB_BR
        STA r2, SR_R
        LDA r3, PNLOC_H
        STA r3, DR_L
        ADD r3, r2
        STA r3, DR_R
        LDA r3, PNLOC_V
        LDA r4, FT_A
        SUB r3, r4
        STA r3, DR_T
        ADD r3, r1
        STA r3, DR_B
        LDA r0, TXMODE
        STA r0, CB_MODE
        CALL cb_run
        LDA r1, TXFACE
        AND r1, #4
        BEQ dc_adv
        LDA r0, PNLOC_V             ; underline: one row below the baseline
        INC r0
        MOV r2, r0
        INC r2
        LDA r1, PNLOC_H
        LDA r3, T11
        ADD r3, r1
        LDA r4, TXFACE
        AND r4, #1
        ADD r3, r4
        LDI r4, #CPAT_BLACK
        STA r4, PL_PAT
        LDA r4, TXMODE
        STA r4, PL_MODE
        CALL paint_local
dc_adv: LDA r0, PNLOC_H
        LDA r1, T11
        ADD r0, r1
        LDA r2, TXFACE
        AND r2, #1
        ADD r0, r2
        STA r0, PNLOC_H
dc_ret: RET

; GET_FONT_INFO -> ascent, descent, the widest advance, leading (0): four bytes, all 0 without a font
h_font_info:
        CLR r1
        CLR r2
        CLR r5
        LDA r0, FONT_OK
        TST r0, r0
        BEQ gfi_o
        LDA r1, FT_A
        LDA r2, FT_H
        SUB r2, r1
        LDA r4, FT_LAST
        LDA r6, FT_FIRST
        SUB r4, r6
        INC r4                      ; n
        BLE gfi_o
        LDA r0, FT_WT_L
        LDA r3, FT_WT_H
        VSEEK1 r0, r3
gfi_l:  IN r6, VRD
        MAXS r5, r6
        DEC r4
        BNE gfi_l
gfi_o:  WR8 r1
        WR8 r2
        WR8 r5
        CLR r0
        WR8 r0
        JMP main
