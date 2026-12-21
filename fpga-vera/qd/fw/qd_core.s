; qd_core.s - reset, the command loop and the commands that only change the state of the port.

.org 0
reset:
        LDI r0, #255
        LDI r1, #CPAT_BLACK
        LDI r2, #8
rs_blk: ST r0, [r1]
        INC r1
        DEC r2
        BNE rs_blk
        LI r0, DEF_SCR_L
        STA r0, SCR_L
        LDI r0, #DEF_SCR_H
        STA r0, SCR_H
        LI r0, DEF_BUF_L
        STA r0, BUF_L
        LDI r0, #DEF_BUF_H
        STA r0, BUF_H
        LI r0, #0x0FFF               ; white paper, black ink
        OUT COL0, r0
        CLR r0
        OUT COL1, r0
        IN r0, VERS                  ; bit 15: the simulation build, which leaves the VRAM alone
        TST r0, r0
        BMI main
        CALL desktop
        LDI r0, #1                   ; the screen is shown only when it holds the desktop
        OUT VCTL, r0
main:
        IN r0, GETC                  ; the opcode (sleeps here while the command FIFO is empty)
        CMP r0, #127
        BHI main
        LI r1, optab
        ADD r1, r0
        LDP r1, [r1]
        JR r1

h_nop:  JMP main

; ---- INIT_PORT vram_lo16 vram_hi8 rowbytes16 T L B R : a default port on a bitmap
h_init_port:
        RD16 r0
        STA r0, BM_L
        RD8 r0
        STA r0, BM_H
        RD16 r0
        STA r0, ROWB
        GETRECT BND_T
        LDA r0, BND_T
        STA r0, CLIP
        STA r0, PNLOC_V
        LDA r0, BND_L
        STA r0, CLIP+1
        STA r0, PNLOC_H
        LDA r0, BND_B
        STA r0, CLIP+2
        LDA r0, BND_R
        STA r0, CLIP+3
        LDI r0, #1
        STA r0, NCLIP
        STA r0, PNSZ_H
        STA r0, PNSZ_V
        STA r0, TXMODE
        CLR r0
        STA r0, PNMODE
        STA r0, TXFACE
        STA r0, FONT_OK
        STA r0, HOME_OK
        LDI r1, #PNPAT
        LDI r2, #BKPAT
        LDI r3, #255
        LDI r4, #8
ip_l:   ST r3, [r1]
        ST r0, [r2]
        INC r1
        INC r2
        DEC r4
        BNE ip_l
        JMP main

; ---- SET_ORIGIN h v
h_set_origin:
        RD16 r0
        RD16 r1
        LDA r2, BND_R
        LDA r3, BND_L
        SUB r2, r3
        LDA r4, BND_B
        LDA r5, BND_T
        SUB r4, r5
        STA r0, BND_L
        STA r1, BND_T
        ADD r2, r0
        STA r2, BND_R
        ADD r4, r1
        STA r4, BND_B
        JMP main

; ---- CLIP_RECT T L B R
h_clip_rect:
        GETRECT CLIP
        LDI r0, #1
        STA r0, NCLIP
        JMP main

; ---- CLIP_RECTS n8 then n rectangles (only the first 8 are kept)
h_clip_rects:
        RD8 r3
        LDI r2, #CLIP
        CLR r4
cr_l:   TST r3, r3
        BEQ cr_d
        RD16 r5
        RD16 r6
        RD16 r7
        RD16 r8
        CMP r4, #8
        BCS cr_s
        ST r5, [r2+0]
        ST r6, [r2+1]
        ST r7, [r2+2]
        ST r8, [r2+3]
        ADD r2, #4
        INC r4
cr_s:   DEC r3
        BNE cr_l
cr_d:   STA r4, NCLIP
        JMP main

h_pen_size:
        RD16 r0
        RD16 r1
        STA r0, PNSZ_H
        STA r1, PNSZ_V
        JMP main

h_pen_mode:
        RD8 r0
        STA r0, PNMODE
        JMP main

h_pen_pat:
        LDI r1, #PNPAT
        JMP get_pat8
h_back_pat:
        LDI r1, #BKPAT
get_pat8:
        LDI r2, #8
gp_l:   RD8 r0
        ST r0, [r1]
        INC r1
        DEC r2
        BNE gp_l
        JMP main

h_pen_normal:
        LDI r0, #1
        STA r0, PNSZ_H
        STA r0, PNSZ_V
        CLR r0
        STA r0, PNMODE
        LDI r1, #PNPAT
        LDI r2, #8
        LDI r3, #255
