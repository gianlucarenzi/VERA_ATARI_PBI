; qd_pic.s - pictures: the engine writes the commands it executes into the VRAM and runs them again from there.
;
;   REC_BEGIN vram_lo16 vram_hi8 max16  from the next command on, every byte of the command stream (the FIFO) is also written
;                                       to the VRAM from this address, at most max bytes (REC_END's opcode counts: the list can be
;                                       max - 1); the commands are executed as usual
;   REC_END -> len16                    stops the record; the answer is the number of bytes recorded, REC_END itself not counted;
;                                       0 when the list did not fit in max (the drawing was done all the same: draw it again from the FIFO)
;   EXEC_LIST vram_lo16 vram_hi8 len16  the next len bytes of the command stream are taken from the VRAM at this address instead
;                                       of the FIFO (the commands in them run as if the CPU had sent them), then the FIFO again
;
; The hardware does the byte moving (qde_sys.v: sa/sn for the stream, ra/rn/rec for the record); the firmware only sets the
; registers.  EXEC_LIST inside a list replaces the rest of it (a jump, not a call).  A list holds whole commands.

h_rec_begin:
        RD16 r0
        RD8 r1
        RD16 r2
        OUT RLIM, r2
        OUT RADR, r0                 ; the address, and the count and the overflow back to 0
        AND r1, #1
        ADD r1, #2                   ; bit 1: the record is on
        OUT RCTL, r1
        JMP main

h_rec_end:
        CLR r0
        OUT RCTL, r0                 ; the record off: REC_END's own opcode was the last byte it wrote
        IN r0, RLEN
        DEC r0
        WR16 r0
        JMP main

h_exec_list:
        RD16 r0                      ; all three operands first: when this runs inside a list they come from that list
        RD8 r1
        RD16 r2
        OUT SADR, r0
        AND r1, #1
        OUT SHI, r1
        OUT SLEN, r2                 ; the count starts the stream
        JMP main
