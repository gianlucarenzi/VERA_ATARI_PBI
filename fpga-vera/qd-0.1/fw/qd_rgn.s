; qd_rgn.s - simplified regions: a region is a list of rectangles in the command stream (no storage, up to 255 rectangles).
;   FRAME_RGN n8, n rects          frame each rectangle with the pen (as FRAME_RECT)
;   PAINT_RGN n8, n rects          paint each rectangle with the pen pattern and mode (as PAINT_RECT)
;   ERASE_RGN n8, n rects          erase each rectangle with the background pattern (as ERASE_RECT)
;   INVERT_RGN n8, n rects         invert each rectangle (as INVERT_RECT)
;   FILL_RGN pattern8, n8, n rects fill each rectangle with the pattern in mode COPY (as FILL_RECT; the pattern comes first)
;   PT_IN_RGN h16 v16 n8, n rects  -> flag8: 1 when the point is in any rectangle (half-open, as PT_IN_RECT)
; Every rectangle is clipped to the clip of the port and the bounds, and drawn in order, as if its own rectangle command
; followed the other: two rectangles that overlap are drawn twice (with INVERT_RECT the overlap is inverted twice).

h_frame_rgn:
        LDI r0, #0
        B rg_start
h_paint_rgn:
        LDA r0, PNSZ_H
        CMP r0, #1
        BLT rg_skip
        LDA r0, PNSZ_V
        CMP r0, #1
        BLT rg_skip
        LDI r0, #PNPAT
        STA r0, PL_PAT
        LDA r0, PNMODE
        STA r0, PL_MODE
        LDI r0, #1
        B rg_start
rg_skip:
        LDI r0, #5                  ; consume the rectangles, draw nothing
        B rg_start
h_erase_rgn:
        SETPAT BKPAT, 0
        LDI r0, #2
        B rg_start
h_invert_rgn:
        SETPAT CPAT_BLACK, 2
        LDI r0, #3
        B rg_start
h_fill_rgn:
        CALL read_pat8
        SETPAT T8, 0
        LDI r0, #4
rg_start:
        STA r0, T1                  ; the operation
        RD8 r0
        STA r0, T0                  ; rectangles left
rg_loop:
        LDA r0, T0
        TST r0, r0
        JEQ main
        DEC r0
        STA r0, T0
        GETRECT RECT
        LDA r0, T1
        CMP r0, #0
        BEQ rg_frame
        CMP r0, #5
        BEQ rg_loop
        LOADRECT RECT
        CALL paint_local
        B rg_loop
rg_frame:
        CALL frame_rect_local
        B rg_loop

; PT_IN_RGN h16 v16 n8, n rects -> flag8
h_pt_in_rgn:
        RD16 r0
        STA r0, T0
        RD16 r0
        STA r0, T1
        RD8 r0
        STA r0, T2
        CLR r4
rgp_l:   LDA r0, T2
        TST r0, r0
        JEQ rgp_d
        DEC r0
        STA r0, T2
        GETRECT RECT
        LDA r0, T0
        LDA r1, RECT+1
        CMP r0, r1
        BLT rgp_n
        LDA r2, RECT+3
        CMP r0, r2
        BGE rgp_n
        LDA r0, T1
        LDA r1, RECT+0
        CMP r0, r1
        BLT rgp_n
        LDA r2, RECT+2
        CMP r0, r2
        BGE rgp_n
        LDI r4, #1
rgp_n:   B rgp_l
rgp_d:   WR8 r4
        JMP main
