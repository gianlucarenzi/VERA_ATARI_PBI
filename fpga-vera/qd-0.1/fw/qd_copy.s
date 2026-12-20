; qd_copy.s - CopyBits, ScrollRect, MoveRect and the rectangle subroutines they need.

; rect_sect: r8 = &A, r9 = &B, r10 = &out (rectangles T L B R in the data memory).  out may be A.
; Returns r0 = 1 when they intersect (out = the intersection), 0 when not (out = 0 0 0 0).
; r8, r9, r10 are kept; r1..r5 are destroyed.
rect_sect:
        LD r1, [r8+1]
        LD r2, [r9+1]
        MAXS r1, r2                 ; L
        LD r3, [r8+0]
        LD r2, [r9+0]
        MAXS r3, r2                 ; T
        LD r4, [r8+3]
        LD r2, [r9+3]
        MINS r4, r2                 ; R
        LD r5, [r8+2]
        LD r2, [r9+2]
        MINS r5, r2                 ; B
        CMP r1, r4
        BGE rse_e
        CMP r3, r5
        BGE rse_e
        ST r3, [r10+0]
        ST r1, [r10+1]
        ST r5, [r10+2]
        ST r4, [r10+3]
        LDI r0, #1
        RET
rse_e:  CLR r0
        ST r0, [r10+0]
        ST r0, [r10+1]
        ST r0, [r10+2]
        ST r0, [r10+3]
        RET

; rect_sub: r8 = &A, r9 = &B: A minus B as up to 4 rectangles in REST, their number in REST_N.
rect_sub:
        CLR r0
        STA r0, REST_N
        LD r1, [r8+1]
        LD r2, [r8+3]
        CMP r1, r2
        BGE rsb_r                   ; A is empty
        LD r1, [r8+0]
        LD r2, [r8+2]
        CMP r1, r2
        BGE rsb_r
        LDI r10, #RECT3
        CALL rect_sect              ; s = A and B
        LDI r12, #REST
        TST r0, r0
        BNE rsb_s
        LD r1, [r8+0]               ; no overlap: the answer is A
        ST r1, [r12+0]
        LD r1, [r8+1]
        ST r1, [r12+1]
        LD r1, [r8+2]
        ST r1, [r12+2]
        LD r1, [r8+3]
        ST r1, [r12+3]
        LDI r0, #1
        STA r0, REST_N
rsb_r:  RET
rsb_s:  LDA r1, RECT3+0             ; s.top
        LD r2, [r8+0]               ; a.top
        CMP r1, r2
        BLE rsb_2
        LD r3, [r8+1]               ; the band above: a.left a.top a.right s.top
        ST r2, [r12+0]
        ST r3, [r12+1]
        ST r1, [r12+2]
        LD r3, [r8+3]
        ST r3, [r12+3]
        ADD r12, #4
rsb_2:  LDA r1, RECT3+2             ; s.bottom
        LD r2, [r8+2]               ; a.bottom
        CMP r1, r2
        BGE rsb_3
        LD r3, [r8+1]               ; the band below: a.left s.bottom a.right a.bottom
        ST r1, [r12+0]
        ST r3, [r12+1]
        ST r2, [r12+2]
        LD r3, [r8+3]
        ST r3, [r12+3]
        ADD r12, #4
rsb_3:  LDA r1, RECT3+1             ; s.left
        LD r2, [r8+1]               ; a.left
        CMP r1, r2
        BLE rsb_4
        LDA r3, RECT3+0             ; the band to the left: a.left s.top s.left s.bottom
        ST r3, [r12+0]
        ST r2, [r12+1]
        LDA r3, RECT3+2
        ST r3, [r12+2]
        ST r1, [r12+3]
        ADD r12, #4
rsb_4:  LDA r1, RECT3+3             ; s.right
        LD r2, [r8+3]               ; a.right
        CMP r1, r2
        BGE rsb_5
        LDA r3, RECT3+0             ; the band to the right: s.right s.top a.right s.bottom
        ST r3, [r12+0]
        ST r1, [r12+1]
        LDA r3, RECT3+2
        ST r3, [r12+2]
        ST r2, [r12+3]
        ADD r12, #4
