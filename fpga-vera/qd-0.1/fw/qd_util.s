; qd_util.s - the rectangle utilities, which answer through the result FIFO.

; put_rect: r8 = &rect: write T L B R as 16 bit values
put_rect:
        LD r0, [r8+0]
        WR16 r0
        LD r0, [r8+1]
        WR16 r0
        LD r0, [r8+2]
        WR16 r0
        LD r0, [r8+3]
        WR16 r0
        RET

; SECT_RECT a b -> flag8 (1: they intersect), T L B R of the intersection (0 0 0 0 when they do not)
h_sect_rect:
        GETRECT RECT
        GETRECT RECT2
        LDI r8, #RECT
        LDI r9, #RECT2
        LDI r10, #RECT3
        CALL rect_sect
        WR8 r0
        LDI r8, #RECT3
        CALL put_rect
        JMP main

; UNION_RECT a b -> T L B R of the smallest rectangle holding both
h_union_rect:
        GETRECT RECT
        GETRECT RECT2
        LDA r0, RECT+0
        LDA r1, RECT2+0
        MINS r0, r1
        STA r0, RECT3+0
        LDA r0, RECT+1
        LDA r1, RECT2+1
        MINS r0, r1
        STA r0, RECT3+1
        LDA r0, RECT+2
        LDA r1, RECT2+2
        MAXS r0, r1
        STA r0, RECT3+2
        LDA r0, RECT+3
        LDA r1, RECT2+3
        MAXS r0, r1
        STA r0, RECT3+3
        LDI r8, #RECT3
        CALL put_rect
        JMP main

; PT_IN_RECT h v rect -> 1 / 0
h_pt_in_rect:
        RD16 r0
        STA r0, T0                  ; (GETRECT uses r0)
        RD16 r0
        STA r0, T1
        GETRECT RECT
        LDA r0, T0
        LDA r1, T1
        CLR r4
        LDA r2, RECT+1
        CMP r0, r2
        BLT pt_n
        LDA r2, RECT+3
        CMP r0, r2
        BGE pt_n
        LDA r2, RECT+0
        CMP r1, r2
        BLT pt_n
        LDA r2, RECT+2
        CMP r1, r2
        BGE pt_n
        LDI r4, #1
pt_n:   WR8 r4
        JMP main

; EMPTY_RECT rect -> 1 / 0
h_empty_rect:
        GETRECT RECT
        LDI r4, #1
        LDA r0, RECT+1
        LDA r1, RECT+3
        CMP r0, r1
        BGE em_y
        LDA r0, RECT+0
        LDA r1, RECT+2
        CMP r0, r1
        BGE em_y
        CLR r4
em_y:   WR8 r4
        JMP main

; EQUAL_RECT a b -> 1 / 0
h_equal_rect:
        GETRECT RECT
        GETRECT RECT2
        CLR r4
        LDI r2, #RECT
        LDI r3, #4
eq_l:   LD r0, [r2+0]
        LD r1, [r2+4]
        CMP r0, r1
        BNE eq_n
        INC r2
        DEC r3
        BNE eq_l
        LDI r4, #1
eq_n:   WR8 r4
        JMP main

; SUBTRACT_RECT a b -> n8, then n rectangles (a minus b: up to 4 disjoint rectangles)
h_subtract_rect:
        GETRECT RECT
        GETRECT RECT2
        LDI r8, #RECT
        LDI r9, #RECT2
        CALL rect_sub
        LDA r0, REST_N
        WR8 r0
        CLR r0
        STA r0, CB_I
su_l:   LDA r0, CB_I
        LDA r1, REST_N
        CMP r0, r1
        JGE main
        SHL r0, #2
        LDI r8, #REST
        ADD r8, r0
        CALL put_rect
        LDA r0, CB_I
        INC r0
        STA r0, CB_I
        B su_l

; OFFSET_RECT rect dh dv -> T L B R
h_offset_rect:
        GETRECT RECT
        RD16 r0
        RD16 r1
        LDA r2, RECT+0
        ADD r2, r1
        STA r2, RECT+0
        LDA r2, RECT+2
        ADD r2, r1
        STA r2, RECT+2
        LDA r2, RECT+1
        ADD r2, r0
        STA r2, RECT+1
        LDA r2, RECT+3
        ADD r2, r0
        STA r2, RECT+3
        LDI r8, #RECT
        CALL put_rect
        JMP main

; INSET_RECT rect dh dv -> T L B R
h_inset_rect:
        GETRECT RECT
        RD16 r0
        RD16 r1
        LDA r2, RECT+0
        ADD r2, r1
        STA r2, RECT+0
        LDA r2, RECT+2
        SUB r2, r1
        STA r2, RECT+2
        LDA r2, RECT+1
        ADD r2, r0
        STA r2, RECT+1
        LDA r2, RECT+3
        SUB r2, r0
        STA r2, RECT+3
        LDI r8, #RECT
        CALL put_rect
        JMP main