pn_l:   ST r3, [r1]
        INC r1
        DEC r2
        BNE pn_l
        JMP main

h_move_to:
        RD16 r0
        RD16 r1
        STA r0, PNLOC_H
        STA r1, PNLOC_V
        JMP main

h_move:
        RD16 r0
        RD16 r1
        LDA r2, PNLOC_H
        ADD r2, r0
        STA r2, PNLOC_H
        LDA r2, PNLOC_V
        ADD r2, r1
        STA r2, PNLOC_V
        JMP main

h_set_scratch:
        RD16 r0
        RD8 r1
        STA r0, SCR_L
        STA r1, SCR_H
        JMP main

h_set_buffer:
        RD16 r0
        RD8 r1
        STA r0, BUF_L
        STA r1, BUF_H
        JMP main

; ---- the port in the VRAM: PORT_WORDS words of 16 bit, low byte first
; SAVE_PORT vaddr_lo16 vaddr_hi8 : write the port there and remember the place
h_save_port:
        RD16 r0
        RD8 r1
        STA r0, HOME_L
        STA r1, HOME_H
        LDI r2, #1
        STA r2, HOME_OK
        CALL port_store
        JMP main

; SET_PORT vaddr : save the current port at its home (if it has one), then load that one
h_set_port:
        RD16 r8
        RD8 r9
        LDA r2, HOME_OK
        TST r2, r2
        BEQ sp_load
        LDA r0, HOME_L
        LDA r1, HOME_H
        CALL port_store
sp_load:
        STA r8, HOME_L
        STA r9, HOME_H
        LDI r2, #1
        STA r2, HOME_OK
        VSEEK1 r8, r9
        LDI r2, #PORT
        LDI r3, #PORT_WORDS
sp_l:   IN r4, VRD
        IN r5, VRD
        SWAP r5
        OR r4, r5
        ST r4, [r2]
        INC r2
        DEC r3
        BNE sp_l
        LDA r0, FONT_OK
        TST r0, r0
        JEQ main
        CALL font_load              ; the decoded font header is not part of the port
        JMP main

; store the port at (r0 = lo16, r1 = hi bit)
port_store:
        VSEEK1 r0, r1
        LDI r2, #PORT
        LDI r3, #PORT_WORDS
ps_l:   LD r4, [r2]
        OUT VWR, r4
        SWAP r4
        OUT VWR, r4
        INC r2
        DEC r3
        BNE ps_l
        RET

; ---- system
h_echo: RD8 r0
        WR8 r0
        JMP main
h_sync: LDI r0, #0x55
        WR8 r0
        JMP main

; ---- the power-on desktop: the 640x480 bitmap at VRAM 0, a 50% gray (pixel (x, y) set when x + y is even)
desktop:
        CLR r15
        STA r15, BM_L
        STA r15, BM_H
        STA r15, BND_T
        STA r15, BND_L
        STA r15, PNLOC_H
        STA r15, PNLOC_V
        STA r15, PNMODE
        STA r15, TXFACE
        STA r15, FONT_OK
        STA r15, HOME_OK
        LDI r0, #80
        STA r0, ROWB
        LI r0, #480
        STA r0, BND_B
        STA r0, CLIP+2
        LI r0, #640
        STA r0, BND_R
        STA r0, CLIP+3
        STA r15, CLIP
        STA r15, CLIP+1
        LDI r0, #1
        STA r0, NCLIP
        STA r0, PNSZ_H
        STA r0, PNSZ_V
        STA r0, TXMODE
        LDI r1, #PNPAT              ; pen black, background white
        LDI r2, #BKPAT
        LDI r3, #255
        LDI r4, #8
dk_p:   ST r3, [r1+0]
        ST r15, [r2+0]
        INC r1
        INC r2
        DEC r4
        BNE dk_p
        LDI r1, #T8                 ; the gray pattern: 0xAA, 0x55, ...
        LDI r2, #4
        LDI r3, #0xAA
        LDI r4, #0x55
dk_g:   ST r3, [r1+0]
        ST r4, [r1+1]
        ADD r1, #2
        DEC r2
        BNE dk_g
        LDI r0, #T8
        STA r0, PL_PAT
        STA r15, PL_MODE
        CLR r0
        CLR r1
        LI r2, #480
        LI r3, #640
        CALL paint_local
        RET