rsb_5:  LDI r1, #REST
        SUB r12, r1
        SHR r12, #2
        STA r12, REST_N
        RET

; ---- COPY_BITS vram_lo16 vram_hi8 rowbytes16  bounds(T L B R)  srcRect  dstRect  mode8
h_copy_bits:
        RD16 r0
        STA r0, SB_L
        RD8 r0
        STA r0, SB_H
        RD16 r0
        STA r0, SB_RB
        GETRECT SB_BT
        GETRECT SR_T
        GETRECT DR_T
        RD8 r0
        STA r0, CB_MODE
        CALL cb_run
        JMP main

; ---- COPY_BITS_RAM rowbytes16  bounds  srcRect  dstRect  mode8  then rowbytes * height bytes of pixels
; (at most 2048): the engine parks them in the VRAM buffer and copies from there.
h_copy_bits_ram:
        RD16 r0
        STA r0, SB_RB
        GETRECT SB_BT
        GETRECT SR_T
        GETRECT DR_T
        RD8 r0
        STA r0, CB_MODE
        LDA r0, BUF_L
        STA r0, SB_L
        LDA r1, BUF_H
        STA r1, SB_H
        VSEEK1 r0, r1
        LDA r2, SB_RB
        LDA r3, SB_BB
        LDA r4, SB_BT
        SUB r3, r4
        CMP r3, #1
        BLT cbr_go
        MUL r2, r3
        MFH r4
        LI r5, #2048
        TST r4, r4
        BNE cbr_cap                 ; more than 64 KB
        CMP r2, r5
        BLS cbr_n
cbr_cap: MOV r2, r5                 ; at most 2048 bytes
cbr_n:  TST r2, r2
        BEQ cbr_go
cbr_l:  IN r5, GETB
        OUT VWR, r5
        DEC r2
        BNE cbr_l
cbr_go: CALL cb_run
        JMP main

; ---- SCROLL_RECT T L B R dh dv: the pixels move, what is uncovered gets the background pattern
h_scroll_rect:
        GETRECT RECT
        RD16 r0
        STA r0, T0                  ; dh
        RD16 r0
        STA r0, T1                  ; dv
        LDA r0, RECT+0              ; d = r moved by (dh, dv)
        LDA r1, T1
        ADD r0, r1
        STA r0, RECT2+0
        LDA r0, RECT+1
        LDA r1, T0
        ADD r0, r1
        STA r0, RECT2+1
        LDA r0, RECT+2
        LDA r1, T1
        ADD r0, r1
        STA r0, RECT2+2
        LDA r0, RECT+3
        LDA r1, T0
        ADD r0, r1
        STA r0, RECT2+3
        LDI r8, #RECT2
        LDI r9, #RECT
        MOV r10, r8
        CALL rect_sect              ; d = d and r
        TST r0, r0
        BEQ sc_all
        CALL cb_self                ; the source is the port's own bitmap
        LDA r0, RECT2+0             ; srcRect = d moved back
        LDA r1, T1
        SUB r0, r1
        STA r0, SR_T
        LDA r0, RECT2+1
        LDA r1, T0
        SUB r0, r1
        STA r0, SR_L
        LDA r0, RECT2+2
        LDA r1, T1
        SUB r0, r1
        STA r0, SR_B
        LDA r0, RECT2+3
        LDA r1, T0
        SUB r0, r1
        STA r0, SR_R
        LDA r0, RECT2+0
        STA r0, DR_T
        LDA r0, RECT2+1
        STA r0, DR_L
        LDA r0, RECT2+2
        STA r0, DR_B
        LDA r0, RECT2+3
        STA r0, DR_R
        CLR r0
        STA r0, CB_MODE
        CALL cb_run
        LDI r8, #RECT
        LDI r9, #RECT2
        CALL rect_sub
        JMP sc_erase
sc_all: LDI r1, #REST               ; nothing stays: the whole rectangle is erased
        LDA r0, RECT+0
        ST r0, [r1+0]
        LDA r0, RECT+1
        ST r0, [r1+1]
        LDA r0, RECT+2
        ST r0, [r1+2]
        LDA r0, RECT+3
        ST r0, [r1+3]
        LDI r0, #1
        STA r0, REST_N
