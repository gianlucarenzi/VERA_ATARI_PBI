// Differential test of layer_renderer: the version with the registered map entry (src/) against the
// previous one (layer_renderer_ref, from git).  Random configuration (all depths, tile sizes,
// bitmap/tile, flips, scroll, map sizes), the same RAM model with random ack latency for both.
// Compares every pixel written to the line buffer (index and data) and reports the
// clocks needed to render one 640 pixel line (the line time is 800 clocks).
`timescale 1ns/1ps
module tb_layer_diff;
    reg clk = 0, rst = 1;
    always #20 clk = ~clk;

    reg  [8:0] line_idx = 0;
    reg        start = 0;
    reg  [1:0] color_depth = 0;
    reg        bitmap_mode = 0, attr_mode = 0, tile_height = 0, tile_width = 0;
    reg  [1:0] map_height = 0, map_width = 0;
    reg  [7:0] map_baseaddr = 0, tile_baseaddr = 0;
    reg [11:0] hscroll = 0, vscroll = 0;

    // shared RAM, 32K x 32
    reg [31:0] mem [0:32767];

    wire [14:0] a_addr, b_addr;
    wire        a_stb, b_stb;
    wire  [9:0] a_idx, b_idx;
    wire  [7:0] a_dat, b_dat;
    wire        a_wen, b_wen;
    reg         a_ack = 0, b_ack = 0;
    reg  [31:0] a_rd, b_rd;

    layer_renderer     dut_new(.rst(rst), .clk(clk), .line_idx(line_idx), .line_render_start(start),
        .color_depth(color_depth), .bitmap_mode(bitmap_mode), .attr_mode(attr_mode),
        .tile_height(tile_height), .tile_width(tile_width), .map_height(map_height), .map_width(map_width),
        .map_baseaddr(map_baseaddr), .tile_baseaddr(tile_baseaddr), .hscroll(hscroll), .vscroll(vscroll),
        .bus_addr(a_addr), .bus_rddata(a_rd), .bus_strobe(a_stb), .bus_ack(a_ack),
        .linebuf_wridx(a_idx), .linebuf_wrdata(a_dat), .linebuf_wren(a_wen));
    layer_renderer_ref dut_old(.rst(rst), .clk(clk), .line_idx(line_idx), .line_render_start(start),
        .color_depth(color_depth), .bitmap_mode(bitmap_mode), .attr_mode(attr_mode),
        .tile_height(tile_height), .tile_width(tile_width), .map_height(map_height), .map_width(map_width),
        .map_baseaddr(map_baseaddr), .tile_baseaddr(tile_baseaddr), .hscroll(hscroll), .vscroll(vscroll),
        .bus_addr(b_addr), .bus_rddata(b_rd), .bus_strobe(b_stb), .bus_ack(b_ack),
        .linebuf_wridx(b_idx), .linebuf_wrdata(b_dat), .linebuf_wren(b_wen));

    // RAM model: ack LAT clocks after the strobe is seen (the strobe drops in the ack cycle,
    // like vram_if: the ack is registered, data valid in the ack cycle).  LAT in 1..MAXLAT.
    integer maxlat = 1;
    integer a_cnt = 0, b_cnt = 0;
    always @(posedge clk) begin
        a_ack <= 0;
        if (a_stb && !a_ack) begin
            if (a_cnt >= ((a_addr * 7 + line_idx) % maxlat)) begin a_ack <= 1; a_rd <= mem[a_addr]; a_cnt <= 0; end
            else a_cnt <= a_cnt + 1;
        end
        b_ack <= 0;
        if (b_stb && !b_ack) begin
            if (b_cnt >= ((b_addr * 7 + line_idx) % maxlat)) begin b_ack <= 1; b_rd <= mem[b_addr]; b_cnt <= 0; end
            else b_cnt <= b_cnt + 1;
        end
    end

    // write logs of the line being rendered
    reg  [17:0] a_log [0:2047], b_log [0:2047];
    integer na = 0, nb = 0;
    integer a_last = 0, b_last = 0, tick = 0, t0 = 0;
    always @(posedge clk) begin
        tick <= tick + 1;
        if (a_wen) begin a_log[na] <= {a_idx, a_dat}; na <= na + 1; a_last <= tick - t0; end
        if (b_wen) begin b_log[nb] <= {b_idx, b_dat}; nb <= nb + 1; b_last <= tick - t0; end
    end

    integer seed, errs = 0, lines = 0, i, nl, worst_new = 0, worst_old = 0, w_a, w_b, bad;
    integer maxlines;
    reg [31:0] r;
    task randcfg;
        begin
            r = $random(seed);  color_depth  = r[1:0];
            bitmap_mode = r[2]; attr_mode = r[3]; tile_height = r[4]; tile_width = r[5];
            map_height = r[7:6]; map_width = r[9:8];
            r = $random(seed);  map_baseaddr = r[7:0]; tile_baseaddr = r[15:8];
            hscroll = r[27:16];
            r = $random(seed);  vscroll = r[11:0];
            if (r[13]) hscroll = 0;
            if (r[14]) vscroll = 0;
        end
    endtask

    initial begin
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        if (!$value$plusargs("LINES=%d", maxlines)) maxlines = 400;
        if (!$value$plusargs("LAT=%d", maxlat)) maxlat = 1;
        for (i = 0; i < 32768; i = i + 1) begin r = $random(seed); mem[i] = r; end
        repeat (4) @(posedge clk);
        rst = 0;
        repeat (4) @(posedge clk);
        for (nl = 0; nl < maxlines; nl = nl + 1) begin
            if (nl % 8 == 0) randcfg;
            line_idx = $random(seed) % 480;
            if (line_idx > 479) line_idx = line_idx - 480;   // 0..479
            na = 0; nb = 0; a_last = 0; b_last = 0;
            @(posedge clk); start <= 1; t0 = tick + 1; @(posedge clk); start <= 0;
            // one line time (800 clocks) is the budget; wait 1600 to see overruns
            repeat (1600) @(posedge clk);
            bad = 0;
            if (na != nb) begin bad = 1; $display("FAIL line %0d: %0d pixels (new) vs %0d (old)  cfg depth=%0d bm=%0d attr=%0d th=%0d tw=%0d",
                                                   nl, na, nb, color_depth, bitmap_mode, attr_mode, tile_height, tile_width); end
            else for (i = 0; i < na; i = i + 1) if (a_log[i] !== b_log[i]) begin
                if (!bad) $display("FAIL line %0d: pixel %0d differs  new %h old %h  cfg depth=%0d bm=%0d th=%0d tw=%0d",
                                   nl, i, a_log[i], b_log[i], color_depth, bitmap_mode, tile_height, tile_width);
                bad = 1;
            end
            if (bad) errs = errs + 1;
            if (a_last > worst_new) worst_new = a_last;
            if (b_last > worst_old) worst_old = b_last;
            lines = lines + 1;
        end
        if (worst_new > worst_old) errs = errs + 1;   // the new renderer must not be slower
        $display("%s layer_renderer: %0d lines, %0d differences; clocks to render a line: worst new %0d, worst ref %0d (line time 800, ack latency 1..%0d)",
                 errs ? "FAIL" : "PASS", lines, errs, worst_new, worst_old, maxlat);
        $finish;
    end
endmodule
