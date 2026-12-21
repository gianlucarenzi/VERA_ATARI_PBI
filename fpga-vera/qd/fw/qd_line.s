; qd_line.s - lines.  A horizontal or vertical line is one rectangle; an oblique line with a 1 x 1
; pen, a solid pattern and inside one clip rectangle is one blitter LINE; anything else is the
; Bresenham of QuickDraw with a pen rectangle per step.

h_line:
        RD16 r2
        RD16 r3
        LDA r0, PNLOC_H
        ADD r2, r0
        LDA r0, PNLOC_V
        ADD r3, r0
        JMP ln_go
h_line_to:
        RD16 r2
        RD16 r3
ln_go:
        LDA r0, PNLOC_H
        LDA r1, PNLOC_V
        STA r2, PNLOC_H
        STA r3, PNLOC_V
        CALL draw_line
        JMP main

; draw_line: from (r0 = x0, r1 = y0) to (r2 = x1, r3 = y1), in local coordinates
draw_line:
        LDA r4, PNSZ_H
        CMP r4, #1
        JLT dl_ret
        LDA r5, PNSZ_V
        CMP r5, #1
        JLT dl_ret
        LDA r6, PNMODE
        STA r6, PL_MODE
        LDI r6, #PNPAT
        STA r6, PL_PAT
        CMP r1, r3
        JEQ dl_rect
        CMP r0, r2
        JEQ dl_rect
        STA r0, LN_X
        STA r1, LN_Y
        STA r2, LN_X1
        STA r3, LN_Y1
        CALL pl_setup               ; the blitter now has the pattern, the ROP and DPITCH
        LDA r4, PNSZ_H
        CMP r4, #1
        JNE dl_gen
        LDA r5, PNSZ_V
        CMP r5, #1
        JNE dl_gen
        LDA r4, PL_KIND
        TST r4, r4
        JNE dl_gen
        LDA r0, LN_X                ; the bounding box: r4 = xmin, r5 = xmax + 1, r6 = ymin, r7 = ymax + 1
        LDA r1, LN_Y
        LDA r2, LN_X1
        LDA r3, LN_Y1
        MOV r4, r0
        MINS r4, r2
        MOV r5, r0
        MAXS r5, r2
        INC r5
        MOV r6, r1
        MINS r6, r3
        MOV r7, r1
        MAXS r7, r3
        INC r7
        LDA r8, BND_L               ; inside the bitmap
        CMP r4, r8
        JLT dl_gen
        LDA r8, BND_R
        CMP r5, r8
        JGT dl_gen
        LDA r8, BND_T
        CMP r6, r8
        JLT dl_gen
        LDA r8, BND_B
        CMP r7, r8
        JGT dl_gen
        LDI r8, #CLIP               ; inside one clip rectangle
        LDA r9, NCLIP
dl_fc:  TST r9, r9
        JEQ dl_gen
        LD r10, [r8+1]
        CMP r4, r10
        BLT dl_fn
        LD r10, [r8+3]
        CMP r5, r10
        BGT dl_fn
        LD r10, [r8+0]
        CMP r6, r10
        BLT dl_fn
        LD r10, [r8+2]
        CMP r7, r10
        BLE dl_fast
dl_fn:  ADD r8, #4
        DEC r9
        B dl_fc
dl_fast:
        MOV r8, r2                  ; r8 = |dx|, r9 = |dy|, the direction in r10 (REVX flag), r11 (pitch)
        SUB r8, r0
        CLR r10
        TST r8, r8
        BPL dl_dxp
        NEG r8, r8
        LDI r10, #4                 ; REVX
dl_dxp: MOV r9, r3
        SUB r9, r1
        LDA r11, ROWB
        TST r9, r9
        BPL dl_dyp
        NEG r9, r9
        NEG r11, r11
