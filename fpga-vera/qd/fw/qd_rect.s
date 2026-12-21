; qd_rect.s - paint_local (the one routine every filled shape ends in), rectangles, GET_PIXEL.

; ROP of the blitter for the pen modes 0..7 (COPY OR XOR BIC, and the same with the source inverted)
roptab: .word 0x0C, 0x0E, 0x06, 0x02, 0x03, 0x0B, 0x09, 0x08

.macro SETPAT p, m
    LDI r0, #\p
    STA r0, PL_PAT
    LDI r0, #\m
    STA r0, PL_MODE
.endm
.macro LOADRECT d
    LDA r0, \d
    LDA r1, \d+1
    LDA r2, \d+2
    LDA r3, \d+3
.endm

; paint_local: fill the rectangle r0..r3 (T L B R, local coordinates) with the pattern whose 8 words
; are at DM[PL_PAT] in the mode DM[PL_MODE], inside every clip rectangle and the bitmap.
; Destroys every register.
paint_local:
        CALL pl_setup
        JMP pl_clip

; pl_setup: program the blitter with the pattern, the mode and the pitch (r0..r3 untouched).
; PL_KIND = 0: the pattern is one byte (K, a solid constant), 1: a table in the VRAM scratch.
pl_setup:
        LDA r4, PL_MODE
        AND r4, #7
        LI r6, roptab
        ADD r6, r4
        LDP r6, [r6]                ; r6 = ROP
                                    ; the ROP already holds the inverted source of the modes 4..7
        LDA r5, BND_L
        AND r5, #7                  ; r5 = the pattern rotation of the port
        LDA r8, PL_PAT
        LD r9, [r8+0]
        LD r10, [r8+1]
        CMP r9, r10
        BNE pl_tab
        LD r10, [r8+2]
        CMP r9, r10
        BNE pl_tab
        LD r10, [r8+3]
        CMP r9, r10
        BNE pl_tab
        LD r10, [r8+4]
        CMP r9, r10
        BNE pl_tab
        LD r10, [r8+5]
        CMP r9, r10
        BNE pl_tab
        LD r10, [r8+6]
        CMP r9, r10
        BNE pl_tab
        LD r10, [r8+7]
        CMP r9, r10
        BNE pl_tab
        ROTL8 r9, r5, r10           ; all rows alike: a constant byte
        LDI r10, #0                 ; MODE = constant
        JMP pl_prog
pl_tab:                             ; the rotated, inverted table goes to the VRAM scratch
        LDA r10, SCR_L
        LDA r11, SCR_H
        VSEEK1 r10, r11
        LDI r12, #8
pl_t1:  LD r9, [r8+0]
        ROTL8 r9, r5, r11
        OUT VWR, r9
        INC r8
        DEC r12
        BNE pl_t1
        LDI r9, #0
        LDI r10, #1                 ; MODE = pattern
pl_prog:
        STA r10, PL_KIND
        BSET B_DPITCH, r11
        LDA r11, ROWB
        OUTW BDAT, r11
        BSET B_ROP, r11
        OUT BDAT, r6
        OUT BDAT, r10
        OUT BDAT, r9
        LDA r11, SCR_L
        LDA r12, SCR_H
        OUTW BDAT, r11              ; PAT[15:3] (registers 0x13, 0x14)
        OUT BDAT, r12               ; PAT[16]
        RET

; pl_clip: the rectangle r0..r3 through every clip rectangle (the blitter is set up)
pl_clip:
        CLR r15
        LDI r8, #CLIP
        LDA r9, NCLIP
        TST r9, r9
        BEQ pl_done
pl_loop:
        LD r4, [r8+0]
        LD r5, [r8+1]
        LD r6, [r8+2]
        LD r7, [r8+3]
        MAXS r4, r0
        MAXS r5, r1
        MINS r6, r2
        MINS r7, r3
        CMP r5, r7
        BGE pl_next
        CMP r4, r6
        BGE pl_next
        LDA r10, BND_L              ; to pixels of the bitmap, clamped to it
        SUB r5, r10
        SUB r7, r10
        LDA r10, BND_T
        SUB r4, r10
        SUB r6, r10
        MAXS r5, r15
        MAXS r4, r15
        LDA r10, BND_R
        LDA r11, BND_L
        SUB r10, r11
        MINS r7, r10
        LDA r10, BND_B
        LDA r11, BND_T
        SUB r10, r11
        MINS r6, r10
        CMP r5, r7
        BGE pl_next
        CMP r4, r6
        BGE pl_next
        MOV r10, r4                 ; address = bitmap + y0 * rowbytes + (x0 >> 3)
        LDA r11, ROWB
        MUL r10, r11
        MFH r12
        MOV r13, r5
        SHR r13, #3
        ADD r10, r13
        ADC r12, r15
        LDA r13, BM_L
        ADD r10, r13
        LDA r13, BM_H
        ADC r12, r13
        MOV r13, r5
        AND r13, #7
        OUT BIDX, r15
        OUTW BDAT, r10              ; DST
        OUT BDAT, r12
        OUT BDAT, r13               ; DBIT
        MOV r10, r7
        SUB r10, r5
        DEC r10                     ; WM1
        MOV r11, r6
        SUB r11, r4
        DEC r11                     ; HM1
        BSET B_WM1, r13
        OUTW BDAT, r10
        OUTW BDAT, r11
        LDA r10, BND_T
        ADD r10, r4
        AND r10, #7                 ; the pattern row of the first row: the local y
        BSET B_PHASE, r13
        OUT BDAT, r10
        LDI r10, #1
        OUT BGO, r10
