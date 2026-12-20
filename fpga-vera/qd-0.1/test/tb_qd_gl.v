// tb_qd_gl.v - the whole chip through its bus pins ONLY (no hierarchical reference), so that the same
// file runs on the RTL (top.v) and on the netlist of the bitstream (out/qd.json: test/gatelevel.sh).
// It is built WITHOUT -DQD_SIM_NODESKTOP: the engine's reset routine paints the desktop, as in the
// bitstream.  Every value it reads is printed ("R label = hex"), the VGA pins are folded into a
// checksum clock by clock, and gatelevel.sh requires the two logs to be equal: the netlist does what
// the RTL does, with the pictures unit, the oval / polygon / line paths, the cursor and the video.
//
//   desktop (BUSY), discovery, version, SYNC / ECHO
//   drawing on the screen: rectangles, invert, oval, line, polygon, GET_PIXEL on a grid
//   pictures: REC_BEGIN / REC_END, EXEC_LIST, the record that does not fit, a list that jumps to another
//   cursor (image and mask drawn by the engine into the VRAM), colours, and the VGA picture they make
`timescale 1ns/1ps
module tb_qd_gl;
    reg clk25 = 0;
    always #20 clk25 = ~clk25;
    reg cs_n = 1, rd_n = 1, wr_n = 1;
    reg [4:0] a = 0;
    reg [7:0] dout = 0;
    reg doe = 0;
    wire [7:0] extbus_d;
    assign extbus_d = doe ? dout : 8'bZ;
    wire irq_n;
    wire [3:0] vga_r, vga_g, vga_b;
    wire vga_hsync, vga_vsync, spi_sck, spi_mosi, spi_ssel_n_sd, audio_lrck, audio_bck, audio_data;

    top dut(.clk25(clk25), .extbus_cs_n(cs_n), .extbus_rd_n(rd_n), .extbus_wr_n(wr_n), .extbus_a(a),
            .extbus_d(extbus_d), .extbus_irq_n(irq_n), .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
            .vga_hsync(vga_hsync), .vga_vsync(vga_vsync), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
            .spi_miso(1'b0), .spi_ssel_n_sd(spi_ssel_n_sd), .audio_lrck(audio_lrck),
            .audio_bck(audio_bck), .audio_data(audio_data));

    // ---- the VGA pins: a checksum of every clock, X counted, and what the colours make ----
    wire [12:0] vo = {vga_hsync, vga_vsync, vga_r, vga_g, vga_b};
    wire [11:0] rgb = {vga_r, vga_g, vga_b};
    reg [31:0] ck = 32'h811C9DC5;
    integer nclk = 0, xclk = 0, ix;
    reg [12:0] vc;
    reg colors_set = 0;
    integer n_c0 = 0, n_c1 = 0, run = 0, maxrun = 0;
    always @(posedge clk25) begin
        nclk <= nclk + 1;
        if (nclk > 400) begin
            vc = vo;
            for (ix = 0; ix < 13; ix = ix + 1)
                if (vo[ix] !== 1'b0 && vo[ix] !== 1'b1) begin vc[ix] = 1'b0; xclk = xclk + 1; end
            ck <= (ck ^ {19'b0, vc}) * 32'h01000193;
            if (colors_set) begin
                if (rgb === 12'h123) n_c0 = n_c0 + 1;
                if (rgb === 12'hFED) begin
                    n_c1 = n_c1 + 1; run = run + 1;
                    if (run > maxrun) maxrun = run;
                end else run = 0;
            end
        end
    end
    // the line the video is on: one hsync pulse ends a line, the first line is the first after the reset
    // (nclk > 4: the RTL's output register starts at X and becomes 0 at the first clock, which Verilog counts as a falling
    // edge; the netlist's starts at 0.  That one edge made vline one more in the RTL, the cursor one line lower, and the checksum differ.)
    integer vline = 0;
    always @(negedge vga_hsync) if (nclk > 4) vline = vline + 1;

    // ---- the bus ----
    task idle_clks(input integer n); begin repeat (n) @(posedge clk25); end endtask
    task bwr(input [4:0] ad, input [7:0] v);
    begin
        a = ad; dout = v; doe = 1; idle_clks(1);
        cs_n = 0; wr_n = 0; idle_clks(6); cs_n = 1; wr_n = 1; #3 doe = 0; idle_clks(8);
    end endtask
    task brd(input [4:0] ad, output [7:0] v);
    begin
        a = ad; idle_clks(1);
        cs_n = 0; rd_n = 0; idle_clks(6); v = extbus_d; cs_n = 1; rd_n = 1; idle_clks(8);
    end endtask

    integer errs = 0, k, i, j;
    reg [7:0] v, st;
    reg [15:0] row;
    // read a register, print it (the log of the two runs must be equal) and check it
    task expect8(input [255:0] what, input [7:0] got, input [7:0] want);
    begin
        $display("R %0s = %02x", what, got);
        if (got !== want) begin $display("FAIL %0s: %02x, expected %02x", what, got, want); errs = errs + 1; end
    end endtask
    task show8(input [255:0] what, input [7:0] got);
    begin
        $display("R %0s = %02x", what, got);
        if (^got === 1'bx) begin $display("FAIL %0s: X or Z", what); errs = errs + 1; end
    end endtask
    task cmd(input [7:0] b); begin bwr(5'h0D, b); end endtask
    task cmd16(input [15:0] w); begin bwr(5'h0D, w[7:0]); bwr(5'h0D, w[15:8]); end endtask
    task rect(input [15:0] t, input [15:0] l, input [15:0] b, input [15:0] r); begin cmd16(t); cmd16(l); cmd16(b); cmd16(r); end endtask
    task getpix(input [15:0] h, input [15:0] vv); begin cmd(8'h1F); cmd16(h); cmd16(vv); end endtask
    task wait_idle;
        integer t;
        begin
            brd(5'h0E, st); t = 0;
            while (st[7] !== 1'b0 && t < 6000) begin brd(5'h0E, st); t = t + 1; end
            if (st[7] !== 1'b0) begin $display("FAIL: BUSY stays high"); errs = errs + 1; end
        end
    endtask
    // an answer pixel, checked
    task pix(input [255:0] what, input [7:0] want);
    begin brd(5'h0D, v); expect8(what, v, want); end endtask

    initial begin
        // ---- the power-on: the engine paints the desktop (BUSY), then the VGA output is on ----
        idle_clks(300);
        brd(5'h0E, st);
        if (st[7] !== 1'b1) begin $display("FAIL: BUSY is %b right after the reset", st[7]); errs = errs + 1; end
        wait_idle;
        bwr(5'h05, 8'h00); brd(5'h09, v); expect8("DC_VIDEO after the desktop", v, 8'h01);
        // discovery: DCSEL 63 / 62 / 61
        bwr(5'h05, 8'h7E); brd(5'h09, v); expect8("DCSEL63 09", v, "V"); brd(5'h0A, v); expect8("DCSEL63 0A", v, 0); brd(5'h0B, v); expect8("DCSEL63 0B", v, 1);
        brd(5'h0C, v); expect8("DCSEL63 0C", v, 1);
        bwr(5'h05, 8'h7C); brd(5'h09, v); expect8("DCSEL62 09", v, "Q"); brd(5'h0A, v); expect8("DCSEL62 0A", v, "D");
        brd(5'h0B, v); expect8("DCSEL62 0B", v, "R"); brd(5'h0C, v); expect8("DCSEL62 0C", v, "W");
        bwr(5'h05, 8'h7A); brd(5'h09, v); expect8("DCSEL61 iface", v, 1); brd(5'h0A, v); expect8("DCSEL61 caps", v, 8'hFF);
        bwr(5'h05, 8'h00);
        brd(5'h0E, st); expect8("status at rest", st, 8'b0000_1000);
        brd(5'h0F, v); expect8("QD_FREE", v, 255);
        cmd(8'h7E); wait_idle; brd(5'h0D, v); expect8("SYNC", v, 8'h55);
        cmd(8'h7F); cmd(8'h9C); wait_idle; brd(5'h0D, v); expect8("ECHO", v, 8'h9C);
        // GET_VERSION: interface 1, bit 0 of the high byte: pictures (bit 7: the simulation build without the desktop)
        cmd(8'h6F); wait_idle; brd(5'h0D, v); expect8("version low", v, 8'h01); brd(5'h0D, v); expect8("version high", v, 8'h01);

        // ---- the desktop is a checkerboard: (x, y) is black when x + y is even ----
        getpix(0, 0); getpix(1, 0); getpix(0, 1); getpix(1, 1); getpix(300, 200); getpix(301, 200); getpix(639, 479); getpix(640, 100);
        wait_idle;
        pix("desktop (0,0)", 1); pix("desktop (1,0)", 0); pix("desktop (0,1)", 0); pix("desktop (1,1)", 1);
        pix("desktop (300,200)", 1); pix("desktop (301,200)", 0); pix("desktop (639,479)", 1); pix("outside the bitmap", 0);

        // ---- drawing on the screen ----
        cmd(8'h01); cmd16(16'h0000); cmd(8'h00); cmd16(16'd80); rect(0, 0, 480, 640);               // INIT_PORT: the screen
        cmd(8'h12); rect(100, 100, 132, 164);                                                        // ERASE_RECT: white
        cmd(8'h11); rect(104, 104, 112, 120);                                                        // PAINT_RECT
        cmd(8'h13); rect(108, 112, 116, 128);                                                        // INVERT_RECT (over both)
        cmd(8'h1A); rect(118, 104, 130, 152);                                                        // PAINT_OVAL
        cmd(8'h0A); cmd16(130); cmd16(102); cmd(8'h1D); cmd16(160); cmd16(128);                      // MOVE_TO, LINE_TO
        cmd(8'h29); cmd(8'h03); cmd16(140); cmd16(103); cmd16(158); cmd16(103); cmd16(149); cmd16(114);   // PAINT_POLY: a triangle
        wait_idle;
        getpix(106, 106); getpix(116, 110); getpix(124, 114); getpix(128, 124); getpix(105, 119); getpix(101, 101);
        getpix(149, 110); getpix(145, 115);
        wait_idle;
        pix("paint rect", 1); pix("paint and invert", 0); pix("invert only", 1); pix("oval centre", 1);
        pix("oval corner", 0); pix("erased", 0); pix("triangle", 1); pix("on the line", 1);
        // a grid over the drawing: 16 x 8 pixels, a row of bits per line of the log
        for (j = 0; j < 8; j = j + 1) begin
            for (i = 0; i < 16; i = i + 1) getpix(100 + 4 * i, 100 + 4 * j);
            wait_idle;
            row = 0;
            for (i = 0; i < 16; i = i + 1) begin brd(5'h0D, v); row[i] = v[0]; end
            $display("R grid row %0d = %04x", j, row);
            if (^row === 1'bx) begin $display("FAIL grid row %0d: X", j); errs = errs + 1; end
        end

        // ---- pictures: REC_BEGIN / REC_END write the commands to the VRAM, EXEC_LIST runs them again ----
        cmd(8'h01); cmd16(16'h0000); cmd(8'h01); cmd16(16'h0004); rect(0, 0, 32, 32);               // INIT_PORT $10000, 4 bytes a row, 32 x 32
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h70); cmd16(16'hFC00); cmd(8'h01); cmd16(16'd1024);                                    // REC_BEGIN $1FC00, room for 1024 bytes
        cmd(8'h11); rect(2, 2, 6, 6);
        cmd(8'h13); rect(10, 10, 14, 20);
        getpix(3, 3);
        cmd(8'h71);                                                                                  // REC_END -> 23
        wait_idle;
        brd(5'h10, v); expect8("RCOUNT after the record", v, 3);
        pix("pixel while recording", 1);
        brd(5'h0D, v); expect8("REC_END length low", v, 23); brd(5'h0D, v); expect8("REC_END length high", v, 0);
        cmd(8'h12); rect(0, 0, 32, 32); getpix(3, 3); getpix(12, 12); wait_idle;
        pix("pixel (3,3) after the wipe", 0); pix("pixel (12,12) after the wipe", 0);
        cmd(8'h72); cmd16(16'hFC00); cmd(8'h01); cmd16(23);                                          // EXEC_LIST
        getpix(3, 3); getpix(12, 12); getpix(30, 30); wait_idle;
        brd(5'h10, v); expect8("RCOUNT after EXEC_LIST", v, 4);
        pix("pixel read by the list", 1); pix("pixel (3,3) from the list", 1); pix("pixel (12,12) from the list", 1); pix("pixel (30,30) untouched", 0);
        // a record that does not fit: REC_END answers 0
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h70); cmd16(16'hFE00); cmd(8'h01); cmd16(16'd10);
        cmd(8'h11); rect(2, 2, 6, 6);
        cmd(8'h13); rect(10, 10, 14, 20);
        getpix(3, 3);
        cmd(8'h71); wait_idle;
        brd(5'h10, v); expect8("RCOUNT after the overflow", v, 3);
        pix("overflow: pixel still drawn", 1);
        brd(5'h0D, v); expect8("overflow: REC_END answers 0", v, 0); brd(5'h0D, v); expect8("overflow: high byte", v, 0);
        cmd(8'h70); cmd16(16'hFE00); cmd(8'h01); cmd16(16'd10);                                      // a record that fits
        cmd(8'h11); rect(2, 2, 6, 6); cmd(8'h71); wait_idle;
        brd(5'h0D, v); expect8("record of 9 in room for 10", v, 9); brd(5'h0D, v); expect8("high byte", v, 0);
        cmd(8'h72); cmd16(16'hFE00); cmd(8'h01); cmd16(0); wait_idle;                                // EXEC_LIST of 0 bytes
        // a list that jumps to another list
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h70); cmd16(16'hFD00); cmd(8'h01); cmd16(16'd256);
        cmd(8'h72); cmd16(16'hFC00); cmd(8'h01); cmd16(23);
        cmd(8'h71); wait_idle;
        pix("nested: pixel of the 1st list", 1);
        brd(5'h0D, v); expect8("nested: length low", v, 6); brd(5'h0D, v); expect8("nested: length high", v, 0);
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h72); cmd16(16'hFD00); cmd(8'h01); cmd16(6);
        getpix(3, 3); getpix(12, 12); wait_idle;
        pix("jump: the pixel the list reads", 1); pix("jump: pixel (3,3)", 1); pix("jump: pixel (12,12)", 1);

        // ---- interrupt: the IRQ command and the end of the queue ----
        bwr(5'h07, 8'h08); brd(5'h07, v); expect8("ISR bit 3 clean", v & 8'h08, 0);
        bwr(5'h06, 8'h08);
        cmd(8'h6E); wait_idle; idle_clks(20);
        brd(5'h07, v); expect8("ISR bit 3 after IRQ", v & 8'h08, 8'h08);
        $display("R irq_n = %b", irq_n);
        if (irq_n !== 1'b0) begin $display("FAIL irq_n"); errs = errs + 1; end
        bwr(5'h07, 8'h08); brd(5'h07, v); expect8("ISR bit 3 cleared", v & 8'h08, 0);
        bwr(5'h06, 8'h00);

        // ---- the cursor (image and mask drawn by the engine into the VRAM), the colours, the picture ----
        cmd(8'h01); cmd16(16'hF040); cmd(8'h01); cmd16(16'd2); rect(0, 0, 32, 16);                   // INIT_PORT at $1F040, 2 bytes a row: 16 rows of image, 16 of mask
        cmd(8'h11); rect(0, 0, 32, 16);                                                              // all ones: an opaque block of col1
        cmd(8'h69); cmd(8'h40); cmd(8'hF0); cmd(8'h01);                                              // CURSOR_SHAPE $1F040
        cmd(8'h6B); cmd(8'h23); cmd(8'h01); cmd(8'hED); cmd(8'h0F); wait_idle;                       // VIDEO_COLORS $0123 $0FED
        colors_set = 1;
        // CURSOR_POS: a few lines below the video.  vline is read at the same phase of the line in every run (100 clocks after
        // an hsync): the commands before take a clock or two more or less in the netlist, and read just at the hsync it could
        // be one line off, the cursor one line up or down, and the checksum of the pins would differ for nothing.
        @(negedge vga_hsync); idle_clks(100);
        cmd(8'h68); cmd16(100); cmd16(vline + 6);
        cmd(8'h6A); cmd(8'h01); wait_idle;
        brd(5'h15, v); expect8("CUR_CTRL", v, 8'h01);
        brd(5'h16, v); expect8("CUR_X_L", v, 100);
        repeat (30) @(negedge vga_hsync);                                                            // the cursor lines go by
        brd(5'h0E, st); show8("status at the end", st);
        $display("VIDEO checksum %08x, X clocks %0d, colour 0 %0d, colour 1 %0d, longest run of colour 1 %0d", ck, xclk, n_c0, n_c1, maxrun);
        if (xclk != 0) begin $display("FAIL: %0d clocks with an X on the VGA pins", xclk); errs = errs + 1; end
        if (maxrun < 16) begin $display("FAIL: the opaque cursor (a run of 16 pixels of colour 1) is not on the screen"); errs = errs + 1; end
        if (n_c0 == 0 || n_c1 == 0) begin $display("FAIL: the colours are not on the screen"); errs = errs + 1; end
        if (errs == 0) $display("PASS qd_gl: desktop, discovery, drawing, pictures, interrupt, cursor and colours through the bus pins");
        else $display("FAIL qd_gl: %0d errors", errs);
        $finish;
    end

    // a run that never ends
    initial begin #1_000_000_000; $display("FAIL qd_gl: timeout"); $finish; end
endmodule