dl_dyp: CLR r15
        LDA r12, BND_L
        SUB r0, r12                 ; x0 local
        LDA r12, BND_T
        SUB r1, r12                 ; y0 local
        MOV r12, r1                 ; address = bitmap + y * rowbytes + (x >> 3)
        LDA r13, ROWB
        MUL r12, r13
        MFH r13
        MOV r14, r0
        SHR r14, #3
        ADD r12, r14
        ADC r13, r15
        LDA r14, BM_L
        ADD r12, r14
        LDA r14, BM_H
        ADC r13, r14
        AND r0, #7
        STA r0, T0                  ; DBIT
        STA r11, T1                 ; pitch
        STA r12, T2
        STA r13, T3
        MOV r12, r8                 ; L = the larger, M = the smaller; YMAJ when |dy| > |dx|
        MOV r13, r9
        CMP r9, r8
        BLE dl_xm
        MOV r12, r9
        MOV r13, r8
        ADD r10, #16
dl_xm:  ADD r10, #8                  ; LINE
        OUT BIDX, r15
        LDA r0, T2
        OUTW BDAT, r0               ; DST
        LDA r0, T3
        OUT BDAT, r0
        LDA r0, T0
        OUT BDAT, r0                ; DBIT
        BSET B_DPITCH, r1
        LDA r0, T1
        OUTW BDAT, r0               ; DPITCH
        OUTW BDAT, r13              ; SPITCH = M
        OUTW BDAT, r15              ; WM1 = 0
        OUTW BDAT, r12              ; HM1 = L
        BSET 0x11, r1
        OUT BDAT, r10               ; MODE
        LDI r0, #1
        OUT BGO, r0
dl_ret: RET

; the general line: Bresenham with a pen rectangle per step (the blitter is set up by pl_setup)
dl_gen:
        LDA r0, LN_X
        LDA r1, LN_Y
        LDA r2, LN_X1
        LDA r3, LN_Y1
        MOV r4, r2                  ; dx = |x1 - x0|, sx
        SUB r4, r0
        LDI r5, #1
        TST r4, r4
        BPL dg_1
        NEG r4, r4
        LI r5, #-1
dg_1:   MOV r6, r1                  ; dy = -|y1 - y0|, sy
        SUB r6, r3                  ; y0 - y1
        LDI r7, #1
        CMP r1, r3
        BLT dg_2                    ; y0 < y1: sy = 1, dy = y0 - y1 (negative)
        LI r7, #-1
        NEG r6, r6
dg_2:   STA r4, LN_DX
        STA r6, LN_DY
        STA r5, LN_SX
        STA r7, LN_SY
        ADD r4, r6
        STA r4, LN_ERR              ; err = dx + dy
dg_loop:
        LDA r0, LN_Y                ; pen_rect(x, y)
        LDA r1, LN_X
        LDA r2, PNSZ_V
        ADD r2, r0
        LDA r3, PNSZ_H
        ADD r3, r1
        CALL pl_clip
        LDA r0, LN_X
        LDA r1, LN_Y
        LDA r2, LN_X1
        LDA r3, LN_Y1
        CMP r0, r2
        BNE dg_step
        CMP r1, r3
        JEQ dl_ret
dg_step:
        LDA r4, LN_ERR
        ADD r4, r4                  ; e2
        LDA r5, LN_DY
        LDA r6, LN_DX
        LDA r7, LN_ERR
        CMP r4, r5
        BLT dg_a
        ADD r7, r5                  ; err += dy; x += sx
        LDA r8, LN_SX
        ADD r0, r8
dg_a:   CMP r4, r6
        BGT dg_b
        ADD r7, r6                  ; err += dx; y += sy
        LDA r8, LN_SY
        ADD r1, r8
dg_b:   STA r7, LN_ERR
        STA r0, LN_X
        STA r1, LN_Y
        B dg_loop

dl_rect:                            ; a horizontal or vertical line: one rectangle
        MOV r6, r0
        MINS r6, r2                 ; left
        MAXS r0, r2
        ADD r0, r4                  ; right
        MOV r7, r1
        MINS r7, r3                 ; top
        MAXS r1, r3
        ADD r1, r5                  ; bottom
        MOV r2, r1
        MOV r3, r0
        MOV r0, r7
        MOV r1, r6
        CALL paint_local
        RET
