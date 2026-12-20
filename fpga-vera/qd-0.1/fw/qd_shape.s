; qd_shape.s - round rectangles and ovals.  The inset of each row of the corner ellipse comes from a
; table built by one walk of additions (the same integer arithmetic as OpenGEOS, so the shapes are
; identical); two tables are kept, for the outer and the inner edge of a frame.

h_frame_rrect:
        LDI r0, #0
        B rr_cmd
h_paint_rrect:
        LDI r0, #1
        B rr_cmd
h_erase_rrect:
        LDI r0, #2
        B rr_cmd
h_invert_rrect:
        LDI r0, #3
rr_cmd: STA r0, RS_OP
        GETRECT RECT
        RD8 r1
        RD8 r2
        STA r1, RS_OW
        STA r2, RS_OH
        JMP rs_run

h_frame_oval:
        LDI r0, #0
        B ov_cmd
h_paint_oval:
        LDI r0, #1
        B ov_cmd
h_erase_oval:
        LDI r0, #2
        B ov_cmd
h_invert_oval:
        LDI r0, #3
ov_cmd: STA r0, RS_OP
        GETRECT RECT
        LDA r1, RECT+3
        LDA r2, RECT+1
        SUB r1, r2
        CALL dim255
        STA r1, RS_OW
        LDA r1, RECT+2
        LDA r2, RECT+0
        SUB r1, r2
        CALL dim255
        STA r1, RS_OH
        JMP rs_run

; dim255: r1 = clamp(r1, 0, 255)
dim255: TST r1, r1
        BPL d255a
        CLR r1
        RET
d255a:  LDI r2, #255
        CMP r1, r2
        BLE d255b
        MOV r1, r2
d255b:  RET

rs_run:
        LDA r0, RECT+1
        LDA r1, RECT+3
        CMP r0, r1
        JGE main
        LDA r0, RECT+0
        LDA r1, RECT+2
        CMP r0, r1
        JGE main
        LDA r4, RS_OP
        CMP r4, #2
        BEQ rs_erase
        CMP r4, #3
        BEQ rs_inv
        LDA r5, PNSZ_H              ; frame and paint: the pen
        CMP r5, #1
        JLT main
        LDA r6, PNSZ_V
        CMP r6, #1
        JLT main
        LDI r0, #PNPAT
        STA r0, PL_PAT
        LDA r0, PNMODE
        STA r0, PL_MODE
        B rs_s
rs_erase:
        LDI r0, #BKPAT
        STA r0, PL_PAT
        CLR r0
        STA r0, PL_MODE
        B rs_s
rs_inv: LDI r0, #CPAT_BLACK
        STA r0, PL_PAT
        LDI r0, #2
        STA r0, PL_MODE
rs_s:   CLR r0
        STA r0, RS_HI
        LDA r4, RS_OP
        TST r4, r4
        JNE rs_go
        LDA r5, PNSZ_H              ; a frame: the inner shape is the outer one inset by the pen
        LDA r6, PNSZ_V
        LDA r0, RECT+0
        ADD r0, r6
        STA r0, RECT2+0
        LDA r1, RECT+1
        ADD r1, r5
        STA r1, RECT2+1
        LDA r2, RECT+2
        SUB r2, r6
        STA r2, RECT2+2
        LDA r3, RECT+3
        SUB r3, r5
        STA r3, RECT2+3
        CMP r1, r3
        BGE rs_ni
        CMP r0, r2
        BGE rs_ni
        LDI r7, #1
        STA r7, RS_HI
rs_ni:  LDA r7, RS_OW               ; iw = ow > 2 pw ? ow - 2 pw : 0
        MOV r8, r5
        ADD r8, r8
        CMP r7, r8
        BLE rs_iw0
        SUB r7, r8
        B rs_iw1
rs_iw0: CLR r7
rs_iw1: STA r7, RS_IW
        LDA r7, RS_OH
        MOV r8, r6
        ADD r8, r8
        CMP r7, r8
        BLE rs_ih0
        SUB r7, r8
        B rs_ih1
rs_ih0: CLR r7
rs_ih1: STA r7, RS_IH
rs_go:  CALL pl_setup
        LDA r0, RECT+0
        STA r0, RS_Y
