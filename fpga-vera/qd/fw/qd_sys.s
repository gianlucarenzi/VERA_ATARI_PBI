; qd_sys.s - the commands for the cursor, the display and the interrupt.

; CURSOR_POS x16 y16: the top left corner of the 16x16 cursor on the screen (two's complement)
h_cursor_pos:
        RD16 r0
        OUT CURX, r0
        RD16 r0
        OUT CURY, r0
        JMP main

; CURSOR_SHAPE lo16 hi8: VRAM address of the image (32 bytes of data, then 32 of mask; 4 aligned)
h_cursor_shape:
        RD16 r0
        RD8 r1
        SHR r0, #2                  ; word address = address >> 2
        SHL r1, #14
        OR r0, r1
        OUT CURP, r0
        JMP main

h_cursor_show:
        RD8 r0
        OUT CURC, r0
        JMP main

; VIDEO_COLORS col0_16 col1_16: pixel 0 and pixel 1, 12 bit RGB
h_video_colors:
        RD16 r0
        OUT COL0, r0
        RD16 r0
        OUT COL1, r0
        JMP main

; VIDEO_BASE lo16 hi8: VRAM address of the displayed bitmap (4 aligned); page flipping
h_video_base:
        RD16 r0
        RD8 r1
        SHR r0, #2
        SHL r1, #14
        OR r0, r1
        OUT FBASE, r0
        JMP main

h_video_enable:
        RD8 r0
        OUT VCTL, r0
        JMP main

h_irq:  OUT IRQ, r0
        JMP main

; GET_VERSION -> 16 bit: the interface version in the low byte, bit 15 the simulation build, bit 8 the pictures (REC_BEGIN, REC_END, EXEC_LIST)
h_get_version:
        IN r0, VERS
        LDI r1, #1
        SWAP r1                      ; $0100
        OR r0, r1
        WR16 r0
        JMP main
