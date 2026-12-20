// mono_video.v - the 640x480 1 bpp display of qd-0.1 and its cursor.
//
// VGA timing 640x480@60 (clk25, one pixel per clock).  The bitmap is read from the VRAM one 32 bit
// word at a time (a word is 32 pixels, 32 clocks, so the display needs 3% of the VRAM bandwidth and
// no line buffer): the first word of a line during the blanking of the line before, the others
// during the line, each a few clocks before it is shifted out.  Row y starts at the word
// fb_base + 20 y.  Byte 0 of a word is the leftmost 8 pixels, bit 7 of a byte the leftmost pixel.
//
// The cursor is a 16x16 image of 32 bytes of data and 32 bytes of mask (two bytes a row, the left
// 8 pixels first) at the word address cur_ptr (data first, the mask 8 words after it; the image
// is 64 bytes and starts at a multiple of 64 bytes, so cur_ptr[3:0] are not used).  Its
// top left corner is (cur_x, cur_y) on the screen, two's complement, so it may be partly outside.
// Mask 1: the pixel is the data (1 = ink); mask 0 and data 1: the pixel under it is inverted;
// mask 0 and data 0: transparent.  The two words of a cursor row are read in the blanking before it.
//
// Pixel 0 is col0, pixel 1 is col1 (12 bit RGB).  Output only when mode == 01, as VERA does.
module mono_video(
    input  wire        clk,
    input  wire        rst,
    input  wire  [1:0] mode,
    input  wire [14:0] fb_base,
    input  wire [11:0] col0,
    input  wire [11:0] col1,
    input  wire        cur_en,
    input  wire [10:0] cur_x,
    input  wire [10:0] cur_y,
    input  wire [14:0] cur_ptr,
    input  wire  [8:0] irq_line,

    // VRAM interface 1
    output wire [14:0] bus_addr,
    output wire        bus_strobe,
    input  wire [31:0] bus_rddata,
    input  wire        bus_ack,

    output wire  [8:0] scanline,
    output wire        vblank_pulse,
    output wire        line_irq,

    output reg   [3:0] vga_r,
    output reg   [3:0] vga_g,
    output reg   [3:0] vga_b,
    output reg         vga_hsync,
    output reg         vga_vsync);

    parameter H_ACTIVE      = 640;
    parameter H_FRONT_PORCH = 16;
    parameter H_SYNC        = 96;
    parameter H_BACK_PORCH  = 48;
    parameter H_TOTAL       = H_ACTIVE + H_FRONT_PORCH + H_SYNC + H_BACK_PORCH;
    parameter V_ACTIVE      = 480;
    parameter V_FRONT_PORCH = 10;
    parameter V_SYNC        = 2;
    parameter V_BACK_PORCH  = 33;
    parameter V_TOTAL       = V_ACTIVE + V_FRONT_PORCH + V_SYNC + V_BACK_PORCH;

    reg [9:0] x = 10'd0;
    reg [9:0] y = 10'd0;
    wire h_last = (x == H_TOTAL - 1);
    wire v_last = (y == V_TOTAL - 1);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
`ifdef QD_REAL_RESET
            x <= 10'd0;                  // the values of the hardware (test/gatelevel.sh compares the RTL with the netlist)
            y <= 10'd0;
`else
`ifdef __ICARUS__
            x <= 10'd750;                // simulation only: near the end of a frame, so the first sync pulses come at once
            y <= 10'd523;
`else
            x <= 10'd0;
            y <= 10'd0;