rs_row: LDA r12, RS_Y
        LDA r1, RECT+2
        CMP r12, r1
        JGE main
        LDI r8, #RECT
        LDA r9, RS_OW
        LDA r10, RS_OH
        CLR r11
        CALL extent
        STA r0, RS_OL
        STA r1, RS_ORR
        LDA r4, RS_HI
        TST r4, r4
        BEQ rs_one
        LDA r12, RS_Y
        LDA r4, RECT2+0
        CMP r12, r4
        BLT rs_one
        LDA r4, RECT2+2
        CMP r12, r4
        BGE rs_one
        LDI r8, #RECT2
        LDA r9, RS_IW
        LDA r10, RS_IH
        LDI r11, #1
        CALL extent
        LDA r2, RS_OL
        CMP r0, r2
        BGE rs_s1
        MOV r0, r2                  ; il = max(il, ol)
rs_s1:  LDA r3, RS_ORR
        CMP r1, r3
        BLE rs_s2
        MOV r1, r3                  ; ir = min(ir, orr)
rs_s2:  CMP r0, r1
        BGE rs_one                  ; no hole: one span
        STA r0, RS_IL
        STA r1, RS_IR
        LDA r1, RS_OL
        LDA r3, RS_IL
        CALL span_y
        LDA r1, RS_IR
        LDA r3, RS_ORR
        CALL span_y
        B rs_next
rs_one: LDA r1, RS_OL
        LDA r3, RS_ORR
        CALL span_y
rs_next:
        LDA r0, RS_Y
        INC r0
        STA r0, RS_Y
        JMP rs_row

; span_y: the row RS_Y from r1 to r3 (exclusive) through the clip list
span_y: CMP r1, r3
        BGE spy_r
        LDA r0, RS_Y
        MOV r2, r0
        INC r2
        JMP pl_clip
spy_r:  RET

; extent: r8 = &rect, r9 = ow, r10 = oh, r11 = slot, r12 = y -> r0 = left, r1 = right of the row
extent: STA r8, RX_PTR
        LD r0, [r8+3]
        LD r1, [r8+1]
        SUB r0, r1                  ; w
        LD r2, [r8+2]
        LD r3, [r8+0]
        SUB r2, r3                  ; h
        MOV r4, r12
        SUB r4, r3                  ; i
        CMP r0, r9
        BGE ex_1
        MOV r9, r0
ex_1:   CMP r2, r10
        BGE ex_2
        MOV r10, r2
ex_2:   CLR r5                      ; inset
        TST r9, r9
        BEQ ex_d
        TST r10, r10
        BEQ ex_d
        MOV r6, r10
        SHR r6, #1                  ; tr
        MOV r7, r10
        SUB r7, r6                  ; br
        CMP r4, r6
        BLT ex_t                    ; the top corner: k = i
        MOV r6, r2
        SUB r6, r7                  ; h - br
        CMP r4, r6
        BLT ex_d                    ; between the corners: no inset
        MOV r6, r2
        SUB r6, r4                  ; h - i
        MOV r4, r10
        SUB r4, r6                  ; k = oh - (h - i)
ex_t:   CALL ell_inset
ex_d:   LDA r8, RX_PTR
        LD r0, [r8+1]
        ADD r0, r5
        LD r1, [r8+3]
        SUB r1, r5
        RET

; ell_inset: r9 = ow, r10 = oh, r11 = slot, r4 = row -> r5 = how far the row is short of the left edge
ell_inset:
        MOV r6, r11
        SHL r6, #1
        LDI r7, #IT_OW0
        ADD r6, r7
        LD r7, [r6+0]
        CMP r7, r9
        BNE eli_b
        LD r7, [r6+1]
        CMP r7, r10
        BEQ eli_c
eli_b:  STA r4, T2                  ; the table of this slot is of another shape: build it
        STA r11, T3
        CALL it_build
        LDA r4, T2
        LDA r11, T3
eli_c:  MOV r7, r10
        DEC r7
        SUB r7, r4
        ZEXT r7                     ; rows k and oh - 1 - k are alike
        CMP r7, r4
        BCS eli_f
        MOV r4, r7