sc_erase:
        LDI r0, #BKPAT
        STA r0, PL_PAT
        CLR r0
        STA r0, PL_MODE
        CALL pl_setup               ; (r0..r3 are not read by pl_setup)
        CLR r0
        STA r0, CB_I
sc_el:  LDA r0, CB_I
        LDA r1, REST_N
        CMP r0, r1
        BGE sc_done
        SHL r0, #2
        LDI r4, #REST
        ADD r4, r0
        LD r0, [r4+0]
        LD r1, [r4+1]
        LD r2, [r4+2]
        LD r3, [r4+3]
        CALL pl_clip
        LDA r0, CB_I
        INC r0
        STA r0, CB_I
        B sc_el
sc_done: JMP main

; ---- MOVE_RECT T L B R dh dv: copy r to r + (dh, dv) in the port's bitmap
h_move_rect:
        GETRECT SR_T
        RD16 r0
        STA r0, T0
        RD16 r0
        STA r0, T1
        LDA r0, SR_T
        LDA r1, T1
        ADD r0, r1
        STA r0, DR_T
        LDA r0, SR_L
        LDA r1, T0
        ADD r0, r1
        STA r0, DR_L
        LDA r0, SR_B
        LDA r1, T1
        ADD r0, r1
        STA r0, DR_B
        LDA r0, SR_R
        LDA r1, T0
        ADD r0, r1
        STA r0, DR_R
        CALL cb_self
        CLR r0
        STA r0, CB_MODE
        CALL cb_run
        JMP main

; the source bitmap is the one of the port
cb_self:
        LDA r0, BM_L
        STA r0, SB_L
        LDA r0, BM_H
        STA r0, SB_H
        LDA r0, ROWB
        STA r0, SB_RB
        LDA r0, BND_T
        STA r0, SB_BT
        LDA r0, BND_L
        STA r0, SB_BL
        LDA r0, BND_B
        STA r0, SB_BB
        LDA r0, BND_R
        STA r0, SB_BR
        RET

; cb_run: CopyBits from SB / SR to the port's bitmap DR, in CB_MODE, through the clip list.
cb_run:
        LDA r0, DR_R
        LDA r1, DR_L
        SUB r0, r1                  ; w
        LDA r2, DR_B
        LDA r3, DR_T
        SUB r2, r3                  ; h
        CMP r0, #1
        JLT cb_ret
        CMP r2, #1
        JLT cb_ret
        LDA r4, SR_L
        LDA r5, SR_T
        SUB r1, r4                  ; dh = dst.left - src.left
        SUB r3, r5                  ; dv = dst.top - src.top
        STA r1, CB_DH
        STA r3, CB_DV
        MOV r6, r4                  ; avail = (src rect of the size of the destination) and the source bounds
        LDA r7, SB_BL
        MAXS r6, r7                 ; L
        MOV r8, r5
        LDA r7, SB_BT
        MAXS r8, r7                 ; T
        ADD r4, r0
        LDA r7, SB_BR
        MINS r4, r7                 ; R
        ADD r5, r2
        LDA r7, SB_BB
        MINS r5, r7                 ; B
        CMP r6, r4
        JGE cb_ret
        CMP r8, r5
        JGE cb_ret
        ADD r6, r1                  ; moved to the destination
        ADD r4, r1
        ADD r8, r3
        ADD r5, r3
        STA r6, AV_L
        STA r4, AV_R
        STA r8, AV_T
        STA r5, AV_B
        LDA r0, BND_L               ; dxs = dst.bounds.left - src.bounds.left - dh
        LDA r2, SB_BL
        SUB r0, r2
        SUB r0, r1
        STA r0, CB_DXS
        LDA r0, BND_T
        LDA r2, SB_BT
        SUB r0, r2
        SUB r0, r3
        STA r0, CB_DYS
        CLR r15
        STA r15, CB_N
        LDI r9, #CLIP
        LDA r10, NCLIP
