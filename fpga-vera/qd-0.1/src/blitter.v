// blitter.v - rectangular 1 bpp blitter, a VRAM master of lowest priority.
//
// Registers: a window on the bus registers $1B-$1D (free since the audio was
// removed):
//   $1B  index of the blitter register (6 bits, auto-increment after each
//        access to $1C, wraps at 64)
//   $1C  data of the indexed register (read / write)
//   $1D  write: bit 0 = GO, bit 1 = ABORT, bit 2 = LISTGO.   read: bit 7 = BUSY
// Registers written while BUSY are ignored.
//
// Blitter registers (index):
//   00 DST[7:0]   01 DST[15:8]   02 DST[16]    03 DBIT (2:0)
//   04 SRC[7:0]   05 SRC[15:8]   06 SRC[16]    07 SBIT (2:0)
//   08 DPITCH[7:0] 09 DPITCH[15:8]   (signed, bytes between destination rows)
//   0A SPITCH[7:0] 0B SPITCH[15:8]   (signed, bytes between source rows)
//   0C WM1[7:0]   0D WM1[11:8]       (width in pixels - 1)
//   0E HM1[7:0]   0F HM1[11:8]       (height in rows - 1)
//   10 ROP (3:0)  truth table: result = ROP[{src, dst}]   (C = copy, E = or,
//                 6 = xor, 8 = and, 2 = dst and not src, 5 = not dst, F = set, 0 = clear)
//   11 MODE       bit 4 YMAJ, bit 3 LINE (see below), bit 2 REVX (bytes of a row right
//                 to left), bits 1:0 source: 0 constant byte K, 1 8x8 pattern (8 bytes in
//                 VRAM), 2 = 3 copy from VRAM
//   12 K          constant byte (bit 7 = leftmost pixel of a screen byte)
//   13 PAT[7:3]   14 PAT[15:8]   15 PAT[16]   address of the 8-byte pattern (8-aligned)
//   16 PHASE (2:0)  pattern row used by the first row (the row y & 7 of GEOS)
//
// LINE (MODE bit 3): an oblique line of HM1 + 1 pixels, drawn one pixel after the other (the
// rectangle logic runs for each pixel, 1 pixel wide and 1 row high).  DST / DBIT: first pixel.
// HM1 = L: steps of the major axis.  SPITCH = M: steps of the minor axis, M <= L.  L and M are
// 10 bits (<= 1023, a 640 x 480 screen needs 639), WM1 must be 0.  YMAJ = 0: the major axis is
// x, one pixel to the right per step (REVX = 1: to the left); the minor axis is y, DPITCH bytes
// (negative: up) per minor step.  YMAJ = 1: major y, minor x.  Bresenham: err = L >> 1 at the
// start; per step err += M, and when err >= L, err -= L and the minor axis steps too.  The
// source is the constant K (any ROP; the pattern and copy sources are not available in a
// line).  A line changes no register.
//
// LIST (LISTGO, $1D bit 2): the blitter reads entries of 4 bytes from VRAM, from the address
// DST (the 2 low bits are ignored: word aligned) on, and plays them as the CPU writes to the
// registers, so a CPU can queue many blits and go on.  An entry:
//   byte 0: bit 7 GO, bit 6 END, bits 5:0 register index
//   byte 1: data
//   bytes 2, 3: reserved
// The entry writes the data to the register (an index above 22 writes nothing), then GO runs
// a blit with the current registers and waits for its end, then END stops the list: BUSY goes
// 0 and the blit-done interrupt is raised (the blits of a list raise none).  BUSY = 1 for all
// the time the list runs; ABORT stops it.  The register index ($1B) is left at the last entry.
//
// DST / SRC are the byte address of the first byte of the first row; DBIT / SBIT
// the pixel inside that byte (0 = leftmost, bit 7).  Pixels are packed with the
// leftmost pixel in bit 7, as in the VERA 1 bpp bitmap layer.
// A constant byte or a pattern byte is aligned to the screen bytes (the pixel at
// x uses bit 7 - (x & 7)), as the patterns of GEOS.
// To copy overlapping rectangles in the right order: when the destination is
// after the source in memory use REVX and give the addresses of the LAST row
// and negative pitches.
module blitter(
    input  wire        clk,
    input  wire        rst,

    // Register window ($1B-$1D)
    input  wire        do_write,
    input  wire        do_read,
    input  wire  [4:0] access_addr,
    input  wire  [7:0] write_data,
    output wire  [7:0] rd_index,
    output reg   [7:0] rd_data,
    output wire  [7:0] rd_status,
    output reg         done_pulse,

    // VRAM master (interface 4 of vram_if)
    output wire [14:0] bus_addr,
    output wire        bus_strobe,
    output wire        bus_write,
    output wire  [3:0] bus_lane,
    output wire  [7:0] bus_wrdata,
    input  wire [31:0] bus_rddata,
    input  wire        bus_ack);

    //////////////////////////////////////////////////////////////////////////
    // Programmable registers
    //////////////////////////////////////////////////////////////////////////
    reg  [5:0] idx_r;
    reg [16:0] dst_r, src_r;
    reg  [2:0] dbit_r, sbit_r;
    reg [15:0] dpitch_r, spitch_r;
    reg [11:0] wm1_r, hm1_r;
    reg  [3:0] rop_r;
    reg  [1:0] smode_r;
    reg        rev_r;
    reg        line_r, ymaj_r;
    reg  [7:0] k_r;
    reg [16:3] pat_r;
    reg  [2:0] phase_r;

    localparam S_IDLE = 5'd0,  S_SU0 = 5'd1,  S_SU1 = 5'd2,  S_SU2 = 5'd3,
               S_SU3  = 5'd4,  S_ROW = 5'd5,  S_PATW = 5'd6, S_BYTE = 5'd7,
               S_SRCW = 5'd8,  S_DEC = 5'd9,  S_DSTW = 5'd10, S_WRI = 5'd11,
               S_WRW  = 5'd12, S_RE0 = 5'd13, S_RE1 = 5'd14,  S_RE2 = 5'd15,
               S_FUN  = 5'd16,
               S_LS0  = 5'd17, S_LA  = 5'd18, S_LB  = 5'd19, S_LC  = 5'd20, S_LD  = 5'd21,
               S_LF0  = 5'd22, S_LF1 = 5'd23, S_LF2 = 5'd24, S_LNX = 5'd25;

    reg [4:0] state_r;
    wire busy = (state_r != S_IDLE);

    wire win_wr = do_write && (access_addr == 5'h1C) && !busy;
    wire win_rd = do_read  && (access_addr == 5'h1C);
    wire go     = do_write && (access_addr == 5'h1D) && write_data[0] && !busy;
    wire lgo    = do_write && (access_addr == 5'h1D) && write_data[2] && !write_data[0] && !busy;
    wire abort  = do_write && (access_addr == 5'h1D) && write_data[1];

    // list working registers
    reg [14:0] lp_r;                // word address of the next list entry
    reg        lgo_r, lend_r;       // flags of the entry
    reg [10:0] err_r;               // Bresenham error
    reg        lact_r;              // a list is running
    reg        minor_r;             // the minor axis steps with this major step
    reg  [2:0] lb_r;                // bit of the pixel of a line being drawn
    reg  [7:0] held_r;              // copy: previous source byte
    reg  [7:0] nbyte_r;             // copy: source byte just read; list: the data of the entry

    // register writes: the CPU window, or the list (state S_LF2: the index is idx_r)
    wire       lw_en = (state_r == S_LF2);
    wire       wen   = lw_en | win_wr;
    wire [7:0] wdat  = lw_en ? nbyte_r : write_data;
    wire       lf1_ack = (state_r == S_LF1) && bus_ack;

    assign rd_index  = {2'b00, idx_r};
    assign rd_status = {busy, 7'b0000000};

    always @(posedge clk) begin
        if (rst) begin
            idx_r    <= 6'd0;
            dst_r    <= 17'd0;  src_r    <= 17'd0;
            dbit_r   <= 3'd0;   sbit_r   <= 3'd0;
            dpitch_r <= 16'd0;  spitch_r <= 16'd0;
            wm1_r    <= 12'd0;  hm1_r    <= 12'd0;
            rop_r    <= 4'hC;   smode_r  <= 2'd0;  rev_r <= 1'b0;
            line_r   <= 1'b0;   ymaj_r   <= 1'b0;
            k_r      <= 8'd0;   pat_r    <= 14'd0; phase_r <= 3'd0;
        end else begin
            if (lf1_ack)                                // a list entry: first, so that a CPU read
                idx_r <= bus_rddata[5:0];               // of $1C in the same clock cannot step it
            else if (do_write && access_addr == 5'h1B && !busy)
                idx_r <= write_data[5:0];
            else if (win_wr || win_rd)
                idx_r <= idx_r + 6'd1;

            if (wen) case (idx_r)
                6'h00: dst_r[7:0]    <= wdat;
                6'h01: dst_r[15:8]   <= wdat;
                6'h02: dst_r[16]     <= wdat[0];
                6'h03: dbit_r        <= wdat[2:0];
                6'h04: src_r[7:0]    <= wdat;
                6'h05: src_r[15:8]   <= wdat;
                6'h06: src_r[16]     <= wdat[0];
                6'h07: sbit_r        <= wdat[2:0];
                6'h08: dpitch_r[7:0] <= wdat;
                6'h09: dpitch_r[15:8]<= wdat;
                6'h0A: spitch_r[7:0] <= wdat;
                6'h0B: spitch_r[15:8]<= wdat;
                6'h0C: wm1_r[7:0]    <= wdat;
                6'h0D: wm1_r[11:8]   <= wdat[3:0];
                6'h0E: hm1_r[7:0]    <= wdat;
                6'h0F: hm1_r[11:8]   <= wdat[3:0];
                6'h10: rop_r         <= wdat[3:0];
                6'h11: begin smode_r <= wdat[1:0]; rev_r <= wdat[2]; line_r <= wdat[3]; ymaj_r <= wdat[4]; end
                6'h12: k_r           <= wdat;
                6'h13: pat_r[7:3]    <= wdat[7:3];
                6'h14: pat_r[15:8]   <= wdat;
                6'h15: pat_r[16]     <= wdat[0];
                6'h16: phase_r       <= wdat[2:0];
                default: ;
            endcase
        end
    end

    // The register read data is registered: the CPU accesses are >= 2 us apart.
    always @(posedge clk) begin
        case (idx_r)
            6'h00: rd_data <= dst_r[7:0];
            6'h01: rd_data <= dst_r[15:8];
            6'h02: rd_data <= {7'b0, dst_r[16]};
            6'h03: rd_data <= {5'b0, dbit_r};
            6'h04: rd_data <= src_r[7:0];
            6'h05: rd_data <= src_r[15:8];
            6'h06: rd_data <= {7'b0, src_r[16]};
            6'h07: rd_data <= {5'b0, sbit_r};
            6'h08: rd_data <= dpitch_r[7:0];
            6'h09: rd_data <= dpitch_r[15:8];
            6'h0A: rd_data <= spitch_r[7:0];
            6'h0B: rd_data <= spitch_r[15:8];
            6'h0C: rd_data <= wm1_r[7:0];
            6'h0D: rd_data <= {4'b0, wm1_r[11:8]};
            6'h0E: rd_data <= hm1_r[7:0];
            6'h0F: rd_data <= {4'b0, hm1_r[11:8]};
            6'h10: rd_data <= {4'b0, rop_r};
            6'h11: rd_data <= {3'b0, ymaj_r, line_r, rev_r, smode_r};
            6'h12: rd_data <= k_r;
            6'h13: rd_data <= {pat_r[7:3], 3'b000};
            6'h14: rd_data <= pat_r[15:8];
            6'h15: rd_data <= {7'b0, pat_r[16]};
            6'h16: rd_data <= {5'b0, phase_r};
            default: rd_data <= 8'h00;
        endcase
    end

    //////////////////////////////////////////////////////////////////////////
    // Working registers
    //////////////////////////////////////////////////////////////////////////
    reg [16:0] da_r, sa_r;          // byte address of the next destination / source access
    reg [12:0] tot_r;               // dbit + wm1: last pixel of the row from the start of the first byte
    reg  [2:0] shamt_r;             // (sbit - dbit) mod 8
    reg        neg_r;               // sbit < dbit
    reg [10:0] nrm1_r;              // source bytes read per row - 1
    reg  [7:0] lmask_r, rmask_r;    // masks of the leftmost / rightmost destination byte
    reg  [9:0] cnt_r;               // destination bytes of the row still to write - 1
    reg [11:0] rows_r;              // rows still to do - 1
    reg  [2:0] prow_r;              // pattern row
    reg        first_r;             // next byte is the first one processed in its row
    reg        prime_r;             // next source read only primes the funnel
    reg  [7:0] fun_r;               // source byte aligned to the destination
    reg  [7:0] m_cur_r;             // write mask of the current byte
    reg        need_dst_r;          // current byte needs a destination read
    reg        fast_r;              // current write covers a whole word (fills)
    reg        rowdone_r;           // the write in progress is the last of the row
    reg  [7:0] wdata_r;

    // bus master registers
    reg [16:0] baddr_r;
    reg        req_r;
    reg        bwrite_r;
    reg  [3:0] blane_r;

    assign bus_addr   = baddr_r[16:2];
    assign bus_strobe = req_r && !bus_ack;
    assign bus_write  = bwrite_r;
    assign bus_lane   = blane_r;
    assign bus_wrdata = wdata_r;

    wire [9:0] nbm1   = tot_r[12:3];
    wire       is_copy = smode_r[1] && !line_r;      // a line has only the constant source
    wire        la     = (state_r == S_LA);
    wire [11:0] lopb   = la ? {2'b00, spitch_r[9:0]} : ~{2'b00, hm1_r[9:0]};
    wire [11:0] lsum   = {1'b0, err_r} + lopb + {11'd0, !la};   // S_LA: err + M;  S_LB: err - L (bit 11 = borrow)
    wire        xstep  = ymaj_r ? minor_r : 1'b1;
    wire        ystep  = ymaj_r ? 1'b1 : minor_r;
    wire  [2:0] dbx    = line_r ? lb_r : dbit_r;      // bit of the first pixel of the (mini) blit
    wire       extra   = is_copy && (shamt_r != 3'd0);

    reg [7:0] rd_lane;
    always @* case (baddr_r[1:0])
        2'd0: rd_lane = bus_rddata[7:0];
        2'd1: rd_lane = bus_rddata[15:8];
        2'd2: rd_lane = bus_rddata[23:16];
        2'd3: rd_lane = bus_rddata[31:24];
    endcase

    // Funnel: destination byte j = ({S[j+j0], S[j+j0+1]} << shamt)[15:8]
    wire [15:0] fpair    = rev_r ? {nbyte_r, held_r} : {held_r, nbyte_r};
    wire [15:0] fshifted = fpair << shamt_r;
    wire  [7:0] fun_comb = fshifted[15:8];

    // Write mask, destination read and fast path of the byte at (cnt_r, first_r)
    wire       is_last   = (cnt_r == 10'd0);
    wire       pos_left  = rev_r ? is_last : first_r;
    wire       pos_right = rev_r ? first_r : is_last;
    wire [7:0] m_comb    = (pos_left ? lmask_r : 8'hFF) & (pos_right ? rmask_r : 8'hFF);
    wire       m_full    = &m_comb;
    wire       dst_indep = (rop_r[0] == rop_r[1]) && (rop_r[2] == rop_r[3]);
    wire       aligned   = rev_r ? (da_r[1:0] == 2'b11) : (da_r[1:0] == 2'b00);
    wire       fast_comb = !is_copy && dst_indep && m_full && aligned && (|cnt_r[9:2]);

    function [7:0] rop8;
        input [3:0] tt;
        input [7:0] s;
        input [7:0] d;
        integer i;
        begin
            for (i = 0; i < 8; i = i + 1) rop8[i] = tt[{s[i], d[i]}];
        end
    endfunction

    wire [16:0] dpitch_sx = {{1{dpitch_r[15]}}, dpitch_r};
    wire [16:0] spitch_sx = {{1{spitch_r[15]}}, spitch_r};
    wire [16:0] one_up    = 17'h00001;
    wire [16:0] one_dn    = 17'h1FFFF;

    task issue_src;
        begin
            baddr_r  <= sa_r;
            bwrite_r <= 1'b0;
            req_r    <= 1'b1;
            sa_r     <= sa_r + (rev_r ? one_dn : one_up);
        end
    endtask

    task issue_dst;
        begin
            baddr_r  <= da_r;
            bwrite_r <= 1'b0;
            req_r    <= 1'b1;
        end
    endtask

    task issue_pat;
        begin
            baddr_r  <= {pat_r, prow_r};
            bwrite_r <= 1'b0;
            req_r    <= 1'b1;
            prow_r   <= prow_r + 3'd1;
        end
    endtask

    task issue_wr;
        input [7:0] d;
        begin
            wdata_r   <= (d & ~m_cur_r) | (rop8(rop_r, fun_r, d) & m_cur_r);
            baddr_r   <= da_r;
            bwrite_r  <= 1'b1;
            blane_r   <= fast_r ? 4'b1111 : (4'b0001 << da_r[1:0]);
            req_r     <= 1'b1;
            if (!line_r)
                da_r  <= da_r + (rev_r ? (fast_r ? 17'h1FFFC : one_dn)
                                       : (fast_r ? 17'h00004 : one_up));
            cnt_r     <= cnt_r - (fast_r ? 10'd4 : 10'd1);
            rowdone_r <= is_last;
            first_r   <= 1'b0;
        end
    endtask

    //////////////////////////////////////////////////////////////////////////
    // State machine
    //////////////////////////////////////////////////////////////////////////
    always @(posedge clk) begin
        done_pulse <= 1'b0;
        if (rst || abort) begin
            state_r <= S_IDLE;
            req_r   <= 1'b0;
            lact_r  <= 1'b0;
            if (rst) begin
                baddr_r  <= 17'd0;
                bwrite_r <= 1'b0;
                blane_r  <= 4'd0;
                wdata_r  <= 8'd0;
            end
        end else begin
            case (state_r)
            S_IDLE: if (go) state_r <= S_LS0;
                    else if (lgo) begin lact_r <= 1'b1; lp_r <= dst_r[16:2]; state_r <= S_LF0; end

            // ---- setup: width, shift, masks, first addresses
            S_SU0: begin
                tot_r   <= {1'b0, wm1_r} + {10'd0, dbx};
                shamt_r <= sbit_r - dbit_r;
                neg_r   <= (sbit_r < dbit_r);
                if (!line_r) rows_r <= hm1_r;
                prow_r  <= phase_r;
                state_r <= S_SU1;
            end
            S_SU1: begin
                lmask_r <= 8'hFF >> dbx;
                rmask_r <= 8'hFF << (3'd7 - tot_r[2:0]);
                nrm1_r  <= {1'b0, nbm1} + {10'd0, extra};
                if (!line_r) da_r <= dst_r;
                sa_r    <= src_r;
                state_r <= S_SU2;
            end
            S_SU2: begin
                if (rev_r) begin
                    da_r <= da_r + {7'd0, nbm1};
                    sa_r <= sa_r + {7'd0, nbm1};
                end else if (neg_r && is_copy) begin
                    sa_r <= sa_r + one_dn;
                end
                state_r <= S_SU3;
            end
            S_SU3: begin
                if (rev_r && extra && !neg_r) sa_r <= sa_r + one_up;
                state_r <= S_ROW;
            end

            // ---- start of a row
            S_ROW: begin
                cnt_r   <= nbm1;
                first_r <= 1'b1;
                if (is_copy) begin
                    prime_r <= extra;
                    issue_src;
                    state_r <= S_SRCW;
                end else if (smode_r[0] && !line_r) begin
                    issue_pat;
                    state_r <= S_PATW;
                end else begin
                    fun_r   <= k_r;
                    state_r <= S_BYTE;
                end
            end

            S_PATW: if (bus_ack) begin
                fun_r   <= rd_lane;
                req_r   <= 1'b0;
                state_r <= S_BYTE;
            end

            // ---- fills: flags of the byte, then read / write
            S_BYTE: begin
                m_cur_r    <= m_comb;
                need_dst_r <= !(dst_indep && m_full);
                fast_r     <= fast_comb;
                state_r    <= S_DEC;
            end

            // ---- copy: wait for the source byte (flags are computed meanwhile)
            S_SRCW: begin
                if (!bus_ack) begin
                    m_cur_r    <= m_comb;
                    need_dst_r <= !(dst_indep && m_full);
                    fast_r     <= 1'b0;
                end else begin
                    req_r   <= 1'b0;
                    nbyte_r <= rd_lane;
                    if (prime_r) begin
                        held_r  <= rd_lane;
                        prime_r <= 1'b0;
                        issue_src;
                    end else if (extra) begin
                        state_r <= S_FUN;           // shifted copy: one more clock for the funnel
                    end else begin
                        fun_r <= rd_lane;           // aligned copy: the byte goes straight on
                        if (need_dst_r) begin
                            issue_dst;
                            state_r <= S_DSTW;
                        end else begin
                            state_r <= S_WRI;
                        end
                    end
                end
            end

            // the funnel works on registered bytes (the RAM output only goes to nbyte_r):
            // shifted copies only, an aligned copy does not use this state
            S_FUN: begin
                fun_r  <= fun_comb;
                held_r <= nbyte_r;
                if (need_dst_r) begin
                    issue_dst;
                    state_r <= S_DSTW;
                end else begin
                    state_r <= S_WRI;
                end
            end

            S_DEC: begin
                if (need_dst_r) begin
                    issue_dst;
                    state_r <= S_DSTW;
                end else begin
                    state_r <= S_WRI;
                end
            end

            S_DSTW: if (bus_ack) begin
                req_r <= 1'b0;
                issue_wr(rd_lane);
                state_r <= S_WRW;
            end

            S_WRI: begin
                issue_wr(8'h00);
                state_r <= S_WRW;
            end

            S_WRW: if (bus_ack) begin
                req_r <= 1'b0;
                if (rowdone_r) begin
                    state_r <= S_RE0;
                end else if (is_copy) begin
                    issue_src;
                    state_r <= S_SRCW;
                end else begin
                    state_r <= S_BYTE;
                end
            end

            // ---- end of a row: next row addresses
            S_RE0: begin
                if (rows_r == 12'd0) begin
                    if (lact_r) state_r <= S_LNX;           // a list goes on
                    else begin
                        done_pulse <= 1'b1;
                        state_r    <= S_IDLE;
                    end
                end else if (line_r) begin
                    rows_r  <= rows_r - 12'd1;              // the major steps left
                    state_r <= S_LA;
                end else begin
                    rows_r  <= rows_r - 12'd1;
                    da_r    <= da_r + dpitch_sx;
                    sa_r    <= sa_r + spitch_sx;
                    state_r <= S_RE1;
                end
            end
            S_RE1: begin
                da_r    <= da_r + (rev_r ? {7'd0, nbm1} : ~{7'd0, nbm1});
                sa_r    <= sa_r + (rev_r ? {6'd0, nrm1_r} : ~{6'd0, nrm1_r});
                state_r <= S_RE2;
            end
            S_RE2: begin
                if (rev_r) begin
                    da_r <= da_r + one_up;
                    sa_r <= sa_r + one_up;
                end
                state_r <= S_ROW;
            end

            // ---- line: first pixel setup, then Bresenham steps between the 1-pixel blits
            S_LS0: begin                                    // every GO passes here; it matters to a line only (a rectangle loads these again in S_SU0, S_SU1)
                lb_r    <= dbit_r;
                rows_r  <= hm1_r;
                err_r   <= {2'b00, hm1_r[9:1]};             // err = L >> 1
                da_r    <= dst_r;
                state_r <= S_SU0;
            end
            S_LA: begin                                     // err += M
                err_r   <= lsum[10:0];
                state_r <= S_LB;
            end
            S_LB: begin                                     // err >= L: err -= L and the minor axis steps
                minor_r <= !lsum[11];
                if (!lsum[11]) err_r <= lsum[10:0];
                state_r <= S_LC;
            end
            S_LC: begin                                     // x step: the bit, and the byte when the bit wraps
                if (xstep) begin
                    lb_r <= lb_r + (rev_r ? 3'd7 : 3'd1);
                    if (rev_r ? (lb_r == 3'd0) : (lb_r == 3'd7)) da_r <= da_r + (rev_r ? one_dn : one_up);
                end
                state_r <= S_LD;
            end
            S_LD: begin                                     // y step: the next row
                if (ystep) da_r <= da_r + dpitch_sx;
                state_r <= S_SU0;
            end

            // ---- command list: read an entry (4 bytes, one bus read), write the register, GO, END
            S_LF0: begin
                baddr_r  <= {lp_r, 2'b00};
                bwrite_r <= 1'b0;
                req_r    <= 1'b1;
                lp_r     <= lp_r + 15'd1;
                state_r  <= S_LF1;
            end
            S_LF1: if (bus_ack) begin                       // the entry: idx_r is loaded (lf1_ack)
                req_r   <= 1'b0;
                lgo_r   <= bus_rddata[7];
                lend_r  <= bus_rddata[6];
                nbyte_r <= bus_rddata[15:8];
                state_r <= S_LF2;
            end
            S_LF2: state_r <= lgo_r ? S_LS0 : S_LNX;        // the register write happens in this state (lw_en)
            S_LNX: begin
                if (lend_r) begin
                    lact_r     <= 1'b0;
                    done_pulse <= 1'b1;
                    state_r    <= S_IDLE;
                end else begin
                    state_r <= S_LF0;
                end
            end

            default: state_r <= S_IDLE;
            endcase
        end
    end

endmodule
