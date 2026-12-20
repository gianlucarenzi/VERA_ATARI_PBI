// qde_core.v - the QDE (QuickDraw Engine) processor of qd-0.1.
//
// A small 16 bit machine: 16 registers (EBR), 4096 words of program memory (EBR, loadable from the
// bus, initialised from qd_fw.hex), 512 words of data memory (EBR), a hardware call stack of
// 8 entries (EBR), one 16x16 multiplier (DSP), flags Z N C V.
//
// Two clocks per instruction, so that the 25 MHz clock has a wide margin on the iCE40UP5K (in
// one clock the decoding, the register read, the adder, the result multiplexer and the flags did
// not close at 28 MHz):
//   D  the instruction is in ir (the program memory output).  The two operands are read into a_r
//      and b_r (the register file's read ports), and everything that can be known without them is
//      decoded and registered: which source feeds the result, the adder's controls, the branch
//      condition (the flags are final), the branch target and pc+1.
//   X  executes it from those registers: a flat AND-OR of the result sources, the register write,
//      the flags.  X is repeated for LD/LDA (2), LDP (2), RET (2), MUL (2) and for the I/O
//      instructions (until the I/O unit acknowledges).
// The next instruction's address is given to the program memory in the last X clock, so there is no
// fetch delay and a taken branch costs nothing more than any other instruction.  The instruction
// set is in README.md; test/qde_iss.h is the same machine as a program (the instruction set
// simulator), and test/tb_qde_core.v runs both in lockstep.
//
// I/O: an IN / OUT instruction raises io_req (held) with the port, the direction, the wide bit
// and the data; the I/O unit answers with io_ack in the clock where the instruction completes
// (io_rdata valid then).  Until then the engine waits: that is how the engine sleeps on an
// empty command FIFO.
module qde_core(
    input  wire        clk,
    input  wire        rst,
    input  wire        halt,           // hold the engine (firmware loading)
    // program memory write port (used while halted)
    input  wire        pm_we,
    input  wire [11:0] pm_waddr,
    input  wire [15:0] pm_wdata,
    // I/O unit
    output wire        io_req,
    output wire        io_out,
    output wire        io_wide,
    output wire  [5:0] io_port,
    output wire [15:0] io_wdata,
    input  wire        io_ack,
    input  wire [15:0] io_rdata,
    // observation
    output wire        io_waiting,     // stalled on I/O (the engine is "idle" when this is a GETB)
    output wire        retire,         // an instruction completes in this clock
    output wire [11:0] pc_o);

    //////////////////////////////////////////////////////////////////////////
    // Memories and registers
    //////////////////////////////////////////////////////////////////////////
    reg [15:0] pm [0:4095] /* synthesis syn_ramstyle = "no_rw_check" */;
    reg [15:0] dm [0:511]  /* synthesis syn_ramstyle = "no_rw_check" */;
    reg [15:0] rf [0:15]   /* synthesis syn_ramstyle = "no_rw_check" */;
    reg [11:0] stk [0:7]   /* synthesis syn_ramstyle = "no_rw_check" */;
    initial $readmemh("qd_fw.hex", pm);

    reg [15:0] ir;                    // program memory output register: the instruction of the D clock
    reg [15:0] dm_rd;                 // data memory output register
    reg [11:0] stk_q;                 // stk[sp - 1], one clock late
    reg [11:0] pc;                    // address of the instruction in D / X
    reg        xs;                    // 0: the D clock, 1: the X clock(s)
    reg        p1, p2, p4, p5;        // X clocks after the first: 1 LD data, 2 LDP data, 4 MUL product, 5 RET address
    wire       p0 = !(p1 | p2 | p4 | p5);
    reg [15:0] xir;                   // the instruction in X
    reg [15:0] a_r, b_r;              // its operands (the register file's output registers)
    reg  [2:0] sp;
    reg        c, v;
    reg [15:0] zres;                  // the result of the last instruction that set N and Z
    wire       z = (zres == 16'd0);
    wire       n = zres[15];
    reg [15:0] mh;
    reg [31:0] prod;
    integer ii;
    initial begin
        for (ii = 0; ii < 512; ii = ii + 1) dm[ii] = 16'd0;
        for (ii = 0; ii < 16; ii = ii + 1) rf[ii] = 16'd0;
        for (ii = 0; ii < 8; ii = ii + 1) stk[ii] = 12'd0;
        stk_q = 12'd0;
    end

    wire [3:0]  rd = xir[11:8], ra = xir[7:4], fn = xir[3:0];
    wire [7:0]  i8 = xir[7:0];
    wire [15:0] a = a_r;
    wire [15:0] b = b_r;
    wire [15:0] i8s = {{8{i8[7]}}, i8};

    //////////////////////////////////////////////////////////////////////////
    // D: decoding (registered at the end of D, used in X)
    //////////////////////////////////////////////////////////////////////////
    wire [3:0] d_op = ir[15:12], d_rd = ir[11:8], d_fn = ir[3:0];
    wire d0 = (d_op == 4'h0), d1 = (d_op == 4'h1), dD = (d_op == 4'hD);
    wire d_mov = d0 && d_fn == 4'd0,  d_add = d0 && d_fn == 4'd1,  d_adc = d0 && d_fn == 4'd2,  d_sub = d0 && d_fn == 4'd3;
    wire d_sbc = d0 && d_fn == 4'd4,  d_and = d0 && d_fn == 4'd5,  d_or  = d0 && d_fn == 4'd6,  d_xor = d0 && d_fn == 4'd7;
    wire d_cmp = d0 && d_fn == 4'd8,  d_tst = d0 && d_fn == 4'd9,  d_mins = d0 && d_fn == 4'd10, d_maxs = d0 && d_fn == 4'd11;
    wire d_mul = d0 && d_fn == 4'd12, d_mfh = d0 && d_fn == 4'd13, d_neg = d0 && d_fn == 4'd14, d_not = d0 && d_fn == 4'd15;
    wire d_sh   = d1 && (d_fn == 4'd0 || d_fn == 4'd1 || d_fn == 4'd2 || d_fn == 4'd4 || d_fn == 4'd5 || d_fn == 4'd6);
    wire d_swap = d1 && d_fn == 4'd7, d_sext = d1 && d_fn == 4'd8, d_zext = d1 && d_fn == 4'd9;
    wire d_rrc  = d1 && d_fn == 4'd10, d_rlc = d1 && d_fn == 4'd11;
    wire d_ldi = (d_op == 4'h2), d_lui = (d_op == 4'h3), d_addi = (d_op == 4'h4), d_cmpi = (d_op == 4'h5), d_andi = (d_op == 4'h6);
    wire d_ld = (d_op == 4'h7), d_st = (d_op == 4'h8), d_bcc = (d_op == 4'h9), d_jmp = (d_op == 4'hA), d_call = (d_op == 4'hB);
    wire d_io = (d_op == 4'hC), d_lda = (d_op == 4'hE), d_sta = (d_op == 4'hF);
    wire d_ret = dD && d_fn == 4'd0, d_jr = dD && d_fn == 4'd1, d_ldp = dD && d_fn == 4'd2, d_callr = dD && d_fn == 4'd3;

    // the branch condition: the flags are final in D
    reg d_cond;
    always @* case (d_rd)
        4'd0:  d_cond = 1'b1;
        4'd1:  d_cond = z;
        4'd2:  d_cond = !z;
        4'd3:  d_cond = c;
        4'd4:  d_cond = !c;
        4'd5:  d_cond = n;
        4'd6:  d_cond = !n;
        4'd7:  d_cond = v;
        4'd8:  d_cond = !v;
        4'd9:  d_cond = c && !z;
        4'd10: d_cond = !c || z;
        4'd11: d_cond = (n == v);
        4'd12: d_cond = (n != v);
        4'd13: d_cond = !z && (n == v);
        4'd14: d_cond = z || (n != v);
        default: d_cond = 1'b0;
    endcase

    // result sources (first X clock), one-hot or all zero
    reg r_b, r_sum, r_lg, r_min, r_max, r_mh, r_sh, r_swap, r_sext, r_zext, r_rrc, r_rlc, r_ldi, r_lui, r_io;
    reg x_wr, x_nz, x_cadd, x_csh, x_crrc, x_crlc;
    reg [3:0] x_tt;                   // the logic unit: result bit = x_tt[{a bit, operand bit}]
    reg x_lgimm;                      // ANDI: the operand is the 8 bit immediate
    reg x_inv, x_imm, x_a0, x_cin1, x_cinc;   // the adder: a + (imm ? i8 : b), the operand inverted for a subtraction; carry in 0, 1 or C
    reg x_io, x_n1, x_n2, x_n4, x_n5; // I/O instruction; the next X clock is phase 1, 2, 4, 5
    reg x_st, x_dmabs, x_ldp;         // store; the data memory address is the immediate; LDP
    reg x_jt, x_jb, x_take, x_push;   // PC: the immediate target, register b; Bcc taken; CALL / CALLR
    reg [11:0] x_pc1, x_bt;           // pc + 1, the branch target
    wire x_multi = x_n1 | x_n2 | x_n4 | x_n5;

    //////////////////////////////////////////////////////////////////////////
    // X: execution
    //////////////////////////////////////////////////////////////////////////
    // adder
    wire [15:0] ad_a   = x_a0 ? 16'd0 : a;
    wire [15:0] ad_b   = (x_imm ? i8s : b) ^ {16{x_inv}};
    wire        ad_cin = x_cin1 | (x_cinc & c);
    wire [16:0] ad_sum = {1'b0, ad_a} + {1'b0, ad_b} + {16'b0, ad_cin};
    wire        ad_v   = ~(ad_a[15] ^ ad_b[15]) & (ad_a[15] ^ ad_sum[15]);
    wire        lt     = ad_sum[15] ^ ad_v;                   // a < b signed, for MINS / MAXS (a - b)

    // logic unit
    wire [15:0] lg_b = x_lgimm ? {8'd0, i8} : b;
    reg  [15:0] lg_res;
    integer li;
    always @* for (li = 0; li < 16; li = li + 1) lg_res[li] = x_tt[{a[li], lg_b[li]}];

    // shifter: one right shifter; a left shift is the same on the bit-reversed word.  {fill, in, 0} >> n
    // leaves the last bit shifted out in bit 0 (a count of 0 gives 0 there, and then C is not changed)
    wire [3:0]  shcnt = (fn[2]) ? ra : b[3:0];     // fn 4-6: immediate count in the ra field
    wire        sh_left = (fn[1:0] == 2'd0);
    wire [15:0] sh_rev  = {a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10], a[11], a[12], a[13], a[14], a[15]};
    wire [15:0] sh_in   = sh_left ? sh_rev : a;
    wire        sh_fill = (fn[1:0] == 2'd2) & a[15];
    wire [32:0] sh_t    = {{16{sh_fill}}, sh_in, 1'b0} >> shcnt;
    wire [15:0] sh_o    = sh_t[16:1];
    wire [15:0] sh_res  = sh_left ? {sh_o[0], sh_o[1], sh_o[2], sh_o[3], sh_o[4], sh_o[5], sh_o[6], sh_o[7],
                                     sh_o[8], sh_o[9], sh_o[10], sh_o[11], sh_o[12], sh_o[13], sh_o[14], sh_o[15]} : sh_o;
    wire        sh_c    = sh_t[0];

    // MINS / MAXS: a or b
    wire        mm_a = (r_min & lt) | (r_max & !lt);
    wire [15:0] mm_res = mm_a ? a : b;

    // the result: a flat AND-OR of the sources (only one is selected; none in the extra X clocks of
    // an instruction that has no result of its own)
    wire [15:0] res =
        ({16{r_b}}    & b)                          | ({16{r_sum}}  & ad_sum[15:0])             |
        ({16{r_lg}}   & lg_res)                     | ({16{r_min | r_max}} & mm_res)           |
        ({16{r_mh}}   & mh)                         | ({16{r_sh}}   & sh_res)                    |
        ({16{r_swap}} & {a[7:0], a[15:8]})          | ({16{r_sext}} & {{8{a[7]}}, a[7:0]})       |
        ({16{r_zext}} & {8'd0, a[7:0]})             | ({16{r_rrc}}  & {c, a[15:1]})              |
        ({16{r_rlc}}  & {a[14:0], c})               | ({16{r_ldi}}  & {8'd0, i8})                |
        ({16{r_lui}}  & {i8, a[7:0]})               | ({16{r_io}}   & io_rdata)                  |
        ({16{p1}}     & dm_rd)                      | ({16{p2}}     & ir)                        |
        ({16{p4}}     & prod[15:0]);
    wire wr = (x_wr & p0) | p1 | p2 | p4;

    // I/O
    assign io_req   = xs && x_io && p0 && !halt;
    assign io_out   = xir[7];
    assign io_wide  = xir[6];
    assign io_port  = xir[5:0];
    assign io_wdata = a;
    assign io_waiting = io_req && !io_ack;

    // the X clock repeats while the instruction is not finished
    wire stall = !xs || (p0 && (x_multi || (x_io && !io_ack)));
    wire adv   = xs && !stall && !halt;               // the instruction in X completes (or its last phase)
    assign retire = adv;
    assign pc_o   = pc;

    // program counter
    wire [11:0] pc_n = stall ? pc :
                       p5 ? stk_q :
                       (p1 | p2 | p4) ? x_pc1 :
                       x_jt ? xir[11:0] :
                       x_jb ? b[11:0] :
                       x_take ? x_bt : x_pc1;

    // the program memory address: the next instruction, or the LDP data address
    wire [11:0] pm_raddr = rst ? 12'd0 : (xs && p0 && x_ldp) ? b[11:0] : pc_n;

    // data memory: LD / LDA read, ST / STA write
    wire [8:0] dm_ea = x_dmabs ? {1'b0, i8} : (b[8:0] + {5'd0, fn});
    wire       dm_we = xs && p0 && x_st && !halt;

    always @(posedge clk) begin
        if (pm_we) pm[pm_waddr] <= pm_wdata;
        ir <= pm[pm_raddr];
    end
    always @(posedge clk) begin
        if (dm_we && !rst) dm[dm_ea] <= a;
        dm_rd <= dm[dm_ea];
    end
    always @(posedge clk) begin
        if (!rst && adv && x_push) stk[sp] <= x_pc1;
        stk_q <= stk[sp - 3'd1];
    end
    // the register file: written when an instruction completes, read in D (the output registers are a_r and b_r)
    always @(posedge clk) begin
        if (adv && wr && !rst) rf[rd] <= res;
    end
    always @(posedge clk) begin
        if (!xs && !halt) begin
            a_r <= rf[ir[11:8]];
            b_r <= rf[ir[7:4]];
        end
    end
    always @(posedge clk) prod <= a_r * b_r;       // MUL: ready in the clock after the first X clock

    wire set_c = x_cadd | (x_csh & (shcnt != 4'd0)) | x_crrc | x_crlc;
    wire c_new = x_cadd ? ad_sum[16] : x_csh ? sh_c : x_crrc ? a[0] : a[15];

    always @(posedge clk) begin
        if (rst) begin
            pc <= 12'd0; xs <= 1'b0; p1 <= 1'b0; p2 <= 1'b0; p4 <= 1'b0; p5 <= 1'b0;
            zres <= 16'h0001; c <= 1'b0; v <= 1'b0; sp <= 3'd0; mh <= 16'd0;
        end else if (!halt) begin
            if (!xs) begin                                      // D
                xir <= ir;
                xs  <= 1'b1;
                r_b <= d_mov;
                r_sum <= d_add | d_adc | d_sub | d_sbc | d_cmp | d_neg | d_addi | d_cmpi;
                r_lg  <= d_and | d_or | d_xor | d_tst | d_not | d_andi;
                r_min <= d_mins;  r_max <= d_maxs;  r_mh <= d_mfh;  r_sh <= d_sh;
                r_swap <= d_swap; r_sext <= d_sext; r_zext <= d_zext; r_rrc <= d_rrc; r_rlc <= d_rlc;
                r_ldi <= d_ldi;   r_lui <= d_lui;   r_io <= d_io && !ir[7];
                x_wr  <= !(d_cmp | d_tst | d_cmpi) &&
                         (d_mov | d_add | d_adc | d_sub | d_sbc | d_and | d_or | d_xor | d_mins | d_maxs | d_mfh | d_neg | d_not |
                          d_sh | d_swap | d_sext | d_zext | d_rrc | d_rlc | d_ldi | d_lui | d_addi | d_andi | (d_io && !ir[7]));
                x_nz  <= d_add | d_adc | d_sub | d_sbc | d_and | d_or | d_xor | d_cmp | d_tst | d_mins | d_maxs | d_neg | d_not |
                         d_sh | d_sext | d_zext | d_rrc | d_rlc | d_addi | d_cmpi | d_andi;
                x_cadd <= d_add | d_adc | d_sub | d_sbc | d_cmp | d_neg | d_addi | d_cmpi;
                x_csh  <= d_sh;  x_crrc <= d_rrc;  x_crlc <= d_rlc;
                x_tt   <= d_or ? 4'b1110 : d_xor ? 4'b0110 : d_not ? 4'b0101 : 4'b1000;   // AND OR XOR NOT, AND otherwise
                x_lgimm <= d_andi;
                x_inv  <= d_sub | d_sbc | d_cmp | d_mins | d_maxs | d_neg | d_cmpi;
                x_imm  <= d_addi | d_cmpi;
                x_a0   <= d_neg;
                x_cin1 <= d_sub | d_cmp | d_mins | d_maxs | d_neg | d_cmpi;
                x_cinc <= d_adc | d_sbc;
                x_io   <= d_io;
                x_n1   <= d_ld | d_lda;
                x_n2   <= d_ldp;
                x_n4   <= d_mul;
                x_n5   <= d_ret;
                x_st   <= d_st | d_sta;
                x_dmabs <= d_lda | d_sta;
                x_ldp  <= d_ldp;
                x_jt   <= d_jmp | d_call;
                x_jb   <= d_jr | d_callr;
                x_take <= d_bcc && d_cond;
                x_push <= d_call | d_callr;
                x_pc1  <= pc + 12'd1;
                x_bt   <= pc + 12'd1 + {{4{ir[7]}}, ir[7:0]};
            end else begin                                      // X
                pc <= pc_n;
                p1 <= p0 && x_n1;
                p2 <= p0 && x_n2;
                p4 <= p0 && x_n4;
                p5 <= p0 && x_n5;
                if (adv) begin
                    xs <= 1'b0;
                    if (x_nz) zres <= res;
                    if (set_c) c <= c_new;
                    if (x_cadd) v <= ad_v;
                    if (p4) mh <= prod[31:16];
                    if (x_push) sp <= sp + 3'd1;
                    if (p5) sp <= sp - 3'd1;
                end
            end
        end
    end
endmodule