cb_cl:  TST r10, r10
        BEQ cb_cd
        LD r0, [r9+0]
        LD r1, [r9+1]
        LD r2, [r9+2]
        LD r3, [r9+3]
        LDA r4, AV_T
        MAXS r0, r4
        LDA r4, AV_L
        MAXS r1, r4
        LDA r4, AV_B
        MINS r2, r4
        LDA r4, AV_R
        MINS r3, r4
        CMP r1, r3
        BGE cb_cn
        CMP r0, r2
        BGE cb_cn
        LDA r4, BND_T               ; to the pixels of the bitmap, clamped to it
        SUB r0, r4
        SUB r2, r4
        LDA r4, BND_L
        SUB r1, r4
        SUB r3, r4
        MAXS r0, r15
        MAXS r1, r15
        LDA r4, BND_R
        LDA r5, BND_L
        SUB r4, r5
        MINS r3, r4
        LDA r4, BND_B
        LDA r5, BND_T
        SUB r4, r5
        MINS r2, r4
        CMP r1, r3
        BGE cb_cn
        CMP r0, r2
        BGE cb_cn
        LDA r4, CB_N
        MOV r5, r4
        SHL r5, #2
        LDI r6, #PIECES
        ADD r5, r6
        ST r0, [r5+0]
        ST r1, [r5+1]
        ST r2, [r5+2]
        ST r3, [r5+3]
        INC r4
        STA r4, CB_N
cb_cn:  ADD r9, #4
        DEC r10
        B cb_cl
cb_cd:  LDA r1, CB_N
        TST r1, r1
        BEQ cb_ret
        LDI r9, #PIECES
        CMP r1, #1
        BLE cb_fwd                  ; one piece: no ordering
        LDA r2, SB_L                ; several pieces of the same bitmap: order them so that no piece
        LDA r3, BM_L                ; writes where another one still has to read
        CMP r2, r3
        BNE cb_fwd
        LDA r2, SB_H
        LDA r3, BM_H
        CMP r2, r3
        BNE cb_fwd
        JMP cb_order
cb_fwd: CLR r0
        STA r0, CB_K
cb_fl:  LDA r0, CB_K
        LDA r1, CB_N
        CMP r0, r1
        BGE cb_ret
        SHL r0, #2
        LDI r2, #PIECES
        ADD r0, r2
        CALL cb_blit
        LDA r0, CB_K
        INC r0
        STA r0, CB_K
        B cb_fl
cb_ret: RET

cb_order:
        CLR r0
        STA r0, CB_USED
        STA r0, CB_K
cb_kl:  LDA r0, CB_K
        LDA r1, CB_N
        CMP r0, r1
        BGE cb_ret
        LDA r2, CB_USED
        CLR r0                      ; i
cb_il:  LDI r3, #1
        SHL r3, r0
        MOV r4, r2
        AND r4, r3
        BNE cb_inext                ; i is already done
        MOV r8, r0
        SHL r8, #2
        LDI r9, #PIECES
        ADD r8, r9
        LD r10, [r8+0]              ; piece i
        LD r11, [r8+1]
        LD r12, [r8+2]
        LD r13, [r8+3]
        LDA r14, CB_DXS
        LDA r15, CB_DYS
        CLR r5                      ; j
cb_jl:  CMP r5, r1
        BGE cb_ifound               ; no other piece reads what i writes: i goes now
        CMP r5, r0
        BEQ cb_jn
        LDI r6, #1
        SHL r6, r5
        AND r6, r2
        BNE cb_jn                   ; j is done: it reads nothing any more
        LD r4, [r9+1]               ; the area j reads, moved by (dxs, dys), against the one i writes
        ADD r4, r14
        MAXS r4, r11
        LD r6, [r9+3]
        ADD r6, r14
        MINS r6, r13
        CMP r4, r6
        BGE cb_jn
        LD r4, [r9+0]
        ADD r4, r15
        MAXS r4, r10
        LD r6, [r9+2]
        ADD r6, r15
        MINS r6, r12
        CMP r4, r6
        BLT cb_inext                ; it would clobber what j has still to read
cb_jn:  INC r5
        ADD r9, #4
        B cb_jl
cb_inext:
        INC r0
        CMP r0, r1
        BLT cb_il
        CLR r0                      ; none is safe: the first one not done
