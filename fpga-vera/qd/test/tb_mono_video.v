// tb_mono_video.v - the display (mono_video.v) against a model written in the testbench: every
// visible pixel of several frames is compared with what the bitmap, the cursor and the two colours
// say it must be, and the sync pulses are measured.  The VRAM is a plain array that answers a read
// after a random number of clocks, as vram_if does (the master holds req, strobe = req && !ack).
`timescale 1ns/1ps
module tb_mono_video;
    reg clk = 0;
    always #20 clk = ~clk;
    reg rst = 1;

    reg  [1:0]  mode = 2'b01;
    reg  [14:0] fb_base = 15'd0;
    reg  [11:0] col0 = 12'hFFF, col1 = 12'h000;
    reg         cur_en = 0;
    reg  [10:0] cur_x = 0, cur_y = 0;
    reg  [14:0] cur_ptr = 0;
    reg  [8:0]  irq_line = 9'd100;

    wire [14:0] bus_addr;
    wire        bus_strobe;
    reg  [31:0] bus_rddata = 0;
    reg         bus_ack = 0;
    wire [8:0]  scanline;
    wire        vblank_pulse, line_irq;
    wire [3:0]  vga_r, vga_g, vga_b;
    wire        vga_hsync, vga_vsync;

    mono_video dut(.clk(clk), .rst(rst), .mode(mode), .fb_base(fb_base), .col0(col0), .col1(col1),
                   .cur_en(cur_en), .cur_x(cur_x), .cur_y(cur_y), .cur_ptr(cur_ptr), .irq_line(irq_line),
                   .bus_addr(bus_addr), .bus_strobe(bus_strobe), .bus_rddata(bus_rddata), .bus_ack(bus_ack),
                   .scanline(scanline), .vblank_pulse(vblank_pulse), .line_irq(line_irq),
                   .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hsync(vga_hsync), .vga_vsync(vga_vsync));

    reg [31:0] mem [0:32767];
    reg [31:0] lf = 32'h2468ace1;
    integer wait_n = 0;
    // the memory: a request is answered after 1..6 clocks; ack and the data in the same clock
    always @(posedge clk) begin
        lf <= lf * 32'd1664525 + 32'd1013904223;
        bus_ack <= 1'b0;
        if (bus_strobe && wait_n == 0) wait_n <= 1 + lf[18:16] % 6;
        if (wait_n != 0) begin
            if (wait_n == 1) begin bus_ack <= 1'b1; bus_rddata <= mem[bus_addr]; end
            wait_n <= wait_n - 1;
        end
    end
    always @(posedge clk) if (wait_n == 0 && bus_ack) ;   // (ack lasts one clock; strobe drops with it)

    integer i, errs = 0, frames = 0, checked = 0, k;

    // the model
    function [31:0] word_at(input [14:0] wa); word_at = mem[wa]; endfunction
    function fbpix(input integer px, input integer py);
        reg [31:0] w;
        begin
            w = mem[fb_base + py * 20 + (px >> 5)];
            fbpix = w[8 * ((px >> 3) & 3) + 7 - (px & 7)];
        end
    endfunction
    function [15:0] cur_row(input [14:0] wa0, input integer r);        // 2 bytes of row r, left byte first
        reg [31:0] w;
        begin
            w = mem[{wa0[14:4], 1'b0, 3'd0} + (r >> 1)];
            cur_row = (r & 1) ? {w[23:16], w[31:24]} : {w[7:0], w[15:8]};
        end
    endfunction
    function [15:0] cur_mask(input [14:0] wa0, input integer r);
        reg [31:0] w;
        begin
            w = mem[{wa0[14:4], 1'b1, 3'd0} + (r >> 1)];
            cur_mask = (r & 1) ? {w[23:16], w[31:24]} : {w[7:0], w[15:8]};
        end
    endfunction
    function expect_pix(input integer px, input integer py);
        integer cx, cy;
        reg d, m, f;
        reg [15:0] dd, mm;
        begin
            f = fbpix(px, py);
            expect_pix = f;
            cx = px - $signed({cur_x[10], cur_x});
            cy = py - $signed({cur_y[10], cur_y});
            if (cur_en && cx >= 0 && cx < 16 && cy >= 0 && cy < 16) begin
                dd = cur_row(cur_ptr, cy); mm = cur_mask(cur_ptr, cy);
                d = dd[15 - cx]; m = mm[15 - cx];
                expect_pix = m ? d : (d ? !f : f);
            end
        end
    endfunction

    // the output of the pixel at counter x appears two clocks later; compare it at the falling edge
    integer px, py, hs_low = 0, vs_low_lines = 0, hs_prev = 1, vs_prev = 1, hs_cnt = 0, vblanks = 0, last_vb_y = -1;
    reg [11:0] rgb;
    reg e;
    reg chk = 1;
    always @(negedge clk) if (!rst && frames >= 1 && chk) begin
        px = dut.x - 2; py = dut.y;
        if (px >= 0 && px < 640 && py < 480) begin
            e = expect_pix(px, py);
            rgb = e ? col1 : col0;
            checked = checked + 1;
            if ({vga_r, vga_g, vga_b} !== rgb && errs < 10) begin
                $display("FAIL frame %0d pixel (%0d,%0d): output %h expected %h (fb %b cursor at %0d,%0d en %b)", frames, px, py,
                         {vga_r, vga_g, vga_b}, rgb, fbpix(px, py), $signed({cur_x[10], cur_x}), $signed({cur_y[10], cur_y}), cur_en);
                errs = errs + 1;
            end
        end else if (mode == 2'b01 && px >= 640 && px < 798 && py < 480 && {vga_r, vga_g, vga_b} !== 12'h000 && errs < 10) begin
            $display("FAIL blanking not black at (%0d,%0d)", px, py); errs = errs + 1;
        end
    end

    // sync: negative polarity, hsync 96 clocks low, vsync 2 lines low; pulses once per frame
    always @(posedge clk) if (!rst && frames >= 1) begin
        if (vga_hsync == 0) hs_cnt <= hs_cnt + 1;
        if (vga_hsync == 1 && hs_prev == 0) begin
            if (hs_cnt != 96 && errs < 10) begin $display("FAIL hsync low for %0d clocks", hs_cnt); errs = errs + 1; end
            hs_cnt <= 0;
        end
        hs_prev <= vga_hsync;
        if (vga_vsync == 0 && vs_prev == 1) vs_low_lines <= 0;
        if (vga_vsync == 0 && dut.x == 0) vs_low_lines <= vs_low_lines + 1;
        if (vga_vsync == 1 && vs_prev == 0 && vs_low_lines != 2 && errs < 10) begin
            $display("FAIL vsync low for %0d lines", vs_low_lines); errs = errs + 1;
        end
        vs_prev <= vga_vsync;
        if (vblank_pulse) begin
            vblanks <= vblanks + 1;
            if (dut.y != 479 && errs < 10) begin $display("FAIL vblank pulse at line %0d", dut.y); errs = errs + 1; end
        end
    end
    always @(posedge clk) if (dut.x == 799 && dut.y == 524) frames <= frames + 1;

    task wait_frames(input integer n);
        integer f0;
        begin f0 = frames; while (frames < f0 + n) @(posedge clk); end
    endtask

    // change settings in the middle of a frame (line 250): the frame in progress is not checked, the next one is
    // (the base is used from the frame after the change, the cursor's line is read the line before)
    task mid_frame;
        begin
            while (!(dut.y == 250 && dut.x == 100)) @(posedge clk);
            chk = 0;
        end
    endtask
    task next_frame_checked;
        integer f0;
        begin
            f0 = frames; while (frames == f0) @(posedge clk);
            repeat (3) @(posedge clk);
            chk = 1;
        end
    endtask

    task randomize_mem;
        integer m;
        begin for (m = 0; m < 32768; m = m + 1) begin mem[m] = {$random}; end end
    endtask

    initial begin
        randomize_mem;
        // a sprite: a recognizable arrow in the 64 bytes at word 16 * 7 (data in words 0..7, mask in 8..15)
        cur_ptr = 15'd16 * 7;
        repeat (4) @(posedge clk);
        rst = 0;
        // frame 0 is incomplete (the power-on line counters): wait for the first full frame
        wait_frames(1);
        // 1: plain bitmap at 0
        $display("frame set 1: bitmap at word 0, no cursor");
        wait_frames(2);
        // 2: another base, other colours, the cursor inside the screen
        mid_frame;
        fb_base = 15'd9000; col0 = 12'h123; col1 = 12'hFD7; cur_en = 1; cur_x = 11'd100; cur_y = 11'd50;
        cur_ptr = 15'd16 * 300;
        $display("frame set 2: base 9000, colours, cursor at 100,50");
        next_frame_checked;
        wait_frames(1);
        // 3: the cursor at the borders and partly outside: left, top, right and bottom
        for (k = 0; k < 5; k = k + 1) begin
            mid_frame;
            case (k)
                0: begin cur_x = 11'h7FB; cur_y = 11'd40;   end    // x = -5
                1: begin cur_x = 11'd630; cur_y = 11'h7FD;  end    // y = -3, x partly off the right edge
                2: begin cur_x = 11'd624; cur_y = 11'd464;  end    // exactly in the corner
                3: begin cur_x = 11'd639; cur_y = 11'd479;  end    // one pixel
                default: begin cur_x = 11'd0; cur_y = 11'd0; end
            endcase
            $display("frame set 3.%0d: cursor at %0d,%0d", k, $signed({cur_x[10], cur_x}), $signed({cur_y[10], cur_y}));
            next_frame_checked;
            wait_frames(1);
        end
        // 4: mode off: black and no sync
        mid_frame; chk = 0; mode = 2'b00;
        wait_frames(1);
        $display("mode 0: video off");
        for (i = 0; i < 2000; i = i + 1) begin
            @(posedge clk);
            if ((vga_r | vga_g | vga_b) !== 0 || vga_hsync !== 0 || vga_vsync !== 0) begin
                if (errs < 10) $display("FAIL output not off at clock %0d", i);
                errs = errs + 1; i = 2000;
            end
        end
        if (vblanks < 10 && errs < 10) begin $display("FAIL only %0d vblank pulses", vblanks); errs = errs + 1; end
        if (errs == 0) $display("PASS mono_video: %0d pixels of %0d frames compared, %0d vblank pulses", checked, frames, vblanks);
        else $display("FAIL mono_video: %0d errors", errs);
        $finish;
    end
endmodule
