; qd_cmask.s - COPY_MASK (QuickDraw CopyMask): where the mask is black the pixel of the source replaces the pixel of the port.
;   COPY_MASK  src vram_lo16 vram_hi8 rowbytes16 bounds  mask vram_lo16 vram_hi8 rowbytes16 bounds  srcRect maskRect dstRect
; The sizes are those of dstRect (no scaling); srcRect and maskRect give the top left; only pixels that exist in both bitmaps
; are touched.  Both bitmaps are in the VRAM.  The work is done in bands of the VRAM buffer (the one of COPY_BITS_RAM) with four
; copies:  tmp = mask;  tmp &= source;  port &= ~mask;  port |= tmp.
; The room is the oval tables' (they are forgotten): 11 words a bitmap (the 7 of SB_L .. SB_BR and the top left of its rectangle).
.equ CM_S,      0x100   ; the source: SB_L .. SR_R as laid out at 0xB0
.equ CM_M,      0x10B   ; the mask
.equ CM_D,      0x116   ; destination rectangle T L B R
.equ CM_E,      0x11A   ; the part to work on
.equ CM_SAV,    0x11E   ; the port block BM_L .. CLIP0, 12 words, while the buffer is the port
.equ CMY,       0x7C    ; top of the next band
.equ CMB,       0x7D    ; bottom of this band
.equ CMR,       0x7E    ; bytes a row of the buffer
.equ CMN,       0x7F    ; rows a band

; blk: copy r2 words from DM[r0..] to DM[r1..]
blk:    LD r3, [r0+0]
        ST r3, [r1+0]
        INC r0
        INC r1
        DEC r2
        BNE blk
        RET

; cm_bm: read a bitmap (vram lo16, hi8, rowbytes16, bounds) into SB_L .. SB_BR, then keep it at r1
cm_bm:  STA r1, T15
        RD16 r0
        STA r0, SB_L
        RD8 r0
        STA r0, SB_H
        RD16 r0
        STA r0, SB_RB
        GETRECT SB_BT
        LDA r1, T15
        LDI r0, #SB_L
        LDI r2, #7
        JMP blk

; cm_rc: read a rectangle and keep it at r1
cm_rc:  STA r1, T15
        GETRECT SR_T
        LDA r1, T15
        LDI r0, #SR_T
        LDI r2, #4
        JMP blk

; cm_sect: E = E and the bounds of the bitmap r8 moved so that its rectangle's top left lies on the destination's
cm_sect:
        LI r9, #CM_D
        LD r1, [r8+7]
        LD r2, [r9+0]
        SUB r2, r1                  ; dv
        LD r1, [r8+8]
        LD r3, [r9+1]
        SUB r3, r1                  ; dh
        LD r1, [r8+3]
        ADD r1, r2
        STA r1, RECT2+0
        LD r1, [r8+4]
        ADD r1, r3
        STA r1, RECT2+1
        LD r1, [r8+5]
        ADD r1, r2
        STA r1, RECT2+2
        LD r1, [r8+6]
        ADD r1, r3
        STA r1, RECT2+3
        LI r8, #CM_E
        LDI r9, #RECT2
        MOV r10, r8
        JMP rect_sect

; cm_step: CopyBits of the bitmap r8 (laid out as at CM_S) onto the band DR_T .. DR_R in the mode r6
cm_step:
        STA r6, CB_MODE
        MOV r0, r8
        LDI r1, #SB_L
        LDI r2, #11
        CALL blk
        LI r9, #CM_D
        LD r1, [r9+0]
        LDA r2, DR_T
        SUB r2, r1
        LDA r3, SR_T
        ADD r3, r2
        STA r3, SR_T
        LD r1, [r9+1]
        LDA r2, DR_L
        SUB r2, r1
        LDA r3, SR_L
        ADD r3, r2
        STA r3, SR_L
        JMP cb_run

h_copy_mask:
        LI r1, #CM_S
        CALL cm_bm
        LI r1, #CM_M
        CALL cm_bm
        LI r1, #CM_S+7
        CALL cm_rc
        LI r1, #CM_M+7
        CALL cm_rc
        LI r1, #CM_D
        CALL cm_rc
        CLR r0
        STA r0, IT_OW0
        STA r0, IT_OW1
        LI r0, #CM_D
        LI r1, #CM_E
        LDI r2, #4
        CALL blk
        LI r8, #CM_S
        CALL cm_sect
        TST r0, r0
        JEQ main
        LI r8, #CM_M
        CALL cm_sect
        TST r0, r0
        JEQ main
        LI r8, #CM_E
        LDI r9, #BND_T
        MOV r10, r8
        CALL rect_sect
        TST r0, r0
        JEQ main
        LI r9, #CM_E
        LD r1, [r9+1]
        LD r2, [r9+3]
        SUB r2, r1
        ADD r2, #7
        SHR r2, #3                  ; bytes a row
        LI r3, #2048
        CMP r2, r3
        JHI main                    ; too wide for the buffer
        STA r2, CMR
        LDI r4, #128                ; rows a band: as many as fit in 2048 bytes
cm_r:   MOV r5, r4
        MUL r5, r2
        MFH r6
        TST r6, r6
        BNE cm_h
        CMP r5, r3
        BLS cm_o
cm_h:   SHR r4, #1
        B cm_r
cm_o:   STA r4, CMN
        LD r1, [r9+0]
        STA r1, CMY
cm_band:
        LI r9, #CM_E
        LDA r0, CMY
        LD r1, [r9+2]
        CMP r0, r1
        JGE main
        LDA r2, CMN
        ADD r2, r0
        MINS r2, r1                 ; bottom of the band
        STA r2, CMB
        STA r0, DR_T
        STA r2, DR_B
        LD r3, [r9+1]
        STA r3, DR_L
        LD r4, [r9+3]
        STA r4, DR_R
        LDI r0, #BM_L               ; the buffer becomes the port
        LI r1, #CM_SAV
        LDI r2, #12
        CALL blk
        LDA r0, BUF_L
        STA r0, BM_L
        LDA r0, BUF_H
        STA r0, BM_H
        LDA r0, CMR
        STA r0, ROWB
        LDA r1, DR_T
        LDA r2, DR_L
        LDA r3, DR_B
        LDA r4, DR_R
        STA r1, BND_T
        STA r2, BND_L
        STA r3, BND_B
        STA r4, BND_R
        STA r1, CLIP
        STA r2, CLIP+1
        STA r3, CLIP+2
        STA r4, CLIP+3
        LDI r0, #1
        STA r0, NCLIP
        LI r8, #CM_M
        LDI r6, #0
        CALL cm_step                ; tmp = mask
        LI r8, #CM_S
        LDI r6, #7
        CALL cm_step                ; tmp &= source
        LI r0, #CM_SAV              ; the port is back
        LDI r1, #BM_L
        LDI r2, #12
        CALL blk
        LI r8, #CM_M
        LDI r6, #3
        CALL cm_step                ; port &= ~mask
        LDA r0, BUF_L               ; port |= tmp
        STA r0, SB_L
        LDA r0, BUF_H
        STA r0, SB_H
        LDA r0, CMR
        STA r0, SB_RB
        LDA r1, DR_T
        STA r1, SB_BT
        STA r1, SR_T
        LDA r2, DR_L
        STA r2, SB_BL
        STA r2, SR_L
        LDA r3, DR_B
        STA r3, SB_BB
        LDA r4, DR_R
        STA r4, SB_BR
        LDI r0, #1
        STA r0, CB_MODE
        CALL cb_run
        LDA r0, CMB
        STA r0, CMY
        JMP cm_band