cb_fu:  LDI r3, #1
        SHL r3, r0
        MOV r4, r2
        AND r4, r3
        BEQ cb_ifound
        INC r0
        B cb_fu
cb_ifound:
        LDI r3, #1
        SHL r3, r0
        OR r2, r3
        STA r2, CB_USED
        SHL r0, #2
        LDI r2, #PIECES
        ADD r0, r2
        CALL cb_blit
        LDA r0, CB_K
        INC r0
        STA r0, CB_K
        B cb_kl

; cb_blit: r0 = &piece (T L B R in pixels of the destination bitmap) -> one blitter copy
cb_blit:
        LD r1, [r0+0]
        LD r2, [r0+1]
        LD r3, [r0+2]
        LD r4, [r0+3]
        MOV r5, r4
        SUB r5, r2
        DEC r5
        STA r5, T0                  ; WM1
        MOV r5, r3
        SUB r5, r1
        DEC r5
        STA r5, T1                  ; HM1
        CLR r15
        LDA r5, ROWB                ; destination: bitmap + top * rowbytes + (left >> 3)
        MOV r6, r1
        MUL r6, r5
        MFH r7
        MOV r9, r2
        SHR r9, #3
        ADD r6, r9
        ADC r7, r15
        LDA r9, BM_L
        ADD r6, r9
        LDA r9, BM_H
        ADC r7, r9
        MOV r8, r2
        AND r8, #7                  ; DBIT
        LDA r9, CB_DXS              ; the source pixel: (left + dxs, top + dys)
        ADD r2, r9
        LDA r9, CB_DYS
        ADD r1, r9
        LDA r5, SB_RB
        MUL r1, r5
        MFH r10
        MOV r9, r2
        SHR r9, #3
        ADD r1, r9
        ADC r10, r15
        LDA r9, SB_L
        ADD r1, r9
        LDA r9, SB_H
        ADC r10, r9
        AND r2, #7                  ; SBIT
        MOV r11, r6                 ; the destination is after the source in memory (bit addresses)?
        SHL r11, #3
        OR r11, r8
        MOV r12, r6
        SHR r12, #13
        MOV r13, r7
        SHL r13, #3
        OR r12, r13
        MOV r13, r1
        SHL r13, #3
        OR r13, r2
        MOV r14, r1
        SHR r14, #13
        MOV r9, r10
        SHL r9, #3
        OR r14, r9
        CLR r5                      ; r5 = 1: backwards
        CMP r12, r14
        BHI cbb_rev
        BNE cbb_prog
        CMP r11, r13
        BLS cbb_prog
cbb_rev:
        LDI r5, #1
        LDA r9, T1                  ; the last row: + (height - 1) * pitch
        LDA r13, ROWB
        MUL r13, r9
        MFH r14
        ADD r6, r13
        ADC r7, r14
        LDA r13, SB_RB
        MUL r13, r9
        MFH r14
        ADD r1, r13
        ADC r10, r14
cbb_prog:
        LDA r9, ROWB
        LDA r11, SB_RB
        TST r5, r5
        BEQ cbb_p
        NEG r9, r9
        NEG r11, r11
cbb_p:  OUT BIDX, r15
        OUTW BDAT, r6               ; 00-01 DST
        OUT BDAT, r7                ; 02
        OUT BDAT, r8                ; 03 DBIT
        OUTW BDAT, r1               ; 04-05 SRC
        OUT BDAT, r10               ; 06
        OUT BDAT, r2                ; 07 SBIT
        OUTW BDAT, r9               ; 08-09 DPITCH
        OUTW BDAT, r11              ; 0A-0B SPITCH
        LDA r9, T0
        OUTW BDAT, r9               ; 0C-0D WM1
        LDA r9, T1
        OUTW BDAT, r9               ; 0E-0F HM1
        LDA r9, CB_MODE
        AND r9, #7
        LI r11, roptab
        ADD r11, r9
        LDP r9, [r11]
        OUT BDAT, r9                ; 10 ROP
        LDI r9, #2                  ; 11 MODE: copy
        SHL r5, #2
        ADD r9, r5                  ; + REVX
        OUT BDAT, r9
        LDI r9, #1
        OUT BGO, r9
        RET
