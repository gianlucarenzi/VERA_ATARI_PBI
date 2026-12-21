// qde_sys.v - the QuickDraw engine and everything around it: the command FIFO the CPU writes to,
// the result FIFO it reads from, the firmware loader, the I/O unit the engine talks to (VRAM, the
// blitter, the cursor and the video registers), and the blitter itself.
//
// Bus registers (access_addr), the others are in top.v:
//   $0D  QD_FIFO     write: a byte of the command stream      read: the next byte of the answer
//   $0E  QD_STATUS   read: bit 7 BUSY (a command is being executed or is queued), 6 HALTED,
//                    5 RESULT (an answer byte is waiting), 4 CMD_FULL, 3 CMD_EMPTY, 2 RES_FULL,
//                    1 BLITTER busy, 0 0
//       QD_CTRL     write: bit 0 HALT (hold the engine; the blitter window $1B-$1D is then the
//                    CPU's), bit 1 RESTART (the engine starts at address 0, the FIFOs are
//                    emptied), bit 2 CLEAR_RESULT
//   $0F  QD_FREE     free bytes of the command FIFO, 255 at most
//   $10  QD_RCOUNT   bytes in the result FIFO, 255 at most
//   $11  FW_ADDR_L   $12 FW_ADDR_H (4 bits): address of the next word of the engine's program
//   $13  FW_DATA_L   $14 FW_DATA_H: the write of the high byte stores the word and steps the address
//   $15  CUR_CTRL    bit 0 cursor on
//   $16  CUR_X_L     $17 CUR_X_H (3 bits, two's complement of the 11 bit position)
//   $18  CUR_Y_L     $19 CUR_Y_H
//   $1B-$1D          the raw blitter window (blitter.v), the CPU's when the engine is halted
//
// The engine's ports (IN / OUT of the firmware), one request at a time:
//   IN  0 GETB   next command byte (wide: two bytes, low first); waits while the FIFO is empty
//       1 GETC   as GETB; the engine is idle (BUSY = 0) when it waits here and nothing else runs
//       2 FCNT   bytes in the command FIFO (1023 at most)
//       3 VRD    byte of the VRAM at the address, then the address steps
//       4 BSTAT  the blitter status byte (bit 7 BUSY)
//       5 SCAN   the scanline of the video
//       6 VERS   16 bit version of the firmware interface (bit 15 only in the simulation build)
//   OUT 0 PUTB   a byte for the CPU (wide: two bytes); waits while the result FIFO is full
//       1 VAL    VRAM address bits 15:0
//       2 VAH    bit 0 = address bit 16, bits 2:1 = step after an access: 0 none, 1 +1, 2 -1, 3 +2
//       3 VWR    write a byte at the address, then step
//       4 BIDX   blitter register index      5 BDAT   blitter register data (wide: two registers)
//       6 BGO    bit 0 starts the blitter    (the three wait while the blitter is busy)
//       7 IRQ    raise the interrupt (ISR bit 3)
//       8 CURX   9 CURY   10 CURP (word address of the 16x16 data + mask image)   11 CURC bit 0 on
//       12 COL0 (pixel 0, 12 bit RGB)   13 COL1 (pixel 1)   14 VCTL (video output mode)
//       15 FBASE (word address of the displayed bitmap)
module qde_sys #(parameter NODESK = 0) (
    input  wire        clk,
    input  wire        rst,

    // the bus, after the capture logic of top.v
    input  wire        do_read,
    input  wire        do_write,
    input  wire  [4:0] access_addr,
    input  wire  [7:0] write_data,
    input  wire  [4:0] rd_addr,            // address of a read cycle in progress
    output reg   [7:0] rd_data,

    // VRAM interface 4
    output wire [14:0] vr_addr,
    output wire        vr_strobe,
    output wire        vr_write,
    output wire  [3:0] vr_lane,
    output wire  [7:0] vr_wrdata,
    input  wire [31:0] vr_rddata,
    input  wire        vr_ack,

    // video
    input  wire  [8:0] scanline,
    output reg         cur_en,
    output reg  [10:0] cur_x,
    output reg  [10:0] cur_y,
    output reg  [14:0] cur_ptr,
    output reg  [11:0] col0,
    output reg  [11:0] col1,
    output reg  [14:0] fb_base,
    output reg         vctl_we,
    output reg   [1:0] vctl,

    output wire        irq_pulse);

    //////////////////////////////////////////////////////////////////////////
    // Control register, restart
    //////////////////////////////////////////////////////////////////////////
    reg        halt_r;
    reg  [1:0] restart_r;
    reg        clr_res;
    wire       restart = |restart_r;
    wire       core_rst = rst | restart;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            halt_r    <= 1'b0;
            restart_r <= 2'b00;
            clr_res   <= 1'b0;
        end else begin
            restart_r <= {restart_r[0], 1'b0};
            clr_res   <= 1'b0;
            if (do_write && access_addr == 5'h0E) begin
                halt_r <= write_data[0];
                if (write_data[1]) restart_r <= 2'b11;
                if (write_data[2]) clr_res   <= 1'b1;
            end
        end
    end

    //////////////////////////////////////////////////////////////////////////
    // Firmware loader
    //////////////////////////////////////////////////////////////////////////
    reg [11:0] fw_addr;
    reg  [7:0] fw_lo;
    reg        pm_we;
    reg [15:0] pm_wdata;
    reg [11:0] pm_waddr;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            fw_addr <= 12'd0;
            fw_lo   <= 8'd0;
            pm_we   <= 1'b0;
        end else begin
            pm_we <= 1'b0;
            if (do_write && access_addr == 5'h11) fw_addr[7:0]  <= write_data;
            if (do_write && access_addr == 5'h12) fw_addr[11:8] <= write_data[3:0];
            if (do_write && access_addr == 5'h13) fw_lo <= write_data;
            if (do_write && access_addr == 5'h14) begin
                pm_we    <= 1'b1;
                pm_waddr <= fw_addr;
                pm_wdata <= {write_data, fw_lo};
                fw_addr  <= fw_addr + 12'd1;
            end
        end
    end

    //////////////////////////////////////////////////////////////////////////
    // The engine
    //////////////////////////////////////////////////////////////////////////
    wire        io_req, io_out, io_wide;
    wire  [5:0] io_port;
    wire [15:0] io_wdata;
    wire        io_waiting, retire;
    wire [11:0] pc_o;
    wire        io_ack;
    reg  [15:0] rd_r;

    qde_core core(
        .clk(clk), .rst(core_rst), .halt(halt_r),
        .pm_we(pm_we), .pm_waddr(pm_waddr), .pm_wdata(pm_wdata),
        .io_req(io_req), .io_out(io_out), .io_wide(io_wide), .io_port(io_port), .io_wdata(io_wdata),
        .io_ack(io_ack), .io_rdata(rd_r),
        .io_waiting(io_waiting), .retire(retire), .pc_o(pc_o));

    //////////////////////////////////////////////////////////////////////////
    // Command FIFO: 512 x 8, the CPU writes, the engine reads
    //////////////////////////////////////////////////////////////////////////
    reg [7:0] cmd_mem [0:511] /* synthesis syn_ramstyle = "no_rw_check" */;
    reg [9:0] cmd_wr, cmd_rd;
    reg [7:0] cmd_q;
    wire [9:0] cmd_cnt   = cmd_wr - cmd_rd;
    wire       cmd_empty = (cmd_cnt == 10'd0);
    wire       cmd_full  = cmd_cnt[9];
    wire       cmd_push  = do_write && access_addr == 5'h0D && !cmd_full;
    reg        cmd_pop;

    always @(posedge clk) begin
        if (cmd_push) cmd_mem[cmd_wr[8:0]] <= write_data;
        cmd_q <= cmd_mem[cmd_rd[8:0]];
    end
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            cmd_wr <= 10'd0;
            cmd_rd <= 10'd0;
        end else if (restart) begin
            cmd_wr <= 10'd0;
            cmd_rd <= 10'd0;
        end else begin
            if (cmd_push) cmd_wr <= cmd_wr + 10'd1;
            if (cmd_pop)  cmd_rd <= cmd_rd + 10'd1;
        end
    end

    //////////////////////////////////////////////////////////////////////////
    // Result FIFO: 512 x 8, the engine writes, the CPU reads
    //////////////////////////////////////////////////////////////////////////
    reg [7:0] res_mem [0:511] /* synthesis syn_ramstyle = "no_rw_check" */;
    reg [9:0] res_wr, res_rd;
    reg [7:0] res_q;
    wire [9:0] res_cnt   = res_wr - res_rd;
    wire       res_full  = res_cnt[9];
    reg        res_push;
    reg  [7:0] res_pdata;
    wire       res_pop = do_read && access_addr == 5'h0D && res_cnt != 10'd0;

    always @(posedge clk) begin
        if (res_push) res_mem[res_wr[8:0]] <= res_pdata;
        res_q <= res_mem[res_rd[8:0]];          // follows res_rd one clock later: the head of the answer
    end
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            res_wr <= 10'd0; res_rd <= 10'd0;
        end else if (restart || clr_res) begin
            res_wr <= 10'd0; res_rd <= 10'd0;
        end else begin
            if (res_push) res_wr <= res_wr + 10'd1;
            if (res_pop)  res_rd <= res_rd + 10'd1;
        end
    end

    //////////////////////////////////////////////////////////////////////////
    // Blitter, with its window shared by the engine and (halted) the CPU
    //////////////////////////////////////////////////////////////////////////
    reg        eb_wr;                     // the engine writes the window in this clock
    reg  [4:0] eb_addr;
    reg  [7:0] eb_data;
    wire       cpu_win = halt_r && (access_addr >= 5'h1B) && (access_addr <= 5'h1D);
    wire       blt_do_write = halt_r ? (do_write && cpu_win) : eb_wr;
    wire       blt_do_read  = halt_r && do_read && (access_addr >= 5'h1B) && (access_addr <= 5'h1D);
    wire [4:0] blt_access   = halt_r ? access_addr : eb_addr;
    wire [7:0] blt_wdata    = halt_r ? write_data  : eb_data;

    wire  [7:0] blt_rd_index, blt_rd_data, blt_status;
    wire        blt_done;
    wire [14:0] blt_addr;
    wire        blt_strobe, blt_write;
    wire  [3:0] blt_lane;
    wire  [7:0] blt_wrdata;
    wire        blt_busy = blt_status[7];

    blitter blitter(
        .clk(clk), .rst(rst),
        .do_write(blt_do_write), .do_read(blt_do_read),
        .access_addr(blt_access), .write_data(blt_wdata),
        .rd_index(blt_rd_index), .rd_data(blt_rd_data), .rd_status(blt_status),
        .done_pulse(blt_done),
        .bus_addr(blt_addr), .bus_strobe(blt_strobe), .bus_write(blt_write),
        .bus_lane(blt_lane), .bus_wrdata(blt_wrdata),
        .bus_rddata(vr_rddata), .bus_ack(vr_ack));

    //////////////////////////////////////////////////////////////////////////
    // The VRAM unit of the engine (the same interface 4 as the blitter, used only while the
    // blitter is idle)
    //////////////////////////////////////////////////////////////////////////
    reg [16:0] va;
    reg  [1:0] vinc;
    // The stream and the record (pictures): while sn is not zero the engine takes the next byte of the command stream
    // (GETB, GETC) from the VRAM at sa, not from the FIFO, and counts it down; while rec is set every byte it takes
    // from the FIFO is also written to the VRAM at ra and counted in rn.  The firmware sets them with OUT 16-20 (REC_BEGIN,
    // REC_END, EXEC_LIST).  They use their own address, never the engine's va.  rlim is how many bytes the record may write
    // (REC_END's own opcode included): at the byte that would be one more the record stops and rov is set.
    reg [16:0] sa, ra;
    reg [15:0] sn, rn, rlim;
    reg        rov;                  // the record reached its limit: bytes were lost (REC_END then answers 0)
    reg        rec, s2, rmore;
    reg  [7:0] rdat;
    wire       streaming = (sn != 16'd0);
    reg        vu_req, vu_wr;
    reg [16:0] vu_addr;
    reg  [7:0] vu_data;

    assign vr_addr   = vu_req ? vu_addr[16:2] : blt_addr;
    assign vr_strobe = vu_req ? (!vr_ack) : blt_strobe;
    assign vr_write  = vu_req ? vu_wr : blt_write;
    assign vr_lane   = vu_req ? (4'b0001 << vu_addr[1:0]) : blt_lane;
    assign vr_wrdata = vu_req ? vu_data : blt_wrdata;

    reg [16:0] va_next;
    always @* case (vinc)
        2'd1: va_next = va + 17'd1;
        2'd2: va_next = va - 17'd1;
        2'd3: va_next = va + 17'd2;
        default: va_next = va;
    endcase

    reg [7:0] vrd_byte;
    always @* case (vu_addr[1:0])
        2'd0: vrd_byte = vr_rddata[7:0];
        2'd1: vrd_byte = vr_rddata[15:8];
        2'd2: vrd_byte = vr_rddata[23:16];
        default: vrd_byte = vr_rddata[31:24];
    endcase

    //////////////////////////////////////////////////////////////////////////
    // The I/O unit
    //////////////////////////////////////////////////////////////////////////
    localparam S_IDLE = 4'd0, S_G0 = 4'd1, S_G1 = 4'd2, S_G2 = 4'd3, S_P2 = 4'd4, S_B2 = 4'd5,
               S_BW = 4'd6, S_VW = 4'd7, S_ACK = 4'd8, S_G3 = 4'd9,
               S_SR = 4'd10, S_SQ = 4'd11, S_RA = 4'd12, S_RB = 4'd13;
    reg  [3:0] st;
    reg  [7:0] lo_r;
    reg  [3:0] wcnt;
    reg        irq_out;

    wire       req   = io_req && !halt_r;
    wire       is_in = !io_out;
    wire       p_getb = is_in && (io_port == 6'd0 || io_port == 6'd1);
    wire       blt_free = !blt_busy && !eb_wr;

    // idle: the engine waits for the first byte of a command, nothing else is going on
    wire       idle = req && st == S_IDLE && p_getb && io_port == 6'd1 && cmd_empty && !streaming && blt_free && !vu_req;

    assign io_ack = (st == S_ACK);

    always @(posedge clk) begin
        cmd_pop <= 1'b0;
        res_push <= 1'b0;
        eb_wr   <= 1'b0;
        vctl_we <= 1'b0;
        irq_out <= 1'b0;
        if (rst || restart) begin
            st     <= S_IDLE;
            vu_req <= 1'b0;
            sn     <= 16'd0;
            rec    <= 1'b0;
            s2     <= 1'b0;
        end else begin
            case (st)
            S_IDLE: if (req) begin
                if (is_in) begin
                    case (io_port)
                    6'd0, 6'd1: if (streaming) begin
                                    if (blt_free) begin
                                        vu_req <= 1'b1; vu_wr <= 1'b0; vu_addr <= sa; s2 <= 1'b0; st <= S_SR;
                                    end
                                end else if (!cmd_empty) st <= S_G0;
                    6'd2: begin rd_r <= {6'b0, cmd_cnt}; st <= S_ACK; end
                    6'd3: if (blt_free) begin
                              vu_req <= 1'b1; vu_wr <= 1'b0; vu_addr <= va; st <= S_VW;
                          end
                    6'd4: begin rd_r <= {8'b0, blt_status}; st <= S_ACK; end
                    6'd5: begin rd_r <= {7'b0, scanline}; st <= S_ACK; end
                    6'd6: begin rd_r <= {(NODESK != 0), 14'b0, 1'b1}; st <= S_ACK; end
                    6'd7: begin rd_r <= rov ? 16'd1 : rn; st <= S_ACK; end
                    default: begin rd_r <= 16'd0; st <= S_ACK; end
                    endcase
                end else begin
                    case (io_port)
                    6'd0: if (!res_full) begin
                              res_push <= 1'b1; res_pdata <= io_wdata[7:0];
                              st <= io_wide ? S_P2 : S_ACK;
                          end
                    6'd1: begin va[15:0] <= io_wdata; st <= S_ACK; end
                    6'd2: begin
                              va[16] <= io_wdata[0];
                              vinc   <= io_wdata[2:1];
                              st <= S_ACK;
                          end
                    6'd3: if (blt_free) begin
                              vu_req <= 1'b1; vu_wr <= 1'b1; vu_addr <= va; vu_data <= io_wdata[7:0]; st <= S_VW;
                          end
                    6'd4: if (blt_free) begin
                              eb_wr <= 1'b1; eb_addr <= 5'h1B; eb_data <= {2'b00, io_wdata[5:0]}; st <= S_ACK;
                          end
                    6'd5: if (blt_free) begin
                              eb_wr <= 1'b1; eb_addr <= 5'h1C; eb_data <= io_wdata[7:0];
                              st <= io_wide ? S_B2 : S_ACK; wcnt <= 4'd0;
                          end
                    6'd6: if (blt_free) begin
                              eb_wr <= 1'b1; eb_addr <= 5'h1D; eb_data <= {7'b0, io_wdata[0]};
                              if (io_wdata[0]) begin st <= S_BW; wcnt <= 4'd0; end else st <= S_ACK;
                          end
                    6'd7: begin irq_out <= 1'b1; st <= S_ACK; end
                    6'd16: begin sa[15:0] <= io_wdata; st <= S_ACK; end
                    6'd17: begin sa[16] <= io_wdata[0]; st <= S_ACK; end
                    6'd18: begin sn <= io_wdata; st <= S_ACK; end
                    6'd19: begin ra[15:0] <= io_wdata; rn <= 16'd0; rov <= 1'b0; st <= S_ACK; end
                    6'd20: begin ra[16] <= io_wdata[0]; rec <= io_wdata[1]; st <= S_ACK; end
                    6'd21: begin rlim <= io_wdata; st <= S_ACK; end
                    6'd8:  begin cur_x   <= io_wdata[10:0]; st <= S_ACK; end
                    6'd9:  begin cur_y   <= io_wdata[10:0]; st <= S_ACK; end
                    6'd10: begin cur_ptr <= io_wdata[14:0]; st <= S_ACK; end
                    6'd11: begin cur_en  <= io_wdata[0];    st <= S_ACK; end
                    6'd12: begin col0    <= io_wdata[11:0]; st <= S_ACK; end
                    6'd13: begin col1    <= io_wdata[11:0]; st <= S_ACK; end
                    6'd14: begin vctl <= io_wdata[1:0]; vctl_we <= 1'b1; st <= S_ACK; end
                    6'd15: begin fb_base <= io_wdata[14:0]; st <= S_ACK; end
                    default: st <= S_ACK;
                    endcase
                end
            end
            // command byte: cmd_q follows cmd_rd one clock late, so a clock passes between seeing
            // the FIFO not empty and using the byte
            S_G0: begin
                lo_r    <= cmd_q;
                rd_r    <= {8'b0, cmd_q};
                cmd_pop <= 1'b1;
                rdat    <= cmd_q;
                rmore   <= io_wide;
                if (rec && rn >= rlim) begin rec <= 1'b0; rov <= 1'b1; st <= io_wide ? S_G1 : S_ACK; end
                else st <= rec ? S_RA : (io_wide ? S_G1 : S_ACK);
            end
            // the pop of the first byte is under way in G1 and cmd_rd changes at its end: look at the
            // FIFO one clock later (G3); cmd_q then follows the new cmd_rd in the clock after (G2)
            S_G1: st <= S_G3;
            S_G3: if (!cmd_empty) st <= S_G2;
            S_G2: begin
                rd_r    <= {cmd_q, lo_r};
                cmd_pop <= 1'b1;
                rdat    <= cmd_q;
                rmore   <= 1'b0;
                if (rec && rn >= rlim) begin rec <= 1'b0; rov <= 1'b1; st <= S_ACK; end
                else st <= rec ? S_RA : S_ACK;
            end
            S_P2: if (!res_full) begin
                res_push <= 1'b1; res_pdata <= io_wdata[15:8]; st <= S_ACK;
            end
            S_B2: begin                                    // the second register of a wide write
                wcnt <= wcnt + 4'd1;
                if (wcnt == 4'd1) begin
                    eb_wr <= 1'b1; eb_addr <= 5'h1C; eb_data <= io_wdata[15:8]; st <= S_ACK;
                end
            end
            S_BW: begin                                    // after GO: wait until BUSY shows
                wcnt <= wcnt + 4'd1;
                if (blt_busy || wcnt == 4'd9) st <= S_ACK;
            end
            S_VW: if (vr_ack) begin
                vu_req <= 1'b0;
                rd_r   <= {8'b0, vrd_byte};
                va     <= va_next;
                st     <= S_ACK;
            end
            // a byte of the stream from the VRAM (the second one of a wide read after S_SQ)
            S_SR: if (vr_ack) begin
                vu_req <= 1'b0;
                sa     <= sa + 17'd1;
                if (sn != 16'd0) sn <= sn - 16'd1;
                if (s2) begin
                    rd_r <= {vrd_byte, lo_r};
                    s2   <= 1'b0;
                    st   <= S_ACK;
                end else begin
                    lo_r <= vrd_byte;
                    rd_r <= {8'b0, vrd_byte};
                    if (io_wide) begin s2 <= 1'b1; st <= S_SQ; end else st <= S_ACK;
                end
            end
            S_SQ: if (blt_free) begin
                vu_req <= 1'b1; vu_wr <= 1'b0; vu_addr <= sa; st <= S_SR;
            end
            // a byte taken from the FIFO is also written to the VRAM (the record)
            S_RA: if (blt_free) begin
                vu_req <= 1'b1; vu_wr <= 1'b1; vu_addr <= ra; vu_data <= rdat; st <= S_RB;
            end
            S_RB: if (vr_ack) begin
                vu_req <= 1'b0;
                ra     <= ra + 17'd1;
                rn     <= rn + 16'd1;
                st     <= rmore ? S_G1 : S_ACK;
            end
            S_ACK: st <= S_IDLE;
            default: st <= S_IDLE;
            endcase
        end
        if (rst) begin
            cur_en <= 1'b0; cur_x <= 11'd0; cur_y <= 11'd0; cur_ptr <= 15'd0;
            col0 <= 12'hFFF; col1 <= 12'h000; fb_base <= 15'd0; vctl <= 2'b00;
            va <= 17'd0; vinc <= 2'd0;
            sa <= 17'd0; sn <= 16'd0; ra <= 17'd0; rn <= 16'd0; rec <= 1'b0; s2 <= 1'b0; rmore <= 1'b0; rdat <= 8'd0; rlim <= 16'd0; rov <= 1'b0;
        end else begin
            // the CPU's direct registers
            if (do_write && access_addr == 5'h15) cur_en <= write_data[0];
            if (do_write && access_addr == 5'h16) cur_x[7:0]  <= write_data;
            if (do_write && access_addr == 5'h17) cur_x[10:8] <= write_data[2:0];
            if (do_write && access_addr == 5'h18) cur_y[7:0]  <= write_data;
            if (do_write && access_addr == 5'h19) cur_y[10:8] <= write_data[2:0];
        end
    end

    //////////////////////////////////////////////////////////////////////////
    // Status, idle edge
    //////////////////////////////////////////////////////////////////////////
    reg idle_d;
    wire idle_rise = idle && !idle_d;
    always @(posedge clk) idle_d <= idle;
    assign irq_pulse = irq_out | idle_rise;

    wire busy = !idle && !halt_r;
    wire [8:0] free_cnt = 9'd511 - cmd_cnt[8:0];
    wire [7:0] free8 = cmd_cnt[9] ? 8'd0 : (free_cnt[8] ? 8'd255 : free_cnt[7:0]);
    wire [7:0] rcnt8 = (res_cnt[9] || res_cnt[8]) ? 8'd255 : res_cnt[7:0];

    always @* case (rd_addr)
        5'h0D: rd_data = res_q;
        5'h0E: rd_data = {busy, halt_r, (res_cnt != 10'd0), cmd_full, cmd_empty, res_full, blt_busy, 1'b0};
        5'h0F: rd_data = free8;
        5'h10: rd_data = rcnt8;
        5'h11: rd_data = fw_addr[7:0];
        5'h12: rd_data = {4'b0, fw_addr[11:8]};
        5'h15: rd_data = {7'b0, cur_en};
        5'h16: rd_data = cur_x[7:0];
        5'h17: rd_data = {5'b0, cur_x[10:8]};
        5'h18: rd_data = cur_y[7:0];
        5'h19: rd_data = {5'b0, cur_y[10:8]};
        5'h1B: rd_data = blt_rd_index;
        5'h1C: rd_data = blt_rd_data;
        5'h1D: rd_data = blt_status;
        default: rd_data = 8'h00;
    endcase
endmodule
