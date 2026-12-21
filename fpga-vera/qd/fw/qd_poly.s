; qd_poly.s - polygons and arcs (QuickDraw level 2).
;
; POLYGON: n8, then n points (h16 v16), then (FILL_POLY only) 8 pattern bytes.  Up to PMAX = 125 points are kept,
; the rest are read and dropped.  The fill is the even-odd rule: a pixel is inside when its centre is.  On the row y
; every edge a -> b with a.y < b.y <= ... (a.y <= y < b.y) crosses it at
;     x = a.x + ceil(((2t + 1) dx - dy) / (2 dy)),  t = y - a.y, dx = b.x - a.x, dy = b.y - a.y
; the crossings (at most 32 a row) are sorted and the spans [x0, x1) [x2, x3) .. are painted.  Coordinates stay
; inside -16384..16383.  FRAME_POLY draws the lines v0 -> v1 -> .. -> v(n-1) with the pen (close it by repeating the first
; point); the pen location does not change.
; ARC: Rect, start16, arc16 (degrees, 0 = up, clockwise; a negative arc goes counter-clockwise; |arc| >= 360 is the whole
; ellipse; 0 draws nothing), then 8 pattern bytes for FILL_ARC.  The arc is the polygon of the points of the ellipse
; every 3 degrees; PAINT / ERASE / INVERT / FILL fill the wedge (the centre is a vertex unless the arc is a full ellipse),
; FRAME_ARC draws the curve alone with the pen hanging inside the rectangle.
.equ P_PN,      0x54    ; vertices stored
.equ P_YMIN,    0x55
.equ P_YMAX,    0x56
.equ P_Y,       0x57    ; the row in hand
.equ P_YE,      0x61
.equ P_NC,      0x62    ; crossings of the row
.equ P_K,       0x63
.equ P_OP,      0x6E    ; 0 frame 1 paint 2 erase 3 invert 4 fill
.equ P_PTR,     0x6F
.equ PV,        0x100   ; the vertices: x, y; the first one again after the last
.equ XC,        0x80    ; the crossings of a row (the copy pieces' room), 32 of them
.equ PMAX,      125
.equ A_L,       T0      ; arc: origin of the points, sizes, the angle in hand, the angle left
.equ A_T,       T1
.equ A_W,       T2
.equ A_H,       T3
.equ A_ANG,     T4
.equ A_REM,     T5

h_frame_poly:
        LDI r0, #0
        B po_cmd
h_paint_poly:
        LDI r0, #1
        B po_cmd
h_erase_poly:
        LDI r0, #2
        B po_cmd
h_invert_poly:
        LDI r0, #3
        B po_cmd
h_fill_poly:
        LDI r0, #4
po_cmd: STA r0, P_OP
        RD8 r1                      ; n
        LI r2, #PV
        CLR r3
po_rl:  TST r1, r1
        BEQ po_rd
        RD16 r6
        RD16 r7
        CMP r3, #PMAX
        BCS po_rn                   ; the table is full: drop the point
        ST r6, [r2+0]
        ST r7, [r2+1]
        ADD r2, #2
        INC r3
po_rn:  DEC r1
        B po_rl
po_rd:  CALL poly_fin
        LDA r0, P_OP
        CMP r0, #4
        JNE po_go
        CALL read_pat8
        JMP po_go

; read_pat8: the 8 bytes of a pattern into T8 .. T15
read_pat8:
        LDI r1, #T8
        LDI r2, #8
rp_l:   RD8 r0
        ST r0, [r1]
        INC r1
        DEC r2
        BNE rp_l
        RET

; poly_fin: r3 vertices are in PV: remember the number, the extent in y, the first vertex again after the last;
; the oval tables share the room, so they are forgotten
poly_fin:
        STA r3, P_PN
        CLR r0
        STA r0, IT_OW0
        STA r0, IT_OW1
        LI r4, #0x7FFF
        LI r5, #0x8000
        LI r2, #PV
        MOV r1, r3
        TST r1, r1
        BEQ pfi_x
pfi_l:  LD r7, [r2+1]
        MINS r4, r7
        MAXS r5, r7
        ADD r2, #2
        DEC r1
        BNE pfi_l
        LI r8, #PV
        LD r6, [r8+0]
        LD r7, [r8+1]
        ST r6, [r2+0]
        ST r7, [r2+1]
pfi_x:  STA r4, P_YMIN
        STA r5, P_YMAX
        RET

; po_go: the polygon is in the table; draw it according to P_OP
po_go:
        LDA r1, P_PN
        TST r1, r1
        JEQ main
        LDA r4, P_OP
        TST r4, r4
        JEQ po_frame
        CMP r4, #2
        BEQ po_erase
        CMP r4, #3
        BEQ po_inv
        CMP r4, #4
        BEQ po_fillp
        LDA r5, PNSZ_H              ; paint: the pen
        CMP r5, #1
        JLT main
        LDA r5, PNSZ_V
        CMP r5, #1
        JLT main
        LDI r0, #PNPAT
        STA r0, PL_PAT
        LDA r0, PNMODE
        STA r0, PL_MODE
        B po_fl
po_erase:
        LDI r0, #BKPAT
        STA r0, PL_PAT
        CLR r0
        STA r0, PL_MODE
        B po_fl
po_inv: LDI r0, #CPAT_BLACK
        STA r0, PL_PAT
        LDI r0, #2
        STA r0, PL_MODE
        B po_fl
po_fillp:
        SETPAT T8, 0
po_fl:  CALL pl_setup
        LDA r0, P_YMIN
        LDA r1, BND_T
        MAXS r0, r1
        STA r0, P_Y
        LDA r0, P_YMAX
        LDA r1, BND_B
        MINS r0, r1
        STA r0, P_YE
po_row: LDA r0, P_Y
        LDA r1, P_YE
        CMP r0, r1
        JGE main
        CALL po_cross
        CLR r0
        STA r0, P_K
po_sp:  LDA r0, P_K                 ; the pairs of crossings are the spans
        LDA r1, P_NC
        MOV r2, r0
        INC r2
        CMP r2, r1
        BGE po_nx
        LDI r3, #XC
        ADD r3, r0
        LD r1, [r3+0]
        LD r3, [r3+1]
        CMP r1, r3
        BGE po_ss
        LDA r0, P_Y
        MOV r2, r0
        INC r2
        CALL pl_clip
po_ss:  LDA r0, P_K
        ADD r0, #2
        STA r0, P_K
        B po_sp
po_nx:  LDA r0, P_Y
        INC r0
        STA r0, P_Y
        B po_row

; po_cross: the crossings of the row P_Y with the edges, sorted, in XC; their number in P_NC
;   r12 y  r13 count  r14 edge  r11 edges left  r10 XC  r15 0
po_cross:
        LDA r12, P_Y
        CLR r13
        CLR r15
        LI r14, #PV
        LDA r11, P_PN
        LDI r10, #XC
pc_e:   LD r0, [r14+0]              ; a
        LD r1, [r14+1]
        LD r2, [r14+2]              ; b
        LD r3, [r14+3]
        CMP r1, r3
        BEQ pc_n                    ; horizontal: no crossing
        BLT pc_o
        MOV r4, r0                  ; a below b: swap
        MOV r0, r2
        MOV r2, r4
        MOV r4, r1
        MOV r1, r3
        MOV r3, r4
pc_o:   CMP r12, r1
        BLT pc_n                    ; y < a.y
        CMP r12, r3
        BGE pc_n                    ; y >= b.y
        SUB r3, r1                  ; dy
        SUB r2, r0                  ; dx
        MOV r4, r12
        SUB r4, r1
        ADD r4, r4
        INC r4                      ; 2t + 1
        MOV r8, r3
        CLR r7                      ; r7 = 1: dx < 0
        MOV r5, r2
        TST r5, r5
        BPL pc_a
        NEG r5, r5
        INC r7
        B pc_b
pc_a:   DEC r8                      ; dx >= 0: N = U + dy - 1; dx < 0: N = U + dy;  U = (2t + 1) |dx|
pc_b:   MUL r4, r5
        MFH r5
        ADD r4, r8
        ADC r5, r15
        ADD r3, r3                  ; D = 2 dy
        LDI r9, #16                 ; q = N div D (16 bits), N = r5:r4
pc_d:   SHL r4, #1
        RLC r5
        BCS pc_s
        CMP r5, r3
        BCC pc_t
pc_s:   SUB r5, r3
        INC r4
pc_t:   DEC r9
        BNE pc_d
        TST r7, r7
        BEQ pc_p
        SUB r0, r4                  ; x = a.x - q
        B pc_x
pc_p:   ADD r0, r4                  ; x = a.x + q
pc_x:   CMP r13, #32
        BCS pc_n                    ; the room for 32 crossings is full
        MOV r8, r10
        ADD r8, r13                 ; insert x in order
pc_i:   CMP r8, r10
        BEQ pc_w
        MOV r9, r8
        DEC r9
        LD r6, [r9+0]
        CMP r6, r0
        BLE pc_w
        ST r6, [r8+0]
        MOV r8, r9
        B pc_i
pc_w:   ST r0, [r8+0]
        INC r13
pc_n:   ADD r14, #2
        DEC r11
        JNE pc_e
        STA r13, P_NC
        RET

; FRAME_POLY: the lines of the points in turn
po_frame:
        LDA r1, P_PN
        CMP r1, #2
        JLT main
        DEC r1
        STA r1, P_K
        LI r0, #PV
        STA r0, P_PTR
pf_l:   LDA r4, P_PTR
        LD r0, [r4+0]
        LD r1, [r4+1]
        LD r2, [r4+2]
        LD r3, [r4+3]
        CALL draw_line
        LDA r4, P_PTR
        ADD r4, #2
        STA r4, P_PTR
        LDA r1, P_K
        DEC r1
        STA r1, P_K
        BNE pf_l
        JMP main

; ---- arcs
h_frame_arc:
        LDI r0, #0
        B ar_cmd
h_paint_arc:
        LDI r0, #1
        B ar_cmd
h_erase_arc:
        LDI r0, #2
        B ar_cmd
h_invert_arc:
        LDI r0, #3
        B ar_cmd
h_fill_arc:
        LDI r0, #4
ar_cmd: STA r0, P_OP
        GETRECT RECT
        RD16 r6                     ; start
        RD16 r7                     ; arc
        LDA r0, P_OP
        CMP r0, #4
        BNE ar_np
        STA r6, T6
        STA r7, T7
        CALL read_pat8
        LDA r6, T6
        LDA r7, T7
ar_np:  LDA r0, RECT+3
        LDA r1, RECT+1
        SUB r0, r1                  ; w
        LDA r2, RECT+2
        LDA r3, RECT+0
        SUB r2, r3                  ; h
        CMP r0, #1
        JLT main
        CMP r2, #1
        JLT main
        TST r7, r7
        JEQ main                    ; no arc
        LI r8, #360
        TST r7, r7
        BPL ar_pos
        ADD r6, r7                  ; counter-clockwise: start at the end
        NEG r7, r7
        BMI ar_cl
ar_pos: CMP r7, r8
        BLE ar_o0
ar_cl:  MOV r7, r8
ar_o0:  CMP r7, r8
        BNE ar_ok
        LDA r4, P_OP                ; a whole ellipse of up to 255 x 255 is the oval of the shape code
        CMP r4, #4
        BGE ar_ok
        LDI r5, #255
        CMP r0, r5
        BGT ar_ok
        CMP r2, r5
        BGT ar_ok
        STA r4, RS_OP
        STA r0, RS_OW
        STA r2, RS_OH
        JMP rs_run
ar_ok:  TST r6, r6                  ; start in 0 .. 359
        BPL ar_n2
        ADD r6, r8
        B ar_ok
ar_n2:  CMP r6, r8
        BLT ar_n3
        SUB r6, r8
        B ar_n2
ar_n3:  STA r6, A_ANG
        STA r7, A_REM
        LDA r4, P_OP
        TST r4, r4
        BNE ar_s
        LDA r4, PNSZ_H              ; a frame: the pen hangs inside
        SUB r0, r4
        LDA r4, PNSZ_V
        SUB r2, r4
        CLR r4
        MAXS r0, r4
        MAXS r2, r4
ar_s:   STA r0, A_W
        STA r2, A_H
        LDA r0, RECT+1
        STA r0, A_L
        LDA r0, RECT+0
        STA r0, A_T
        LI r9, #PV
        CLR r10                     ; vertices so far
        LDA r4, P_OP
        TST r4, r4
        BEQ ar_g                    ; a frame: the curve alone
        LI r8, #360
        CMP r7, r8
        BGE ar_g                    ; the whole ellipse: no centre
        LI r5, #16384               ; the centre
        MOV r6, r5
        CALL arc_put
ar_g:   LDA r0, A_ANG               ; the point at this angle
        CALL arc_ab
        CALL arc_put
        LDA r1, A_REM
        TST r1, r1
        BEQ ar_d
        LDI r2, #6
        CMP r1, r2
        BGE ar_st
        MOV r2, r1                  ; step = min(6, rem)
ar_st:  SUB r1, r2
        STA r1, A_REM
        LDA r0, A_ANG
        ADD r0, r2
        LI r3, #360
        CMP r0, r3
        BLT ar_a
        SUB r0, r3
ar_a:   STA r0, A_ANG
        B ar_g
ar_d:   MOV r3, r10
        CALL poly_fin
        JMP po_go

; arc_put: the vertex for the factors r5 (x) and r6 (y): origin + ((size * factor + 16384) >> 15); store at r9, count r10
arc_put:
        LDA r1, A_W
        MOV r0, r5
        CALL arc_cv
        LDA r2, A_L
        ADD r3, r2
        ST r3, [r9+0]
        LDA r1, A_H
        MOV r0, r6
        CALL arc_cv
        LDA r2, A_T
        ADD r3, r2
        ST r3, [r9+1]
        ADD r9, #2
        INC r10
        RET
; arc_cv: r3 = (r1 * r0 + 16384) >> 15
arc_cv: MUL r0, r1
        MFH r3
        LI r4, #16384
        ADD r0, r4
        CLR r4
        ADC r3, r4
        SHL r3, #1
        SHR r0, #15
        OR r3, r0
        RET

; arc_ab: r0 = angle 0 .. 359 -> r5 = 16384 + sin, r6 = 16384 - cos (Q14), from the table of the first quadrant
arc_ab: LI r2, #arc_tab
        CLR r1
aq_l:   CMP r0, #90
        BLT aq_d
        SUB r0, #90
        INC r1
        B aq_l
aq_d:   MOV r3, r2
        ADD r3, r0
        LDP r3, [r3]                ; t1 = sin(beta)
        LDI r4, #90
        SUB r4, r0
        ADD r4, r2
        LDP r4, [r4]                ; t2 = cos(beta)
        LI r7, #16384
        MOV r5, r7
        MOV r6, r7
        TST r1, r1
        BEQ aq0
        CMP r1, #1
        BEQ aq1
        CMP r1, #2
        BEQ aq2
        SUB r5, r4                  ; 270 .. 359: sin = -cos(beta), cos = sin(beta)
        SUB r6, r3
        RET
aq0:    ADD r5, r3                  ; sin = sin(beta), cos = cos(beta)
        SUB r6, r4
        RET
aq1:    ADD r5, r4                  ; sin = cos(beta), cos = -sin(beta)
        ADD r6, r3
        RET
aq2:    SUB r5, r3                  ; sin = -sin(beta), cos = -cos(beta)
        ADD r6, r4
        RET

; sin of 0 .. 90 degrees, Q14
arc_tab:
        .word 0, 286, 572, 857, 1143, 1428, 1713, 1997, 2280, 2563
        .word 2845, 3126, 3406, 3686, 3964, 4240, 4516, 4790, 5063, 5334
        .word 5604, 5872, 6138, 6402, 6664, 6924, 7182, 7438, 7692, 7943
        .word 8192, 8438, 8682, 8923, 9162, 9397, 9630, 9860, 10087, 10311
        .word 10531, 10749, 10963, 11174, 11381, 11585, 11786, 11982, 12176, 12365
        .word 12551, 12733, 12911, 13085, 13255, 13421, 13583, 13741, 13894, 14044
        .word 14189, 14330, 14466, 14598, 14726, 14849, 14968, 15082, 15191, 15296
        .word 15396, 15491, 15582, 15668, 15749, 15826, 15897, 15964, 16026, 16083
        .word 16135, 16182, 16225, 16262, 16294, 16322, 16344, 16362, 16374, 16382
        .word 16384