pl_next:
        ADD r8, #4
        DEC r9
        BNE pl_loop
pl_done:
        RET

; ---- the five rectangle commands
h_erase_rect:
        GETRECT RECT
        SETPAT BKPAT, 0
        JMP do_paint
h_invert_rect:
        GETRECT RECT
        SETPAT CPAT_BLACK, 2
        JMP do_paint
h_paint_rect:
        GETRECT RECT
        LDA r0, PNSZ_H
        CMP r0, #1
        BLT pr_skip
        LDA r0, PNSZ_V
        CMP r0, #1
        BLT pr_skip
        LDA r0, PNMODE
        STA r0, PL_MODE
        LDI r0, #PNPAT
        STA r0, PL_PAT
do_paint:
        LOADRECT RECT
        CALL paint_local
pr_skip:
        JMP main
h_fill_rect:
        GETRECT RECT
        LDI r1, #T8                 ; the 8 bytes of the pattern in T8 .. T15
        LDI r2, #8
fi_l:   RD8 r0
        ST r0, [r1]
        INC r1
        DEC r2
        BNE fi_l
        SETPAT T8, 0
        JMP do_paint

; FRAME_RECT: four bands of the pen size inside the rectangle, or the whole rectangle when it is thin
h_frame_rect:
        GETRECT RECT
        CALL frame_rect_local
        JMP main

; frame_rect_local: the frame of RECT as FRAME_RECT draws it (TEXT_BOX frames its box with it; the pen, pattern and mode of the port)
frame_rect_local:
        LDA r0, PNMODE
        STA r0, PL_MODE
        LDI r0, #PNPAT
        STA r0, PL_PAT
        LOADRECT RECT
        CMP r1, r3
        BGE fr_ret                  ; empty
        CMP r0, r2
        BGE fr_ret
        LDA r4, PNSZ_H
        LDA r5, PNSZ_V
        CMP r4, #1
        BLT fr_ret
        CMP r5, #1
        BLT fr_ret
        MOV r6, r3
        SUB r6, r1
        MOV r7, r4
        ADD r7, r7
        CMP r6, r7
        BLE fr_all                  ; width <= 2 * pen
        MOV r6, r2
        SUB r6, r0
        MOV r7, r5
        ADD r7, r7
        CMP r6, r7
        BLE fr_all
        MOV r2, r0                  ; top band
        ADD r2, r5
        CALL paint_local
        LOADRECT RECT               ; bottom band
        LDA r5, PNSZ_V
        MOV r0, r2
        SUB r0, r5
        CALL paint_local
        LOADRECT RECT               ; left band
        LDA r4, PNSZ_H
        LDA r5, PNSZ_V
        ADD r0, r5
        SUB r2, r5
        MOV r3, r1
        ADD r3, r4
        CALL paint_local
        LOADRECT RECT               ; right band
        LDA r4, PNSZ_H
        LDA r5, PNSZ_V
        ADD r0, r5
        SUB r2, r5
        MOV r1, r3
        SUB r1, r4
        CALL paint_local
        RET
fr_all: LOADRECT RECT
        CALL paint_local
fr_ret: RET

; ---- GET_PIXEL h v -> one byte: the pixel (1 black), 0 outside the bitmap
h_get_pixel:
        RD16 r0                     ; h
        RD16 r1                     ; v
        LDA r2, BND_L
        SUB r0, r2                  ; x
        LDA r2, BND_T
        SUB r1, r2                  ; y
        CLR r15
        CMP r0, r15
        BLT gp_out
        CMP r1, r15
        BLT gp_out
        LDA r2, BND_R
        LDA r3, BND_L
        SUB r2, r3
        CMP r0, r2
        BGE gp_out
        LDA r2, BND_B
        LDA r3, BND_T
        SUB r2, r3
        CMP r1, r2
        BGE gp_out
        LDA r4, ROWB
        MUL r1, r4
        MFH r5
        MOV r6, r0
        SHR r6, #3
        ADD r1, r6
        ADC r5, r15
        LDA r6, BM_L
        ADD r1, r6
        LDA r6, BM_H
        ADC r5, r6
        OUT VAL, r1
        AND r5, #1
        OUT VAH, r5                 ; no increment
        IN r6, VRD
        AND r0, #7                  ; bit = (byte >> (7 - (x & 7))) & 1
        LDI r7, #7
        SUB r7, r0
        SHR r6, r7
        AND r6, #1
        WR8 r6
        JMP main
gp_out: WR8 r15
        JMP main
