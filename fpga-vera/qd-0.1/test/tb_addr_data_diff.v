// Differential test: addr_data of blit-0.1 against the original addr_data of
// 48.0.1 (renamed addr_data_ref by run.sh), driven by the same random stream
// of register accesses.  Everything the original does *without* the cache FX
// must be identical cycle by cycle: the VRAM address ports, DATA0/1 and the
// internal bus towards VRAM (ib_*), with the FX in "normal" ADDR1 mode.
//
// Excluded from the stimulus (functions removed in blit-0.1):
//   FX_CTRL bits 6..4 (cache write / cache fill / one-byte cache cycling) and
//   bits 1..0 (ADDR1 mode: always 0 = normal; line draw, polygon and affine are gone),
//   $0C with DCSEL=2 (multiplier / accumulator / cache increment mode),
//   everything with DCSEL=6 (cache access), $0A DCSEL=2 bit 0 (2-bit polygon).
// The FX position / increment / tile registers ($09-$0C, DCSEL 3..5) are still
// written randomly: in normal mode they must not influence anything compared.
// Ignored in the comparison: nibble / 4-bit / transparency flags of ib_* when
// the access goes to the old PSG area $1F9C0-$1F9FF (no longer special).  The
// area is taken from the address of the DATA0/DATA1 write itself, sampled at the
// clock edge: ib_addr is not enough, because a fetch-ahead in the same cycle
// replaces ib_addr but leaves the flags of the write.
`timescale 1ns/1ps

// stub used only by the reference: the multiplier is never enabled here
module mult_accum(input wire clk, input wire [15:0] input_a_16, input wire [15:0] input_b_16,
    input wire mult_enabled, input wire reset_accum, input wire accumulate, input wire add_or_sub,
    output wire [31:0] output_32);
    assign output_32 = 32'd0;
endmodule

module tb_addr_data_diff;
    reg clk = 0, reset = 1;
    always #20 clk = !clk;

    reg        do_read = 0, do_write = 0;
    reg  [4:0] access_addr = 0;
    reg  [7:0] write_data = 0, vram_rddata = 0;
    reg        vram_addr_select = 0;
    reg  [5:0] dc_select = 0;

    // reference outputs
    wire [16:0] r_a0, r_a1, r_iba;
    wire        r_n0, r_n1, r_ni0, r_ni1, r_d0, r_d1, r_ibn, r_ib4, r_ibt, r_ibw, r_iba_acc, r_fxt, r_fxh, r_fx4;
    wire  [3:0] r_i0, r_i1;
    wire  [7:0] r_data0, r_data1, r_ibd, r_fll, r_flh;
    wire  [1:0] r_fxm;
    wire        r_x1, r_x2, r_x3, r_x4, r_x5, r_x6;
    wire [31:0] r_x32;
    wire  [7:0] r_x8;

    addr_data_ref ref0(.reset(reset), .clk(clk), .do_read(do_read), .do_write(do_write),
        .access_addr(access_addr), .write_data(write_data), .vram_rddata(vram_rddata),
        .vram_addr_select(vram_addr_select), .dc_select(dc_select),
        .vram_addr_0(r_a0), .vram_addr_1(r_a1), .vram_addr_nib_0(r_n0), .vram_addr_nib_1(r_n1),
        .vram_addr_incr_0(r_i0), .vram_addr_incr_1(r_i1), .vram_addr_nib_incr_0(r_ni0), .vram_addr_nib_incr_1(r_ni1),
        .vram_addr_decr_0(r_d0), .vram_addr_decr_1(r_d1), .vram_data0(r_data0), .vram_data1(r_data1),
        .ib_addr(r_iba), .ib_addr_nibble(r_ibn), .ib_4bit_mode(r_ib4),
        .ib_cache_write_enabled(r_x1), .ib_transparency_enabled(r_ibt), .ib_one_byte_cache_cycling(r_x2),
        .ib_mult_accum_cache32(r_x32), .ib_cache8(r_x8), .ib_wrdata(r_ibd), .ib_write(r_ibw), .ib_do_access(r_iba_acc),
        .fx_transparency_enabled(r_fxt), .fx_cache_write_enabled(r_x3), .fx_cache_fill_enabled(r_x4),
        .fx_one_byte_cache_cycling(r_x5), .fx_16bit_hop(r_fxh), .fx_4bit_mode(r_fx4), .fx_addr1_mode(r_fxm),
        .fx_fill_length_low(r_fll), .fx_fill_length_high(r_flh));

    wire [16:0] n_a0, n_a1, n_iba;
    wire        n_n0, n_n1, n_ni0, n_ni1, n_d0, n_d1, n_ibn, n_ib4, n_ibt, n_ibw, n_iba_acc, n_fxt, n_fxh, n_fx4;
    wire  [3:0] n_i0, n_i1;
    wire  [7:0] n_data0, n_data1, n_ibd;

    addr_data new0(.reset(reset), .clk(clk), .do_read(do_read), .do_write(do_write),
        .access_addr(access_addr), .write_data(write_data), .vram_rddata(vram_rddata),
        .vram_addr_select(vram_addr_select), .dc_select(dc_select),
        .vram_addr_0(n_a0), .vram_addr_1(n_a1), .vram_addr_nib_0(n_n0), .vram_addr_nib_1(n_n1),
        .vram_addr_incr_0(n_i0), .vram_addr_incr_1(n_i1), .vram_addr_nib_incr_0(n_ni0), .vram_addr_nib_incr_1(n_ni1),
        .vram_addr_decr_0(n_d0), .vram_addr_decr_1(n_d1), .vram_data0(n_data0), .vram_data1(n_data1),
        .ib_addr(n_iba), .ib_addr_nibble(n_ibn), .ib_4bit_mode(n_ib4), .ib_transparency_enabled(n_ibt),
        .ib_wrdata(n_ibd), .ib_write(n_ibw), .ib_do_access(n_iba_acc),
        .fx_transparency_enabled(n_fxt), .fx_16bit_hop(n_fxh), .fx_4bit_mode(n_fx4));

    reg psg_write_q = 0;
    always @(posedge clk) psg_write_q <= ref0.is_audio_address && do_write && (access_addr == 5'h03 || access_addr == 5'h04);
    wire in_psg_area = (r_iba[16:6] == 11'b11111100111) || psg_write_q;

    wire [127:0] rv = {r_a0, r_a1, r_n0, r_n1, r_i0, r_i1, r_ni0, r_ni1, r_d0, r_d1, r_data0, r_data1,
                       r_iba, r_ibd, r_ibw, r_iba_acc, r_fxt, r_fxh, r_fx4};
    wire [127:0] nv = {n_a0, n_a1, n_n0, n_n1, n_i0, n_i1, n_ni0, n_ni1, n_d0, n_d1, n_data0, n_data1,
                       n_iba, n_ibd, n_ibw, n_iba_acc, n_fxt, n_fxh, n_fx4};
    wire [2:0] rf = {r_ibn, r_ib4, r_ibt};
    wire [2:0] nf = {n_ibn, n_ib4, n_ibt};

    integer cycle = 0, errors = 0;
    integer n_wr = 0, n_rd = 0, n_acc = 0, n_hop = 0, n_4bit = 0, n_trans = 0;
    reg [31:0] seed = 32'h1234abcd;
    integer rnd;
    integer pick;

    task stimulus;
        begin
            rnd = $random(seed);
            do_read = 0; do_write = 0;
            case (rnd[3:0])
                4'd0, 4'd1, 4'd2, 4'd3, 4'd4: do_write = 1;
                4'd5, 4'd6, 4'd7:             do_read  = 1;
                default: ;
            endcase
            rnd = $random(seed);
            pick = rnd[7:0] % 14;
            case (pick)
                0: access_addr = 5'h00;  1: access_addr = 5'h01;  2: access_addr = 5'h02;
                3: access_addr = 5'h03;  4: access_addr = 5'h04;  5: access_addr = 5'h03;
                6: access_addr = 5'h04;  7: access_addr = 5'h09;  8: access_addr = 5'h0A;
                9: access_addr = 5'h0B;  10: access_addr = 5'h0C; 11: access_addr = 5'h09;
                12: access_addr = 5'h03; default: access_addr = 5'h04;
            endcase
            rnd = $random(seed);
            if (rnd[2:0] == 0) dc_select = rnd[11:8] % 6;                 // 0..5, never 6
            if (rnd[5:3] == 0) vram_addr_select = rnd[12];
            write_data  = $random(seed);
            vram_rddata = $random(seed);
            if (access_addr == 5'h09 && dc_select == 2) write_data = write_data & 8'h8C;   // ADDR1 mode 0, no cache bits
            if (access_addr == 5'h0A && dc_select == 2) write_data = write_data & 8'hFE;
            if (access_addr == 5'h0C && dc_select == 2) do_write = 0;
        end
    endtask

    always @(negedge clk) begin
        if (!reset) begin
            cycle = cycle + 1;
            if (rv !== nv || (!in_psg_area && rf !== nf)) begin
                errors = errors + 1;
                if (errors < 6) begin
                    $display("MISMATCH at cycle %0d (acc %02x wr=%b rd=%b dcsel=%0d)", cycle, access_addr, do_write, do_read, dc_select);
                    $display("   ref %h flags %b", rv, rf);
                    $display("   new %h flags %b", nv, nf);
                end
            end
            if (do_write) n_wr = n_wr + 1;
            if (do_read)  n_rd = n_rd + 1;
            if (r_iba_acc) n_acc = n_acc + 1;
            if (r_fxh) n_hop = n_hop + 1;
            if (r_fx4) n_4bit = n_4bit + 1;
            if (r_fxt) n_trans = n_trans + 1;
        end
        stimulus;
    end

    initial begin
        #200 reset = 0;
        #(40 * 600000);
        if (errors == 0 && n_acc > 10000 && n_hop > 1000 && n_4bit > 1000 && n_trans > 1000)
            $display("PASS addr_data: %0d cycles identical to 48.0.1 (writes %0d reads %0d vram accesses %0d; cycles in 16-bit hop %0d 4bit %0d transparent %0d)",
                     cycle, n_wr, n_rd, n_acc, n_hop, n_4bit, n_trans);
        else
            $display("FAIL addr_data: %0d mismatches in %0d cycles (vram accesses %0d, hop %0d 4bit %0d trans %0d)",
                     errors, cycle, n_acc, n_hop, n_4bit, n_trans);
        $finish;
    end
endmodule
