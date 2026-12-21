// tb_qd_top.v - the whole chip (top.v) against the reference model of QuickDraw: one scene of
// test/qd_test.c (QD_RTL=dir exports them) is played through the bus registers exactly as the CPU
// would do, with the answers read back through $0D, then the VRAM is compared with the one the
// model computed.
//
//   +DIR=dir +SC=n   the scene files dir/sNNNN.*       +HEX=file   the firmware (default qd_fw.hex)
//   +GAP=n           clocks of a bus cycle's idle time (default 8)
// Build with -DQD_SIM_NODESKTOP: the engine then leaves the VRAM alone at reset.
`timescale 1ns/1ps
module tb_qd_top;
    reg clk25 = 0;
    always #20 clk25 = ~clk25;

    reg        cs_n = 1, rd_n = 1, wr_n = 1;
    reg  [4:0] a = 0;
    reg  [7:0] dout = 0;
    reg        doe = 0;
    wire [7:0] extbus_d;
    assign extbus_d = doe ? dout : 8'bZ;
    wire       irq_n;
    wire [3:0] vga_r, vga_g, vga_b;
    wire       vga_hsync, vga_vsync, spi_sck, spi_mosi, spi_ssel_n_sd, audio_lrck, audio_bck, audio_data;

    top dut(.clk25(clk25), .extbus_cs_n(cs_n), .extbus_rd_n(rd_n), .extbus_wr_n(wr_n), .extbus_a(a),
            .extbus_d(extbus_d), .extbus_irq_n(irq_n), .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
            .vga_hsync(vga_hsync), .vga_vsync(vga_vsync), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
            .spi_miso(1'b0), .spi_ssel_n_sd(spi_ssel_n_sd), .audio_lrck(audio_lrck),
            .audio_bck(audio_bck), .audio_data(audio_data));

    integer gap = 8;
    task idle_clks(input integer n); begin repeat (n) @(posedge clk25); end endtask

    // a write cycle: address first, then CS and WR; the data is valid until after they go
    task bwr(input [4:0] ad, input [7:0] v);
    begin
        a = ad; dout = v; doe = 1;
        idle_clks(1);
        cs_n = 0; wr_n = 0;
        idle_clks(6);
        cs_n = 1; wr_n = 1;
        #3 doe = 0;
        idle_clks(gap);
    end endtask

    task brd(input [4:0] ad, output [7:0] v);
    begin
        a = ad;
        idle_clks(1);
        cs_n = 0; rd_n = 0;
        idle_clks(6);
        v = extbus_d;
        cs_n = 1; rd_n = 1;
        idle_clks(gap);
    end endtask

    reg [7:0]  stream [0:262143];
    reg [7:0]  resexp [0:65535];
    reg [7:0]  resgot [0:65535];
    reg [31:0] exp10 [0:16383];
    reg [31:0] exp32 [0:16383];
    reg [1023:0] dir, hexfile, path;
    integer sc, slen, rlen, ngot, pos, n, i, errs, fd, k, quiet;
    reg [7:0] st, v, fr;
    integer t0, tend, maxclk, clk_count;

    always @(posedge clk25) clk_count = clk_count + 1;
    integer n_ret = 0, n_busy = 0;
    always @(posedge clk25) begin if (dut.qde_sys.retire) n_ret = n_ret + 1; if (dut.qde_sys.busy) n_busy = n_busy + 1; end
    integer verbose = 0;
    initial if ($test$plusargs("VERBOSE")) verbose = 1;
    always @(posedge clk25) if (verbose && clk_count % 20000 == 0)
        $display("  clk %0d pc %03x iost %0d port %0d req %b out %b cmdcnt %0d busy %b", clk_count, dut.qde_sys.pc_o,
                 dut.qde_sys.st, dut.qde_sys.io_port, dut.qde_sys.io_req, dut.qde_sys.io_out, dut.qde_sys.cmd_cnt, dut.qde_sys.blt_busy);

    task drain;
    begin
        brd(5'h0E, st);
        while (st[5] && ngot < 65536) begin
            brd(5'h0D, v);
            resgot[ngot] = v; ngot = ngot + 1;
            brd(5'h0E, st);
        end
    end endtask

    initial begin
        clk_count = 0;
        if (!$value$plusargs("DIR=%s", dir)) begin $display("FAIL: +DIR"); $finish; end
        if (!$value$plusargs("SC=%d", sc)) sc = 0;
        if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "qd_fw.hex";
        if (!$value$plusargs("GAP=%d", gap)) gap = 8;
        if (!$value$plusargs("MAXCLK=%d", maxclk)) maxclk = 200000000;
        #1;
        $readmemh(hexfile, dut.qde_sys.core.pm);
        $sformat(path, "%0s/s%04d.len", dir, sc);
        fd = $fopen(path, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", path); $finish; end
        k = $fscanf(fd, "%d %d", slen, rlen);
        $fclose(fd);
        $sformat(path, "%0s/s%04d.cmd", dir, sc);   $readmemh(path, stream);
        $sformat(path, "%0s/s%04d.res", dir, sc);   $readmemh(path, resexp);
        $sformat(path, "%0s/s%04d.init10", dir, sc); $readmemh(path, dut.vram_if.main_ram.blk10);
        $sformat(path, "%0s/s%04d.init32", dir, sc); $readmemh(path, dut.vram_if.main_ram.blk32);
        $sformat(path, "%0s/s%04d.exp10", dir, sc);  $readmemh(path, exp10);
        $sformat(path, "%0s/s%04d.exp32", dir, sc);  $readmemh(path, exp32);
        ngot = 0; pos = 0; errs = 0;

        idle_clks(300);                                  // power-on reset
        // the firmware's reset: BUSY until it waits for the first command
        brd(5'h0E, st);
        i = 0;
        while (st[7] !== 1'b0 && i < 20000) begin brd(5'h0E, st); i = i + 1; end
        if (st[7] !== 1'b0) begin $display("FAIL scene %0d: the engine did not come up (status %02x)", sc, st); $finish; end

        // the discovery frames
        bwr(5'h05, 8'h7C); brd(5'h09, v);
        if (v !== "Q") begin $display("FAIL: discovery 'Q' read %02x", v); errs = errs + 1; end
        bwr(5'h05, 8'h00);

        t0 = clk_count;
        while (pos < slen) begin
            drain;
            brd(5'h0F, fr);
            n = fr;
            if (n > slen - pos) n = slen - pos;
            if (n > 16) n = 16;
            for (i = 0; i < n; i = i + 1) begin bwr(5'h0D, stream[pos]); pos = pos + 1; end
            if (clk_count > maxclk) begin $display("FAIL scene %0d: timeout sending (%0d of %0d)", sc, pos, slen); $finish; end
        end
        // wait until everything is done: BUSY low and nothing left to read, three times in a row
        k = 0;
        while (k < 3) begin
            drain;
            brd(5'h0E, st);
            if (st[7] === 1'b0 && st[5] === 1'b0) k = k + 1; else k = 0;
            if (clk_count > maxclk) begin $display("FAIL scene %0d: timeout waiting (status %02x)", sc, st); $finish; end
        end
        tend = clk_count;

        if (ngot != rlen) begin
            $display("FAIL scene %0d: %0d answer bytes, expected %0d", sc, ngot, rlen); errs = errs + 1;
        end
        for (i = 0; i < ngot && i < rlen; i = i + 1)
            if (resgot[i] !== resexp[i] && errs < 12) begin
                $display("FAIL scene %0d: answer byte %0d is %02x, expected %02x", sc, i, resgot[i], resexp[i]);
                errs = errs + 1;
            end
        for (i = 0; i < 16384; i = i + 1)
            if (dut.vram_if.main_ram.blk10[i] !== exp10[i] && errs < 12) begin
                $display("FAIL scene %0d: VRAM word %05x is %08x, expected %08x", sc, i * 4, dut.vram_if.main_ram.blk10[i], exp10[i]);
                errs = errs + 1;
            end
        for (i = 0; i < 15360; i = i + 1)               // up to $1F000, where the engine's own areas begin
            if (dut.vram_if.main_ram.blk32[i] !== exp32[i] && errs < 12) begin
                $display("FAIL scene %0d: VRAM word %05x is %08x, expected %08x", sc, 65536 + i * 4, dut.vram_if.main_ram.blk32[i], exp32[i]);
                errs = errs + 1;
            end
        if (errs == 0) $display("PASS scene %0d: %0d command bytes, %0d answer bytes, %0d clocks; engine %0d instructions in %0d busy clocks", sc, slen, rlen, tend - t0, n_ret, n_busy);
        $finish;
    end
endmodule