eli_f:  MOV r6, r11
        SHL r6, #7
        ADD r6, r4
        LI r7, #IT_TAB
        ADD r6, r7
        LD r5, [r6+0]
        RET

; it_build: r9 = ow, r10 = oh, r11 = slot: fill the table of the slot.  m is the largest integer with
; m^2 oh^2 <= ow^2 (oh^2 - ay^2); p = m^2 oh^2, dn = oh^2 (2 m + 1) (the step to m + 1), lim = ow^2 (oh^2 - ay^2),
; k = the step of lim to the next row.  32 bit values are register pairs (lo, hi).
;   r0 m  r1 j  r3 table pointer  r4:r5 p  r6:r7 dn  r8:r9 lim  r10:r11 k  r12:r13 temporary  r15 = 0
it_build:
        STA r9, T4                  ; ow
        STA r10, T5                 ; oh
        STA r11, T7                 ; slot
        MOV r14, r11
        SHL r14, #7
        LI r3, #IT_TAB
        ADD r3, r14
        CLR r15
        MOV r0, r9
        MUL r0, r9                  ; ow2 (fits 16 bit)
        MOV r1, r0
        SHL r1, #3
        STA r1, T8                  ; eight_ow2 = ow2 << 3
        MOV r1, r0
        SHR r1, #13
        STA r1, T9
        MOV r1, r10
        MUL r1, r10                 ; oh2
        MOV r6, r1                  ; dn = oh2
        CLR r7
        MOV r2, r1
        ADD r2, r2
        STA r2, T10                 ; two_oh2 = oh2 << 1
        MOV r2, r1
        SHR r2, #15
        STA r2, T11
        CLR r4                      ; p = 0
        CLR r5
        MOV r2, r10
        ADD r2, r2
        DEC r2                      ; 2 oh - 1
        MOV r8, r0
        MUL r8, r2
        MFH r9                      ; lim = ow2 * (2 oh - 1)   (ay = oh - 1 for row 0)
        MOV r2, r10
        DEC r2
        SHR r2, #1                  ; hh = (oh - 1) >> 1: the last row of the top half
        STA r2, T12
        CLR r10                     ; k = hh ? ow2 * (4 oh - 8) : 0
        CLR r11
        TST r2, r2
        BEQ itb_k0
        LDA r2, T5
        SHL r2, #2
        SUB r2, #8
        MOV r10, r0
        MUL r10, r2
        MFH r11
itb_k0: LDA r2, T4
        DEC r2
        STA r2, T13                 ; ow - 1
        CLR r0                      ; m
        CLR r1                      ; j
itb_w:  MOV r12, r4                 ; t = p + dn
        ADD r12, r6
        MOV r13, r5
        ADC r13, r7
        CMP r13, r9                 ; t <= lim (unsigned 32 bit)?
        BCC itb_y
        BNE itb_n
        CMP r12, r8
        BHI itb_n
itb_y:  MOV r4, r12                 ; yes: m + 1 still fits
        MOV r5, r13
        LDA r14, T10
        ADD r6, r14
        LDA r14, T11
        ADC r7, r14
        INC r0
        B itb_w
itb_n:  LDA r14, T13                ; the inset of row j: 0 from m >= ow - 1, else (ow - m) / 2
        CMP r0, r14
        BCS itb_z
        LDA r14, T4
        SUB r14, r0
        SHR r14, #1
        B itb_s
itb_z:  CLR r14
itb_s:  ST r14, [r3+0]
        INC r3
        LDA r14, T12
        CMP r1, r14
        BEQ itb_e
        INC r1
        ADD r8, r10                 ; lim += k
        ADC r9, r11
        LDA r14, T8                 ; k -= eight_ow2
        SUB r10, r14
        LDA r14, T9
        SBC r11, r14
        B itb_w
itb_e:  LDA r14, T7                 ; remember the shape of the table
        SHL r14, #1
        LDI r2, #IT_OW0
        ADD r14, r2
        LDA r2, T4
        ST r2, [r14+0]
        LDA r2, T5
        ST r2, [r14+1]
        RET