`endif
`endif
        end else begin
            x <= h_last ? 10'd0 : x + 10'd1;
            if (h_last) y <= v_last ? 10'd0 : y + 10'd1;
        end
    end

    assign scanline     = y[8:0];
    assign vblank_pulse = h_last && (y == V_ACTIVE - 1);
    assign line_irq     = (x == 10'd0) && (y[8:0] == irq_line);

    //////////////////////////////////////////////////////////////////////////
    // VRAM reads.  The bitmap words are fetched in order, one address counter: words 1..19 of a row
    // during the row, word 0 of the next row at its end (after word 19 the counter is on it).
    // The cursor row (one word of data, one of mask) is fetched after the visible part of the line,
    // straight into the registers the pixels use, which are not needed again until the next line.
    //////////////////////////////////////////////////////////////////////////
    reg        req;
    reg [14:0] req_addr;
    reg  [1:0] tgt;                      // 0 bitmap word, 1 cursor data, 2 cursor mask
    reg [31:0] nxt;                      // the next bitmap word
    reg [14:0] wa;                       // address of the next bitmap word
    reg [15:0] cd, cm;                   // data and mask of the cursor row
    reg        cvalid;
    reg [10:0] cx;
    reg  [3:0] crow_r;
    assign bus_addr   = req_addr;
    assign bus_strobe = req && !bus_ack;

    wire [9:0]  ny    = (y == V_TOTAL - 1) ? 10'd0 : y + 10'd1;
    wire [11:0] crow  = {2'b00, ny} - {cur_y[10], cur_y};
    // the two bytes of the row: the left 8 pixels first; two rows per word
    wire [15:0] row_d = crow_r[0] ? {bus_rddata[23:16], bus_rddata[31:24]} : {bus_rddata[7:0], bus_rddata[15:8]};

    always @(posedge clk) begin
        if (req && bus_ack) begin
            req <= 1'b0;
            case (tgt)
                2'd0: nxt <= bus_rddata;
                2'd1: cd  <= row_d;
                default: cm <= row_d;
            endcase
        end
        if (x[4:0] == 5'd4 && x < 10'd608) begin                   // word k + 1 of this row
            req <= 1'b1; tgt <= 2'd0; req_addr <= wa; wa <= wa + 15'd1;
        end
        if (x == 10'd655 && y == V_TOTAL - 1) wa <= fb_base;      // the first row of the frame
        if (x == 10'd660) begin                                    // word 0 of the next row
            req <= 1'b1; tgt <= 2'd0; req_addr <= wa; wa <= wa + 15'd1;
        end
        if (x == 10'd670) begin
            cvalid <= cur_en && (crow[11:4] == 8'd0);
            crow_r <= crow[3:0];
            cx     <= cur_x;
        end
        // the image is 64 bytes: 8 words of data, then 8 of mask (cur_ptr is a multiple of 16 words)
        if (x == 10'd680) begin
            req <= 1'b1; tgt <= 2'd1; req_addr <= {cur_ptr[14:4], 1'b0, crow_r[3:1]};
        end
        if (x == 10'd700) begin
            req <= 1'b1; tgt <= 2'd2; req_addr <= {cur_ptr[14:4], 1'b1, crow_r[3:1]};
        end
        if (rst) begin req <= 1'b0; wa <= fb_base; end
    end

    //////////////////////////////////////////////////////////////////////////
    // Pixels
    //////////////////////////////////////////////////////////////////////////
    reg [31:0] sh;
    wire [31:0] nxt_sw = {nxt[7:0], nxt[15:8], nxt[23:16], nxt[31:24]};

    always @(posedge clk) begin
        if (x[4:0] == 5'd31 || h_last) sh <= nxt_sw;
        else                           sh <= {sh[30:0], 1'b0};
    end

    wire        active = (x < H_ACTIVE) && (y < V_ACTIVE);
    wire [11:0] ci     = {2'b00, x} - {cx[10], cx};
    wire        in_cur = cvalid && (ci[11:4] == 8'd0);
    wire  [3:0] cbit   = ~ci[3:0];
    wire        d      = cd[cbit];
    wire        m      = cm[cbit];
    wire        fbp    = sh[31];
    wire        pix    = in_cur ? (m ? d : (d ? !fbp : fbp)) : fbp;

    reg  [2:0] hs_r, vs_r;
    reg        act_r1, pix_r1;
    wire hsync = (x >= H_ACTIVE + H_FRONT_PORCH) && (x < H_ACTIVE + H_FRONT_PORCH + H_SYNC);
    wire vsync = (y >= V_ACTIVE + V_FRONT_PORCH) && (y < V_ACTIVE + V_FRONT_PORCH + V_SYNC);
    wire [11:0] rgb = pix_r1 ? col1 : col0;

    always @(posedge clk) begin
        pix_r1 <= pix;
        act_r1 <= active;
        hs_r   <= {hs_r[1:0], hsync};
        vs_r   <= {vs_r[1:0], vsync};
        if (mode == 2'b01) begin
            vga_r     <= act_r1 ? rgb[11:8] : 4'd0;
            vga_g     <= act_r1 ? rgb[7:4]  : 4'd0;
            vga_b     <= act_r1 ? rgb[3:0]  : 4'd0;
            vga_hsync <= ~hs_r[0];
            vga_vsync <= ~vs_r[0];
        end else begin
            vga_r     <= 4'd0;
            vga_g     <= 4'd0;
            vga_b     <= 4'd0;
            vga_hsync <= 1'b0;
            vga_vsync <= 1'b0;
        end
    end
endmodule
