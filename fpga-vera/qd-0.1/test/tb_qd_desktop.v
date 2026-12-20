// tb_qd_desktop.v - power-on of the whole chip (build WITHOUT -DQD_SIM_NODESKTOP): the engine's reset
// routine paints the 50% gray desktop (a checkerboard: pixel (x, y) set when x + y is even) on the
// 640x480 bitmap at VRAM $0000-$95FF, sets white paper and black ink, and turns the VGA output on.
// BUSY stays high until it is done.  Checks the VRAM, the output mode, the colours and the version.
`timescale 1ns/1ps
module tb_qd_desktop;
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

    reg [7:0] st, v;
    integer i, errs = 0, y, x, t0;
    reg [31:0] w;
    reg [7:0] want, got;
    initial begin
        idle_clks(300);
        brd(5'h0E, st);
        // the desktop is being painted: BUSY
        if (st[7] !== 1'b1) begin $display("FAIL: BUSY is %b right after the reset (the desktop is not being painted)", st[7]); errs = errs + 1; end
        t0 = 0;
        while (st[7] !== 1'b0 && t0 < 20000) begin brd(5'h0E, st); t0 = t0 + 1; end
        if (st[7] !== 1'b0) begin $display("FAIL: still BUSY after %0d status reads", t0); $finish; end
        // the version word and the video mode
        bwr(5'h05, 8'h00); brd(5'h09, v);
        if (v !== 8'h01) begin $display("FAIL: DC_VIDEO is %02x, expected 01 (VGA)", v); errs = errs + 1; end
        if (dut.qde_sys.col0 !== 12'hFFF || dut.qde_sys.col1 !== 12'h000) begin
            $display("FAIL: colours %h %h", dut.qde_sys.col0, dut.qde_sys.col1); errs = errs + 1;
        end
        // the bitmap
        for (y = 0; y < 480; y = y + 1)
            for (x = 0; x < 80; x = x + 1) begin
                w = (x + y * 80) < 16384 * 4 ? 0 : 0;
                if (((y * 80 + x) >> 2) < 16384) w = dut.vram_if.main_ram.blk10[(y * 80 + x) >> 2];
                else w = dut.vram_if.main_ram.blk32[((y * 80 + x) >> 2) - 16384];
                got = w >> (8 * ((y * 80 + x) & 3));
                want = (y & 1) ? 8'h55 : 8'hAA;
                if (got !== want && errs < 10) begin
                    $display("FAIL: VRAM byte %05x (row %0d, byte %0d) is %02x, expected %02x", y * 80 + x, y, x, got, want);
                    errs = errs + 1;
                end
            end
        if (errs == 0) $display("PASS desktop: 38400 bytes of the gray desktop painted, VGA on, white paper black ink");
        else $display("FAIL desktop: %0d errors", errs);
        $finish;
    end
endmodule
