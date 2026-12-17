// Sprite regression of the whole top module, driven only through the CPU bus
// pins.  One frame with six sprites (4 bpp, sizes 8x8 .. 64x64, h/v flip, two
// of them sharing lines, one with a high index so the sprite search has to go
// through the empty entries) is hashed pixel by pixel on the VGA pins.
//
// The hash must not change when the sprite search of sprite_renderer.v is
// retimed: the sprite search timing is not visible on the screen as long as
// the line budget is not exceeded.  GOLDEN is the hash of the design before
// any retiming (the sprite code is the one of 48.0.1).
`timescale 1ns/1ps
module tb_sprites;
    parameter [31:0] GOLDEN = 32'h0;     // 0 = only print the hash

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

    task bus_write(input [4:0] addr, input [7:0] data);
        begin
            a = addr; dout = data; drive = 1; cs_n = 0; wr_n = 1;
            #50 wr_n = 0;
            #280 wr_n = 1;
            #10 cs_n = 1; drive = 0;
            #2300;
        end
    endtask

    reg [7:0] got;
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

    // ADDR0 = addr, increment 1
    task set_addr0(input [16:0] addr);
        begin
            bus_write(5'h00, addr[7:0]);
            bus_write(5'h01, addr[15:8]);
            bus_write(5'h02, {4'h1, 3'b000, addr[16]});
        end
    endtask

    // one sprite attribute entry (8 bytes) at $1FC00 + 8 * idx
    task sprite(input integer idx, input [16:0] gfx, input [9:0] x, input [9:0] y,
                input hflip, input vflip, input [1:0] w, input [1:0] h, input [3:0] poff);
        begin
            set_addr0(17'h1FC00 + 8 * idx);
            bus_write(5'h03, gfx[12:5]);
            bus_write(5'h03, {4'h0, gfx[16:13]});
            bus_write(5'h03, x[7:0]);
            bus_write(5'h03, {6'h0, x[9:8]});
            bus_write(5'h03, y[7:0]);
            bus_write(5'h03, {6'h0, y[9:8]});
            bus_write(5'h03, {4'h0, 2'd3, vflip, hflip});       // z = 3 (in front of everything)
            bus_write(5'h03, {h, w, poff});
        end
    endtask

    // ---- VGA hash of the first complete frame after the configuration
    integer cyc = 0, rel, px, vsyncs = 0, lit = 0, xpix = 0, first_x = -1;
    reg armed = 0, cfg_done = 0, frame_done = 0, prev_vs = 1;
    reg [31:0] hash = 32'h811C9DC5;
    always @(negedge clk25) begin
        if (cfg_done && vga_vsync === 1'b1 && prev_vs === 1'b0) begin
            vsyncs = vsyncs + 1;
            if (vsyncs == 1) begin armed = 1; cyc = 0; end
            if (vsyncs == 2) frame_done = 1;
        end
        prev_vs = vga_vsync;
        if (armed && !frame_done) begin
            rel = cyc - 33 * 800;
            if (rel >= 0 && rel < 480 * 800) begin
                px = rel % 800;
                if (px < 640) begin
                    if ((^{vga_r, vga_g, vga_b}) === 1'bx) begin
                        xpix = xpix + 1;
                        if (first_x < 0) first_x = rel;
                    end else begin
                        hash = (hash ^ {20'h0, vga_r, vga_g, vga_b}) * 32'h01000193;
                        if ({vga_r, vga_g, vga_b} !== 12'h000) lit = lit + 1;
                    end
                end
            end
            cyc = cyc + 1;
        end
    end

    integer i;
    integer tb;
    initial begin
        #20000;

        // the power-on desktop is painted into VRAM $0000-$95FF by the blitter (BUSY of $1D):
        // the CPU waits for it before it puts sprite graphics there
        got = 8'h80; tb = 0;
        while (got[7] && tb < 3000) begin bus_read(5'h1D); tb = tb + 1; end
        if (got[7]) $display("FAIL sprites: the power-on desktop is never done");

        // sprite graphics: 2 KB of a varied 4 bpp pattern at $2000 (no empty nibbles only)
        set_addr0(17'h02000);
        for (i = 0; i < 2048; i = i + 1) bus_write(5'h03, (i * 37 + (i >> 3) * 11 + 8'h1B) & 8'hFF);

        //      idx  gfx      x    y    hf vf w h  pal
        sprite(  0, 17'h2000,  10,  20, 0, 0, 0, 0, 0);    //  8x8
        sprite(  1, 17'h2040, 100,  21, 1, 1, 1, 1, 0);    // 16x16 flipped, shares lines with 0
        sprite(  2, 17'h2100, 200, 100, 1, 0, 2, 2, 0);    // 32x32 h-flip
        sprite(  3, 17'h2000, 300, 400, 0, 1, 3, 3, 0);    // 64x64 v-flip (2 KB of graphics), near the bottom
        sprite(  4, 17'h2000, 400, 100, 0, 0, 0, 1, 0);    //  8x16, same lines as 2
        sprite(100, 17'h2300, 500, 300, 0, 0, 2, 1, 0);    // 32x16, high index

        // (palette offset 0 everywhere: the simulation model of the palette RAM only defines entries 0..15)
        // sprites on, layers off, VGA
        bus_write(5'h09, 8'h41);
        cfg_done = 1;

        wait (frame_done);

        $display("sprite frame: hash %h, %0d lit pixels", hash, lit);
        if (xpix != 0) $display("FAIL sprites: %0d pixels with X, first at line %0d x %0d", xpix, first_x / 800, first_x % 800);
        else if (lit < 1000) $display("FAIL sprites: only %0d lit pixels, the sprites are not on screen", lit);
        else if (GOLDEN == 32'h0) $display("PASS sprites (hash printed only)");
        else if (hash === GOLDEN) $display("PASS sprites: frame identical to the reference");
        else $display("FAIL sprites: hash %h, wanted %h", hash, GOLDEN);
        $finish;
    end

    initial begin
        #200000000;
        $display("FAIL sprites: timeout");
        $finish;
    end
endmodule
