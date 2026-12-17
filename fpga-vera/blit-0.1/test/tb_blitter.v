// tb_blitter.v - blitter against the C reference model (blit_model.c).
//
// blitter + vram_if + main_ram (Icarus model) as in top.v; three random VRAM
// readers stand for the layer and sprite renderers and compete for the RAM
// (+CONT=n: a reader asks for the RAM with probability 1/n per free cycle).
// The stream file (+CASES=file) is produced by blit_model.c.
`timescale 1ns/1ps
module tb_blitter;
    reg clk = 0;
    always #20 clk = ~clk;                 // 25 MHz
    reg rst = 1;

    // blitter register window
    reg        do_write = 0, do_read = 0;
    reg  [4:0] access_addr = 0;
    reg  [7:0] write_data = 0;
    wire [7:0] rd_index, rd_data, rd_status;
    wire       done_pulse;

    wire [14:0] b_addr;
    wire        b_strobe, b_write, b_ack;
    wire  [3:0] b_lane;
    wire  [7:0] b_wrdata;
    wire [31:0] b_rddata;

    blitter dut(.clk(clk), .rst(rst),
        .do_write(do_write), .do_read(do_read), .access_addr(access_addr), .write_data(write_data),
        .rd_index(rd_index), .rd_data(rd_data), .rd_status(rd_status), .done_pulse(done_pulse),
        .bus_addr(b_addr), .bus_strobe(b_strobe), .bus_write(b_write), .bus_lane(b_lane),
        .bus_wrdata(b_wrdata), .bus_rddata(b_rddata), .bus_ack(b_ack));

    // random readers on interfaces 1..3 (strobe = request && !ack, as the renderers)
    reg [14:0] v1_addr, v2_addr, v3_addr;
    reg        v1_req = 0, v2_req = 0, v3_req = 0;
    wire       v1_ack, v2_ack, v3_ack;
    integer    cont = 8;
    always @(posedge clk) begin
        if (v1_ack) v1_req <= 0; else if (!v1_req && ($random % cont) == 0) begin v1_req <= 1; v1_addr <= $random; end
        if (v2_ack) v2_req <= 0; else if (!v2_req && ($random % cont) == 0) begin v2_req <= 1; v2_addr <= $random; end
        if (v3_ack) v3_req <= 0; else if (!v3_req && ($random % cont) == 0) begin v3_req <= 1; v3_addr <= $random; end
    end

    vram_if vif(.clk(clk),
        .if0_addr(17'd0), .if0_addr_nibble(1'b0), .if0_4bit_mode(1'b0), .if0_transparency_enabled(1'b0),
        .if0_wrdata(8'd0), .if0_rddata(), .if0_strobe(1'b0), .if0_write(1'b0),
        .if1_addr(v1_addr), .if1_rddata(), .if1_strobe(v1_req && !v1_ack), .if1_ack(v1_ack),
        .if2_addr(v2_addr), .if2_rddata(), .if2_strobe(v2_req && !v2_ack), .if2_ack(v2_ack),
        .if3_addr(v3_addr), .if3_rddata(), .if3_strobe(v3_req && !v3_ack), .if3_ack(v3_ack),
        .if4_addr(b_addr), .if4_write(b_write), .if4_lane(b_lane), .if4_wrdata(b_wrdata),
        .if4_rddata(b_rddata), .if4_strobe(b_strobe), .if4_ack(b_ack));

    // ---- VRAM word access by hierarchy
    function [31:0] getw(input [14:0] w);
        getw = w[14] ? vif.main_ram.blk32[w[13:0]] : vif.main_ram.blk10[w[13:0]];
    endfunction
    task setw(input [14:0] w, input [31:0] v);
        begin
            if (w[14]) vif.main_ram.blk32[w[13:0]] = v; else vif.main_ram.blk10[w[13:0]] = v;
        end
    endtask

    // ---- bus
    reg [5:0] exp_idx = 0;
    task bus_write(input [4:0] a, input [7:0] d);
        begin
            @(posedge clk); do_write <= 1; access_addr <= a; write_data <= d;
            @(posedge clk); do_write <= 0;
        end
    endtask
    task reg_write(input [5:0] idx, input [7:0] data);
        begin
            if (idx !== exp_idx) begin bus_write(5'h1B, {2'b00, idx}); exp_idx = idx; end
            bus_write(5'h1C, data);
            exp_idx = exp_idx + 1;
        end
    endtask

    // ---- stream
    integer fd, r, errors = 0, cases = 0, dones = 0, i, n, timeout;
    reg [63:0] tok;
    reg [31:0] x, want;
    integer base, nw, seed, idx, data;
    reg [7:0] regs [0:31];
    reg [1023:0] fname;

    always @(posedge clk) if (done_pulse) dones = dones + 1;

    // +TRACE=n: every access of the blitter in blit n (address, data)
    integer bench = 0;
    initial if (!$value$plusargs("BENCH=%d", bench)) bench = 0;
    integer trace_case = -1;
    initial if (!$value$plusargs("TRACE=%d", trace_case)) trace_case = -1;
    always @(posedge clk) if (cases == trace_case && b_ack) begin
        if (dut.bwrite_r) $display("  t=%0t WR  addr=%05x lane=%b data=%02x  state=%0d", $time, dut.baddr_r, dut.blane_r, dut.wdata_r, dut.state_r);
        else              $display("  t=%0t RD  addr=%05x byte=%02x          state=%0d", $time, dut.baddr_r, dut.rd_lane, dut.state_r);
    end

    task show_regs;
        integer k;
        begin
            $write("  regs:");
            for (k = 0; k < 26; k = k + 1) $write(" %02x", regs[k]);
            $write("\n");
        end
    endtask

    initial begin
        if (!$value$plusargs("CASES=%s", fname)) fname = "cases.txt";
        if (!$value$plusargs("CONT=%d", cont)) cont = 8;
        fd = $fopen(fname, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", fname); $finish; end
        repeat (4) @(posedge clk);
        rst <= 0;
        repeat (4) @(posedge clk);

        r = $fscanf(fd, "%s", tok);
        while (tok != "E" && r == 1) begin
            if (tok == "Z") begin
                r = $fscanf(fd, "%d %d %d", base, nw, seed);
                x = seed;
                for (i = 0; i < nw; i = i + 1) begin
                    x = x ^ (x << 13); x = x ^ (x >> 17); x = x ^ (x << 5);
                    setw(base + i, x);
                end
            end else if (tok == "R") begin
                r = $fscanf(fd, "%d %d", idx, data);
                regs[idx] = data;
                reg_write(idx, data);
            end else if (tok == "P") begin
                r = $fscanf(fd, "%d %d", base, nw);
                for (i = 0; i < nw; i = i + 1) begin
                    r = $fscanf(fd, "%h", want);
                    setw(base + i, want);
                end
            end else if (tok == "Q") begin
                r = $fscanf(fd, "%d %d", idx, data);
                bus_write(5'h1B, {2'b00, idx[5:0]}); exp_idx = idx;
                repeat (4) @(posedge clk);
                if (rd_data !== data[7:0]) begin
                    errors = errors + 1;
                    $display("FAIL case %0d: register %0d reads %02x, wanted %02x", cases, idx, rd_data, data[7:0]);
                end
            end else if (tok == "G" || tok == "L") begin
                cases = cases + 1;
                n = dones;
                bus_write(5'h1D, tok == "L" ? 8'h04 : 8'h01);      // GO or LISTGO
                repeat (4) @(posedge clk);          // a CPU polls >= 2 us later
                timeout = 0;
                while (rd_status[7] && timeout < 3000000) begin
                    @(posedge clk); timeout = timeout + 1;
                    // the CPU writes the register index while the blitter works: it must be ignored
                    if (!bench && (timeout % 61) == 17) begin bus_write(5'h1B, $random); exp_idx = 6'bxxxxxx; end
                    // ... and reads the data window (which steps the index): a list must not notice
                    if (!bench && ($random & 15) == 0) begin
                        do_read <= 1; access_addr <= 5'h1C;
                        @(posedge clk); do_read <= 0; exp_idx = 6'bxxxxxx;
                    end
                end
                if (timeout >= 3000000) begin
                    errors = errors + 1;
                    $display("FAIL case %0d: blitter still busy after 3M clocks", cases);
                    show_regs;
                    $finish;
                end
                if (bench) $display("BENCH blit %0d: %0d clocks = %0d us", cases, timeout + 4, (timeout + 4) / 25);
                repeat (3) @(posedge clk);
                if (tok == "L") exp_idx = 6'bxxxxxx;             // a list leaves the register index at its last entry
                if (dones != n + 1) begin
                    errors = errors + 1;
                    $display("FAIL case %0d: %0d done pulses, wanted 1", cases, dones - n);
                end
            end else if (tok == "C") begin
                r = $fscanf(fd, "%d %d", base, nw);
                n = 0;
                for (i = 0; i < nw; i = i + 1) begin
                    r = $fscanf(fd, "%h", want);
                    if (getw(base + i) !== want) begin
                        if (n < 6) $display("FAIL case %0d: word %0d (byte %0d of the window) is %08x, wanted %08x",
                                            cases, base + i, 4 * i, getw(base + i), want);
                        n = n + 1;
                    end
                end
                if (n) begin errors = errors + 1; $display("  %0d words differ", n); show_regs; end
            end else if (tok == "F") begin
                n = 0;
                for (i = 0; i < 32768; i = i + 1) begin
                    r = $fscanf(fd, "%h", want);
                    if (getw(i) !== want) begin
                        if (n < 6) $display("FAIL final image: word %0d is %08x, wanted %08x", i, getw(i), want);
                        n = n + 1;
                    end
                end
                if (n) begin errors = errors + 1; $display("  %0d words of the whole VRAM differ", n); end
            end else begin
                $display("FAIL: bad token %0s in the stream", tok);
                errors = errors + 1;
                $finish;
            end
            r = $fscanf(fd, "%s", tok);
        end

        if (tok != "E") begin errors = errors + 1; $display("FAIL: the stream ended without E (truncated file?)"); end
        if (errors == 0) $display("PASS blitter: %0d blits equal to the C model (reader contention 1/%0d)", cases, cont);
        else             $display("FAIL blitter: %0d errors in %0d blits", errors, cases);
        $finish;
    end
endmodule
