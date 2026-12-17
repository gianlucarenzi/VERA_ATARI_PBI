// Smoke test of the whole top module, driven only through the CPU bus pins
// (5 address lines, 8 data lines, /CS /RD /WR) like the Atari does:
//   - identity bytes, register read-back
//   - VRAM write / read back through DATA0 and DATA1, both with auto-increment
//   - vertical blank interrupt (IEN / ISR / extbus_irq_n)
//   - a 640x480 1 bpp bitmap on layer 0 shown on the VGA pins
//   - the power-on desktop: BUSY while it is painted, then 50% gray (checkerboard) in VRAM
//     and on the VGA pins with no CPU access to the video registers
// Bus cycles are spaced like back-to-back STA/LDA instructions at 1.79 MHz
// (>= 4 CPU cycles = 2.2 us), the fastest the Atari can access the card.
`timescale 1ns/1ps
module tb_top_smoke;
    reg clk25 = 0;
    always #20 clk25 = !clk25;

    reg        cs_n = 1, rd_n = 1, wr_n = 1;
    reg  [4:0] a = 0;
    reg  [7:0] dout = 0;
    reg        drive = 0;
    wire [7:0] d = drive ? dout : 8'bz;
    wire       irq_n;
    wire [3:0] vga_r, vga_g, vga_b;
    wire       vga_hsync, vga_vsync;
    wire       spi_sck, spi_mosi, spi_ssel_n_sd, audio_lrck, audio_bck, audio_data;

    top dut(.clk25(clk25),
        .extbus_cs_n(cs_n), .extbus_rd_n(rd_n), .extbus_wr_n(wr_n), .extbus_a(a), .extbus_d(d), .extbus_irq_n(irq_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hsync(vga_hsync), .vga_vsync(vga_vsync),
        .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(1'b1), .spi_ssel_n_sd(spi_ssel_n_sd),
        .audio_lrck(audio_lrck), .audio_bck(audio_bck), .audio_data(audio_data));

    integer errors = 0;
    reg [7:0] got, beyond;

    task bus_write(input [4:0] addr, input [7:0] data);
        begin
            a = addr; dout = data; drive = 1; cs_n = 0; wr_n = 1;
            #50 wr_n = 0;
            #280 wr_n = 1;
            #10 cs_n = 1; drive = 0;
            #2300;
        end
    endtask

    task bus_read(input [4:0] addr);
        begin
            a = addr; drive = 0; cs_n = 0; wr_n = 1; rd_n = 1;
            #50 rd_n = 0;
            #250 got = d;
            #30 rd_n = 1;
            #10 cs_n = 1;
            #2300;
        end
    endtask

    task expect8(input [255:0] what, input [7:0] want);
        begin
            if (got !== want) begin
                errors = errors + 1;
                $display("FAIL %0s: got %02x, wanted %02x", what, got, want);
            end
        end
    endtask

    // only the bits in mask are compared
    task expect_bits(input [255:0] what, input [7:0] mask, input [7:0] want);
        begin
            if ((got & mask) !== want) begin
                errors = errors + 1;
                $display("FAIL %0s: got %02x, wanted %02x under mask %02x", what, got, want, mask);
            end
        end
    endtask

    integer i;
    task list_entry(input [7:0] b0, input [7:0] b1);
        begin
            bus_write(5'h03, b0); bus_write(5'h03, b1); bus_write(5'h03, 8'h00); bus_write(5'h03, 8'h00);
        end
    endtask

    // ---- VGA capture: pixel (line L, x) is 33*800 + L*800 + x clocks after the vsync pulse ends
    integer vsyncs = 0, cyc = 0, hs_frame = 0, hs_frame_done = 0;
    reg armed = 0, cfg_done = 0, prev_vs = 1;
    reg [639:0] line_px [0:2];
    integer rel, ln, px, hs_edges = 0;
    reg prev_hs = 1;
    initial begin line_px[0] = 0; line_px[1] = 0; line_px[2] = 0; end
    always @(negedge clk25) begin
        // vsync edges count only once everything is configured (no edge of the reset phase)
        if (cfg_done && vga_vsync === 1'b1 && prev_vs === 1'b0) begin
            vsyncs = vsyncs + 1;
            if (vsyncs == 1) begin armed = 1; cyc = 0; hs_frame = 0; end
            if (vsyncs == 2) hs_frame_done = 1;
        end
        prev_vs = vga_vsync;
        if (vga_hsync === 1'b0 && prev_hs === 1'b1) begin
            hs_edges = hs_edges + 1;
            if (armed && !hs_frame_done) hs_frame = hs_frame + 1;
        end
        prev_hs = vga_hsync;
        if (armed) begin
            rel = cyc - 33 * 800;
            if (rel >= 0 && rel < 3 * 800) begin
                ln = rel / 800; px = rel % 800;
                if (px < 640) line_px[ln][px] = vga_r[3];
            end
            cyc = cyc + 1;
        end
    end

    reg [639:0] want0, want1, want2;
    integer t;

    // two lines of the VGA picture of the next frame (same timing as the capture above)
    reg [639:0] g0, g1;
    reg         gpv;
    integer     gc, grel, gln, gpx;
    task grab_lines;
        begin
            g0 = 0; g1 = 0;
            gpv = vga_vsync;
            gc = -1;
            while (gc < 0) begin
                @(negedge clk25);
                if (gpv === 1'b0 && vga_vsync === 1'b1) gc = 0;
                gpv = vga_vsync;
            end
            while (gc < 33 * 800 + 2 * 800) begin
                grel = gc - 33 * 800;
                if (grel >= 0) begin
                    gln = grel / 800; gpx = grel % 800;
                    if (gpx < 640) begin
                        if (gln == 0) g0[gpx] = vga_r[3]; else g1[gpx] = vga_r[3];
                    end
                end
                @(negedge clk25); gc = gc + 1;
            end
        end
    endtask

    initial begin
        #20000;   // power-on reset (128 clocks) long done

        // ---- power-on desktop: the blitter is busy painting it (about 2.4 ms), video still off
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h96); bus_write(5'h02, 8'h10);   // ADDR0 = $9600, increment 1
        bus_read(5'h03); beyond = got;     // the first byte after the bitmap: the desktop must not touch it
        bus_read(5'h1D); expect_bits("BUSY while the desktop is painted", 8'h80, 8'h80);
        bus_read(5'h09); expect8("DC_VIDEO before the desktop is done", 8'h00);

        // ---- identity: DCSEL = 63
        bus_write(5'h05, 8'h7E);
        bus_read(5'h09); expect8("ID[0] 'V'", 8'h56);
        bus_read(5'h0A); expect8("ID major", 8'h00);
        bus_read(5'h0B); expect8("ID minor", 8'h01);
        bus_read(5'h0C); expect8("ID build", 8'h02);
        // DCSEL 62: bitstream family 'BLIT' (a stock VERA reads 'V',major,minor,build here)
        bus_write(5'h05, 8'h7C);
        bus_read(5'h09); expect8("FAMILY[0] 'B'", 8'h42);
        bus_read(5'h0A); expect8("FAMILY[1] 'L'", 8'h4C);
        bus_read(5'h0B); expect8("FAMILY[2] 'I'", 8'h49);
        bus_read(5'h0C); expect8("FAMILY[3] 'T'", 8'h54);
        // DCSEL 61: blitter interface version, capabilities, number of registers
        bus_write(5'h05, 8'h7A);
        bus_read(5'h09); expect8("BLT iface", 8'h01);
        bus_read(5'h0A); expect8("BLT caps", 8'h7F);
        bus_read(5'h0B); expect8("BLT nregs", 8'd23);
        bus_read(5'h0C); expect8("BLT reserved", 8'h00);
        bus_write(5'h05, 8'h00);

        // ---- power-on desktop done: BUSY clears, layer 0 and VGA are on, the bitmap is a checkerboard
        t = 0; got = 8'h80;
        while (got[7] && t < 3000) begin bus_read(5'h1D); t = t + 1; end
        if (got[7]) begin errors = errors + 1; $display("FAIL: the power-on desktop is not done after 8 ms"); end
        bus_read(5'h09); expect8("DC_VIDEO after the desktop (layer 0, VGA)", 8'h11);
        bus_read(5'h0D); expect8("L0_CONFIG at power-on (1 bpp bitmap)", 8'h04);
        bus_read(5'h0F); expect8("L0_TILEBASE at power-on (640 wide, VRAM 0)", 8'h01);
        bus_read(5'h07); expect_bits("no blit-done interrupt for the desktop", 8'h08, 8'h00);
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h00); bus_write(5'h02, 8'h10);   // ADDR0 = 0, increment 1
        bus_read(5'h03); expect8("desktop row 0 byte 0", 8'hAA);
        bus_write(5'h00, 8'h4F);                                                      // ADDR0 = 79
        bus_read(5'h03); expect8("desktop row 0 byte 79", 8'hAA);
        bus_read(5'h03); expect8("desktop row 1 byte 0", 8'h55);
        bus_write(5'h00, 8'hA0);                                                      // ADDR0 = 160
        bus_read(5'h03); expect8("desktop row 2 byte 0", 8'hAA);
        bus_write(5'h00, 8'hFE); bus_write(5'h01, 8'h95);                             // ADDR0 = $95FE
        bus_read(5'h03); expect8("desktop row 479 byte 78", 8'h55);
        bus_read(5'h03); expect8("desktop row 479 byte 79", 8'h55);
        bus_read(5'h03); expect8("VRAM after the desktop untouched", beyond);
        grab_lines;
        for (i = 0; i < 640; i = i + 1) begin
            want0[i] = (i % 2 == 0);          // row 0: $AA
            want1[i] = (i % 2 == 1);          // row 1: $55
        end
        if (g0 !== want0) begin errors = errors + 1; $display("FAIL: desktop VGA line 0 differs: %h", g0); end
        if (g1 !== want1) begin errors = errors + 1; $display("FAIL: desktop VGA line 1 differs: %h", g1); end

        // ---- blitter through the bus window $1B-$1D: fill 20x2 pixels at $2000, bit offset 3
        bus_write(5'h1B, 8'h00);                                          // index 0, auto-increment
        bus_write(5'h1C, 8'h00); bus_write(5'h1C, 8'h20); bus_write(5'h1C, 8'h00); bus_write(5'h1C, 8'h03);  // DST = $2000, DBIT = 3
        bus_write(5'h1C, 8'h00); bus_write(5'h1C, 8'h00); bus_write(5'h1C, 8'h00); bus_write(5'h1C, 8'h00);  // SRC, SBIT
        bus_write(5'h1C, 8'h50); bus_write(5'h1C, 8'h00);                 // DPITCH = 80
        bus_write(5'h1C, 8'h50); bus_write(5'h1C, 8'h00);                 // SPITCH = 80
        bus_write(5'h1C, 8'd19); bus_write(5'h1C, 8'h00);                 // WM1 = 19 (20 pixels)
        bus_write(5'h1C, 8'd1);  bus_write(5'h1C, 8'h00);                 // HM1 = 1 (2 rows)
        bus_write(5'h1C, 8'h0C);                                          // ROP = copy
        bus_write(5'h1C, 8'h00);                                          // MODE = constant byte
        bus_write(5'h1C, 8'hFF);                                          // K = $FF
        bus_write(5'h06, 8'h08);                                          // IEN: blit done
        bus_write(5'h1D, 8'h01);                                          // GO
        t = 0; got = 8'h80;
        while (got[7] && t < 100) begin bus_read(5'h1D); t = t + 1; end
        if (got[7]) begin errors = errors + 1; $display("FAIL: blitter still BUSY"); end
        if (irq_n) begin errors = errors + 1; $display("FAIL: no blit-done interrupt"); end
        bus_read(5'h07); expect_bits("ISR blit done", 8'h08, 8'h08);
        bus_write(5'h07, 8'h08);
        #1000;
        if (!irq_n) begin errors = errors + 1; $display("FAIL: IRQ not released after clearing ISR bit 3"); end
        bus_write(5'h06, 8'h00);
        bus_write(5'h1B, 8'h03); bus_read(5'h1C); expect8("BLT DBIT read back", 8'h03);
        bus_read(5'h1C); expect8("BLT SRC[7:0] (auto-increment on read)", 8'h00);
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h20); bus_write(5'h02, 8'h10);   // ADDR0 = $2000, increment 1
        // the area holds the desktop (row 102 = $AA, row 103 = $55): the fill covers bits 4..0 of
        // byte 0, bytes 1, and bits 7..1 of byte 2; the other pixels keep the desktop
        bus_read(5'h03); expect8("blit row 0 byte 0", 8'hBF);
        bus_read(5'h03); expect8("blit row 0 byte 1", 8'hFF);
        bus_read(5'h03); expect8("blit row 0 byte 2", 8'hFE);
        bus_read(5'h03); expect8("blit row 0 byte 3 untouched", 8'hAA);
        bus_write(5'h00, 8'h50); bus_write(5'h01, 8'h20);                            // ADDR0 = $2050
        bus_read(5'h03); expect8("blit row 1 byte 0", 8'h5F);
        bus_read(5'h03); expect8("blit row 1 byte 1", 8'hFF);
        bus_read(5'h03); expect8("blit row 1 byte 2", 8'hFF);
        bus_read(5'h03); expect8("blit row 1 byte 3 untouched", 8'h55);

        // ---- a command list with an oblique line, through the whole bus path: the list is at
        // $9800 (entries of 4 bytes: flags | register index, data, 2 reserved); DST = the list
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h98); bus_write(5'h02, 8'h10);   // ADDR0 = $9800, increment 1
        list_entry(8'h03, 8'h00);                                         // DBIT = 0
        list_entry(8'h0C, 8'h00); list_entry(8'h0D, 8'h00);               // WM1 = 0 (a line is 1 pixel wide)
        list_entry(8'h00, 8'h00); list_entry(8'h01, 8'h40); list_entry(8'h02, 8'h00);   // DST = $4000
        list_entry(8'h08, 8'h50); list_entry(8'h09, 8'h00);               // DPITCH = 80
        list_entry(8'h0E, 8'h07); list_entry(8'h0F, 8'h00);               // HM1 = L = 7
        list_entry(8'h0A, 8'h07); list_entry(8'h0B, 8'h00);               // SPITCH = M = 7: 45 degrees
        list_entry(8'h10, 8'h00);                                         // ROP = clear
        list_entry(8'hC0 | 8'h11, 8'h08);                                 // MODE = LINE, then GO and END
        bus_write(5'h1B, 8'h00);
        bus_write(5'h1C, 8'h00); bus_write(5'h1C, 8'h98); bus_write(5'h1C, 8'h00);    // DST = $9800
        bus_write(5'h06, 8'h08);                                          // IEN: blit done
        bus_write(5'h1D, 8'h04);                                          // LISTGO
        t = 0; got = 8'h80;
        while (got[7] && t < 3000) begin bus_read(5'h1D); t = t + 1; end
        if (got[7]) begin errors = errors + 1; $display("FAIL: list still BUSY"); end
        if (irq_n) begin errors = errors + 1; $display("FAIL: no blit-done interrupt after the list"); end
        bus_read(5'h07); expect_bits("ISR blit done (list)", 8'h08, 8'h08);
        bus_write(5'h07, 8'h08);
        bus_write(5'h06, 8'h00);
        // the diagonal clears one pixel per row of the desktop ($AA on even rows, $55 on odd rows)
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h40); bus_write(5'h02, 8'hC0);   // ADDR0 = $4000, increment 80
        bus_read(5'h03); expect8("line row 0", 8'h2A);
        bus_read(5'h03); expect8("line row 1", 8'h15);
        bus_read(5'h03); expect8("line row 2", 8'h8A);
        bus_read(5'h03); expect8("line row 3", 8'h45);
        bus_read(5'h03); expect8("line row 4", 8'hA2);
        bus_read(5'h03); expect8("line row 5", 8'h51);
        bus_read(5'h03); expect8("line row 6", 8'hA8);
        bus_read(5'h03); expect8("line row 7", 8'h54);
        bus_read(5'h03); expect8("line stops after 8 pixels", 8'hAA);

        // ---- layer 0 registers read back
        bus_write(5'h0D, 8'h04); bus_read(5'h0D); expect8("L0_CONFIG", 8'h04);
        bus_write(5'h0F, 8'h01); bus_read(5'h0F); expect8("L0_TILEBASE", 8'h01);
        bus_write(5'h10, 8'h5A); bus_read(5'h10); expect8("L0_HSCROLL_L", 8'h5A);
        bus_write(5'h10, 8'h00);

        // ---- VRAM: line 0 = 0xAA x 80, line 1 = 0xFF x 80, line 2 = 0xF0 x 80
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h00); bus_write(5'h02, 8'h10);   // ADDR0 = 0, increment 1
        for (i = 0; i < 80; i = i + 1) bus_write(5'h03, 8'hAA);
        for (i = 0; i < 80; i = i + 1) bus_write(5'h03, 8'hFF);
        for (i = 0; i < 80; i = i + 1) bus_write(5'h03, 8'hF0);

        // ---- read back through DATA0 (ADDR0) and DATA1 (ADDR1), auto-increment
        bus_write(5'h00, 8'h00); bus_write(5'h01, 8'h00); bus_write(5'h02, 8'h10);
        bus_read(5'h03); expect8("DATA0[0]", 8'hAA);
        bus_read(5'h03); expect8("DATA0[1]", 8'hAA);
        bus_write(5'h05, 8'h01);                                                   // ADDRSEL = 1
        bus_write(5'h00, 8'h50); bus_write(5'h01, 8'h00); bus_write(5'h02, 8'h10); // ADDR1 = 80, increment 1
        bus_read(5'h04); expect8("DATA1[80]", 8'hFF);
        bus_read(5'h04); expect8("DATA1[81]", 8'hFF);
        bus_write(5'h00, 8'hA0); bus_write(5'h01, 8'h00);                          // ADDR1 = 160
        bus_read(5'h04); expect8("DATA1[160]", 8'hF0);
        bus_write(5'h05, 8'h00);
        bus_read(5'h03); expect8("DATA0[2] after DATA1 accesses", 8'hAA);

        // ---- video on: layer 0, VGA; vertical blank interrupt
        bus_write(5'h09, 8'h11);
        cfg_done = 1;
        bus_read(5'h09); expect8("DC_VIDEO", 8'h11);
        bus_write(5'h06, 8'h01);
        t = 0;
        while (irq_n && t < 30000) begin #1000; t = t + 1; end
        if (irq_n) begin errors = errors + 1; $display("FAIL: no VSYNC interrupt in 30 ms"); end
        // the LINE status bit (1) also sets at every frame, enabled or not, as in 48.0.1
        bus_read(5'h07); expect_bits("ISR VSYNC", 8'hF9, 8'h01);
        bus_write(5'h07, 8'h03);
        #1000;
        if (!irq_n) begin errors = errors + 1; $display("FAIL: IRQ not released after clearing ISR"); end
        bus_read(5'h07); expect_bits("ISR cleared", 8'hFF, 8'h00);

        // ---- wait for the captured frame
        wait (hs_frame_done);

        for (i = 0; i < 640; i = i + 1) begin
            want0[i] = (i % 2 == 0);          // 0xAA: 1,0,1,0...
            want1[i] = 1'b1;                  // 0xFF
            want2[i] = ((i % 8) < 4);         // 0xF0: 1,1,1,1,0,0,0,0
        end
        if (line_px[0] !== want0) begin errors = errors + 1; $display("FAIL: VGA line 0 (0xAA pattern) differs: %h", line_px[0]); end
        if (line_px[1] !== want1) begin errors = errors + 1; $display("FAIL: VGA line 1 (0xFF) differs: %h", line_px[1]); end
        if (line_px[2] !== want2) begin errors = errors + 1; $display("FAIL: VGA line 2 (0xF0 pattern) differs: %h", line_px[2]); end
        if (hs_frame != 525) begin errors = errors + 1; $display("FAIL: %0d hsync pulses in a frame, wanted 525", hs_frame); end

        if (errors == 0) $display("PASS top smoke: identity, registers, power-on desktop, blitter window and IRQ, VRAM, VSYNC IRQ, 640x480 1bpp on VGA (525 lines per frame)");
        else             $display("FAIL top smoke: %0d errors", errors);
        $finish;
    end

    initial begin
        #200000000;
        $display("FAIL top smoke: timeout");
        $finish;
    end
endmodule
