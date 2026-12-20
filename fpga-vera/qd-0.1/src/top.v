//`default_nettype none
// qd-0.1: the VERA module as a QuickDraw engine.  Same pins, same 32 registers, same 25 MHz clock
// as blit-0.1 and the original VERA; inside, a 640x480 1 bpp display, a cursor, and a small
// programmable processor (the QDE, qde_core.v) that runs QuickDraw from commands written to one
// register.  The bus capture logic is the one of blit-0.1, unchanged.
//
// Register map (the same 32 addresses):
//   $00-$04  ADDR_L / ADDR_M / ADDR_H, DATA0, DATA1   direct access to the VRAM (addr_data.v)
//   $05      CTRL                                   DCSEL << 1 | ADDRSEL
//   $06-$08  IEN, ISR, IRQLINE_L                    interrupts: bit 0 vsync, 1 line, 3 QDE (idle / OUT IRQ)
//   $09-$0C  the DCSEL banks                        DC_VIDEO and the discovery frames
//   $0D-$19  the QuickDraw engine                   see qde_sys.v
//   $1A      reserved
//   $1B-$1D  raw blitter window                     valid while the engine is halted (qde_sys.v)
//   $1E-$1F  SPI                                    the SD card, as in the original VERA
//
// Discovery, read through the DCSEL banks (CTRL = DCSEL << 1) at $09-$0C:
//   DCSEL 63  'V', major, minor, build   release of the bitstream
//   DCSEL 62  'Q','D','R','W'            this bitstream family (a stock VERA reads 'V',major,minor,build)
//   DCSEL 61  iface, caps, 0, 0          interface version of the engine, what is built in
`define VERSION_MAJOR 8'd0
`define VERSION_MINOR 8'd1
`define VERSION_BUILD 8'd1
`define QD_IFACE      8'd1
// caps: bit 0 QuickDraw engine, 1 cursor, 2 640x480 1 bpp display, 3 engine interrupt (IEN / ISR bit 3),
//       4 power-on desktop (the engine paints a 50% gray 640x480 at VRAM $0000-$95FF; BUSY until done),
//       5 firmware loader ($11-$14), 6 raw blitter window while halted, 7 programmable (the program
//       of the engine is in the bitstream and can be replaced)
`define QD_CAPS       8'hFF

module top(
    input  wire       clk25,

    // External bus interface
    input  wire       extbus_cs_n,   /* Chip select */
    input  wire       extbus_rd_n,   /* Read strobe */
    input  wire       extbus_wr_n,   /* Write strobe */
    input  wire [4:0] extbus_a,      /* Address */
    inout  wire [7:0] extbus_d,      /* Data (bi-directional) */
    output wire       extbus_irq_n,  /* IRQ */

    // VGA interface
    output wire [3:0] vga_r       /* synthesis syn_useioff = 1 */,
    output wire [3:0] vga_g       /* synthesis syn_useioff = 1 */,
    output wire [3:0] vga_b       /* synthesis syn_useioff = 1 */,
    output wire       vga_hsync   /* synthesis syn_useioff = 1 */,
    output wire       vga_vsync   /* synthesis syn_useioff = 1 */,

    // SPI interface
    output wire       spi_sck,
    output wire       spi_mosi,
    input  wire       spi_miso,
    output wire       spi_ssel_n_sd,

    // Audio output
    output wire       audio_lrck,
    output wire       audio_bck,
    output wire       audio_data);

    //////////////////////////////////////////////////////////////////////////
    // Synchronize external asynchronous reset signal to clk25 domain
    //////////////////////////////////////////////////////////////////////////
    reg [7:0] por_cnt_r = 0;
    always @(posedge clk25) if (!por_cnt_r[7]) por_cnt_r <= por_cnt_r + 8'd1;

    wire reset;
    reset_sync reset_sync_clk25(
        .async_rst_in(!por_cnt_r[7]),
        .clk(clk25),
        .reset_out(reset));

    wire clk = clk25;

    //////////////////////////////////////////////////////////////////////////
    // Bus accessible registers
    //////////////////////////////////////////////////////////////////////////
    wire [16:0] vram_addr_0_r;
    wire [16:0] vram_addr_1_r;
    wire        vram_addr_nib_0_r;
    wire        vram_addr_nib_1_r;
    wire  [3:0] vram_addr_incr_0_r;
    wire  [3:0] vram_addr_incr_1_r;
    wire        vram_addr_nib_incr_0_r;
    wire        vram_addr_nib_incr_1_r;
    wire        vram_addr_decr_0_r;
    wire        vram_addr_decr_1_r;
    wire  [7:0] vram_data0_r;
    wire  [7:0] vram_data1_r;

    wire [16:0] ib_addr_r;
    wire        ib_addr_nibble_r;
    wire        ib_4bit_mode_r;
    wire        ib_transparency_enabled_r;
    wire  [7:0] ib_wrdata_r;
    wire        ib_write_r;
    wire        ib_do_access_r;

    wire        fx_transparency_enabled;
    wire        fx_16bit_hop;
    wire        fx_4bit_mode;

    reg        vram_addr_select_r,            vram_addr_select_next;
    reg  [5:0] dc_select_r,                   dc_select_next;
    reg        fpga_reconfigure_r,            fpga_reconfigure_next;
    reg        irq_enable_vsync_r,            irq_enable_vsync_next;
    reg        irq_enable_line_r,             irq_enable_line_next;
    reg        irq_status_vsync_r,            irq_status_vsync_next;
    reg        irq_status_line_r,             irq_status_line_next;
    reg        irq_enable_qde_r,              irq_enable_qde_next;
    reg        irq_status_qde_r,              irq_status_qde_next;
    reg  [8:0] irq_line_r,                    irq_line_next;
    reg  [1:0] video_output_mode_r,           video_output_mode_next;

    wire       vblank_pulse;
    wire       line_irq;
    wire [8:0] scanline;

    reg        spi_select_r,                  spi_select_next;
    reg        spi_slow_r,                    spi_slow_next;
    reg        spi_autotx_r,                  spi_autotx_next;
    reg  [7:0] spi_txdata;
    reg        spi_txstart;
    wire       spi_busy;
    wire [7:0] spi_rxdata;

    wire [7:0] vram_rddata;
    wire [7:0] qd_rddata;
    wire       qd_irq;
    wire       qd_vctl_we;
    wire [1:0] qd_vctl;

    reg [7:0] rddata;
    always @* case (extbus_a)
        5'h00: rddata = vram_addr_select_r ? vram_addr_1_r[7:0] : vram_addr_0_r[7:0];
        5'h01: rddata = vram_addr_select_r ? vram_addr_1_r[15:8] : vram_addr_0_r[15:8];
        5'h02: rddata = vram_addr_select_r
                            ? {vram_addr_incr_1_r, vram_addr_decr_1_r, vram_addr_nib_incr_1_r, vram_addr_nib_1_r, vram_addr_1_r[16]}
                            : {vram_addr_incr_0_r, vram_addr_decr_0_r, vram_addr_nib_incr_0_r, vram_addr_nib_0_r, vram_addr_0_r[16]};
        5'h03: rddata = vram_data0_r;
        5'h04: rddata = vram_data1_r;
        5'h05: rddata = {1'b0, dc_select_r, vram_addr_select_r};

        5'h06: rddata = {irq_line_r[8], scanline[8], 2'b0, irq_enable_qde_r, 1'b0, irq_enable_line_r, irq_enable_vsync_r};
        5'h07: rddata = {4'b0, irq_status_qde_r, 1'b0, irq_status_line_r, irq_status_vsync_r};
        5'h08: rddata = scanline[7:0];

        5'h09: begin
            case(dc_select_r)
                6'h0: rddata = {6'b0, video_output_mode_r};
                6'h2: rddata = {fx_transparency_enabled, 3'b0, fx_16bit_hop, fx_4bit_mode, 2'b0};
                6'h3E: rddata = "Q";
                6'h3D: rddata = `QD_IFACE;
                default: rddata = "V";
            endcase
        end
        5'h0A: begin
            case(dc_select_r)
                6'h3E: rddata = "D";
                6'h3D: rddata = `QD_CAPS;
                default: rddata = `VERSION_MAJOR;
            endcase
        end
        5'h0B: begin
            case(dc_select_r)
                6'h3E: rddata = "R";
                6'h3D: rddata = 8'h00;
                default: rddata = `VERSION_MINOR;
            endcase
        end
        5'h0C: begin
            case(dc_select_r)
                6'h3E: rddata = "W";
                6'h3D: rddata = 8'h00;
                default: rddata = `VERSION_BUILD;
            endcase
        end

        5'h1E: rddata = spi_rxdata;
        5'h1F: rddata = {spi_busy, 4'b0, spi_autotx_r, spi_slow_r, spi_select_r};

        5'h1A: rddata = 8'h00;
        default: rddata = qd_rddata;                  // $0D-$19, $1B-$1D: the engine
    endcase

    wire bus_read  = !extbus_cs_n &&  extbus_wr_n && !extbus_rd_n;
    wire bus_write = !extbus_cs_n && !extbus_wr_n;
    assign extbus_d = bus_read ? rddata : 8'bZ;

    // Capture address / write-data at end of write cycle
    reg [4:0] rdaddr_r;
    reg [4:0] wraddr_r;
    reg [7:0] wrdata_r;

    always @(negedge bus_write) begin
        wrdata_r <= extbus_d;
    end
    always @(posedge bus_write) begin
        wraddr_r <= extbus_a;
    end
    always @(posedge bus_read) begin
        rdaddr_r <= extbus_a;
    end

    // Synchronize read and write signals
    reg [2:0] bus_read_r;
    reg [2:0] bus_write_r;
    always @(posedge clk) begin
        bus_read_r  <= {bus_read_r[1:0], bus_read};
        bus_write_r <= {bus_write_r[1:0], bus_write};
    end

    wire       do_read_c     = bus_read_r[2:1] == 2'b10;
    wire       do_write_c    = bus_write_r[2:1] == 2'b10;
    wire [4:0] access_addr_c = do_write_c ? wraddr_r : rdaddr_r;

    // Pipeline stage between the bus capture and all the register logic (see blit-0.1): it adds one
    // clk25 period (40 ns) of latency to every register access; two CPU accesses are at least 4
    // cycles of the CPU clock apart (>= 2 us at 1.79 MHz), so it is invisible.
    reg        do_read     = 1'b0;
    reg        do_write    = 1'b0;
    reg  [4:0] access_addr = 5'd0;
    reg  [7:0] write_data  = 8'd0;

    always @(posedge clk) begin
        do_read     <= do_read_c;
        do_write    <= do_write_c;
        access_addr <= access_addr_c;
        write_data  <= wrdata_r;
    end

    always @* begin
        vram_addr_select_next            = vram_addr_select_r;
        dc_select_next                   = dc_select_r;
        fpga_reconfigure_next            = fpga_reconfigure_r;
        irq_enable_vsync_next            = irq_enable_vsync_r;
        irq_enable_line_next             = irq_enable_line_r;
        irq_status_vsync_next            = irq_status_vsync_r;
        irq_status_line_next             = irq_status_line_r;
        irq_line_next                    = irq_line_r;
        irq_enable_qde_next              = irq_enable_qde_r;
        irq_status_qde_next              = irq_status_qde_r;
        video_output_mode_next           = video_output_mode_r;

        spi_select_next                  = spi_select_r;
        spi_slow_next                    = spi_slow_r;
        spi_autotx_next                  = spi_autotx_r;

        spi_txdata                       = write_data;
        spi_txstart                      = 0;

        // Note: writes to access addresses 00, 01, 02, 03 and 04 are handled inside the module addr_data

        if (do_write && access_addr == 5'h05) begin
            fpga_reconfigure_next = write_data[7];
            dc_select_next        = write_data[6:1];
            vram_addr_select_next = write_data[0];
        end
        if (do_write && access_addr == 5'h09 && dc_select_r == 0) begin
            video_output_mode_next = write_data[1:0];
        end
        if (qd_vctl_we) begin
            video_output_mode_next = qd_vctl;
        end

        if (do_write && access_addr == 5'h06) begin
            irq_line_next[8]                 = write_data[7];
            irq_enable_qde_next              = write_data[3];
            irq_enable_line_next             = write_data[1];
            irq_enable_vsync_next            = write_data[0];
        end
        if (do_write && access_addr == 5'h07) begin
            // Clear status bits
            irq_status_qde_next              = irq_status_qde_r   & !write_data[3];
            irq_status_line_next             = irq_status_line_r  & !write_data[1];
            irq_status_vsync_next            = irq_status_vsync_r & !write_data[0];
        end
        if (do_write && access_addr == 5'h08) begin
            irq_line_next[7:0] = write_data;
        end

        if (qd_irq) begin
            irq_status_qde_next = 1;
        end
        if (line_irq) begin
            irq_status_line_next = 1;
        end
        if (vblank_pulse) begin
            irq_status_vsync_next = 1;
        end

        if (do_write && access_addr == 5'h1E) begin
            spi_txstart = 1;
        end
        if (do_write && access_addr == 5'h1F) begin
            spi_autotx_next = write_data[2];
            spi_slow_next   = write_data[1];
            spi_select_next = write_data[0];
        end

        // SPI auto-tx function
        if (spi_autotx_r && access_addr == 5'h1E && do_read) begin
            spi_txdata = 8'hFF;
            spi_txstart = 1;
        end
    end

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            vram_addr_select_r            <= 0;
            dc_select_r                   <= 0;
            fpga_reconfigure_r            <= 0;
            video_output_mode_r           <= 0;
            irq_enable_vsync_r            <= 0;
            irq_enable_line_r             <= 0;
            irq_status_vsync_r            <= 0;
            irq_status_line_r             <= 0;
            irq_enable_qde_r              <= 0;
            irq_status_qde_r              <= 0;
            irq_line_r                    <= 0;
            spi_select_r                  <= 0;
            spi_slow_r                    <= 0;
            spi_autotx_r                  <= 0;
        end else begin
            vram_addr_select_r            <= vram_addr_select_next;
            dc_select_r                   <= dc_select_next;
            fpga_reconfigure_r            <= fpga_reconfigure_next;
            video_output_mode_r           <= video_output_mode_next;
            irq_enable_vsync_r            <= irq_enable_vsync_next;
            irq_enable_line_r             <= irq_enable_line_next;
            irq_status_vsync_r            <= irq_status_vsync_next;
            irq_status_line_r             <= irq_status_line_next;
            irq_enable_qde_r              <= irq_enable_qde_next;
            irq_status_qde_r              <= irq_status_qde_next;
            irq_line_r                    <= irq_line_next;
            spi_select_r                  <= spi_select_next;
            spi_slow_r                    <= spi_slow_next;
            spi_autotx_r                  <= spi_autotx_next;
        end
    end

    //////////////////////////////////////////////////////////////////////////
    // VRAM Address and Data management (registers $00-$04)
    //////////////////////////////////////////////////////////////////////////
    addr_data addr_data(
        .reset(reset),
        .clk(clk),

        .do_read(do_read),
        .do_write(do_write),
        .access_addr(access_addr),
        .write_data(write_data),
        .vram_rddata(vram_rddata),

        .vram_addr_select(vram_addr_select_r),
        .dc_select(dc_select_r),

        .vram_addr_0(vram_addr_0_r),
        .vram_addr_1(vram_addr_1_r),
        .vram_addr_nib_0(vram_addr_nib_0_r),
        .vram_addr_nib_1(vram_addr_nib_1_r),
        .vram_addr_incr_0(vram_addr_incr_0_r),
        .vram_addr_incr_1(vram_addr_incr_1_r),
        .vram_addr_nib_incr_0(vram_addr_nib_incr_0_r),
        .vram_addr_nib_incr_1(vram_addr_nib_incr_1_r),
        .vram_addr_decr_0(vram_addr_decr_0_r),
        .vram_addr_decr_1(vram_addr_decr_1_r),
        .vram_data0(vram_data0_r),
        .vram_data1(vram_data1_r),

        .ib_addr(ib_addr_r),
        .ib_addr_nibble(ib_addr_nibble_r),
        .ib_4bit_mode(ib_4bit_mode_r),
        .ib_transparency_enabled(ib_transparency_enabled_r),
        .ib_wrdata(ib_wrdata_r),
        .ib_do_access(ib_do_access_r),
        .ib_write(ib_write_r),

        .fx_transparency_enabled(fx_transparency_enabled),
        .fx_16bit_hop(fx_16bit_hop),
        .fx_4bit_mode(fx_4bit_mode)
    );

    //////////////////////////////////////////////////////////////////////////
    // Video RAM: 128 KB.  Interface 0 the CPU, 1 the display, 4 the engine (blitter and VRAM unit)
    //////////////////////////////////////////////////////////////////////////
    wire [14:0] vid_addr;
    wire [31:0] vid_rddata;
    wire        vid_strobe;
    wire        vid_ack;

    wire [14:0] eng_addr;
    wire [31:0] eng_rddata;
    wire        eng_strobe;
    wire        eng_write;
    wire  [3:0] eng_lane;
    wire  [7:0] eng_wrdata;
    wire        eng_ack;

    wire        unused_ack2, unused_ack3;
    wire [31:0] unused_rd2, unused_rd3;

    vram_if vram_if(
        .clk(clk),

        // Interface 0 - 8-bit (highest priority)
        .if0_addr(ib_addr_r),
        .if0_addr_nibble(ib_addr_nibble_r),
        .if0_4bit_mode(ib_4bit_mode_r),
        .if0_transparency_enabled(ib_transparency_enabled_r),
        .if0_wrdata(ib_wrdata_r),
        .if0_rddata(vram_rddata),
        .if0_strobe(ib_do_access_r),
        .if0_write(ib_write_r),

        // Interface 1 - the display
        .if1_addr(vid_addr),
        .if1_rddata(vid_rddata),
        .if1_strobe(vid_strobe),
        .if1_ack(vid_ack),

        // Interfaces 2 and 3 are not used
        .if2_addr(15'd0),
        .if2_rddata(unused_rd2),
        .if2_strobe(1'b0),
        .if2_ack(unused_ack2),
        .if3_addr(15'd0),
        .if3_rddata(unused_rd3),
        .if3_strobe(1'b0),
        .if3_ack(unused_ack3),

        // Interface 4 - the engine (lowest priority)
        .if4_addr(eng_addr),
        .if4_write(eng_write),
        .if4_lane(eng_lane),
        .if4_wrdata(eng_wrdata),
        .if4_rddata(eng_rddata),
        .if4_strobe(eng_strobe),
        .if4_ack(eng_ack));

    //////////////////////////////////////////////////////////////////////////
    // The QuickDraw engine, the blitter, the cursor and display registers
    //////////////////////////////////////////////////////////////////////////
    wire        cur_en;
    wire [10:0] cur_x, cur_y;
    wire [14:0] cur_ptr;
    wire [11:0] col0, col1;
    wire [14:0] fb_base;

`ifdef QD_SIM_NODESKTOP
    localparam NODESK = 1;
`else
    localparam NODESK = 0;
`endif

    qde_sys #(.NODESK(NODESK)) qde_sys(
        .clk(clk),
        .rst(reset),

        .do_read(do_read),
        .do_write(do_write),
        .access_addr(access_addr),
        .write_data(write_data),
        .rd_addr(extbus_a),
        .rd_data(qd_rddata),

        .vr_addr(eng_addr),
        .vr_strobe(eng_strobe),
        .vr_write(eng_write),
        .vr_lane(eng_lane),
        .vr_wrdata(eng_wrdata),
        .vr_rddata(eng_rddata),
        .vr_ack(eng_ack),

        .scanline(scanline),
        .cur_en(cur_en),
        .cur_x(cur_x),
        .cur_y(cur_y),
        .cur_ptr(cur_ptr),
        .col0(col0),
        .col1(col1),
        .fb_base(fb_base),
        .vctl_we(qd_vctl_we),
        .vctl(qd_vctl),

        .irq_pulse(qd_irq));

    //////////////////////////////////////////////////////////////////////////
    // Video: VGA only.  DC_VIDEO output mode 1 = VGA, anything else = video off.
    //////////////////////////////////////////////////////////////////////////
    mono_video mono_video(
        .clk(clk),
        .rst(reset),
        .mode(video_output_mode_r),
        .fb_base(fb_base),
        .col0(col0),
        .col1(col1),
        .cur_en(cur_en),
        .cur_x(cur_x),
        .cur_y(cur_y),
        .cur_ptr(cur_ptr),
        .irq_line(irq_line_r),

        .bus_addr(vid_addr),
        .bus_strobe(vid_strobe),
        .bus_rddata(vid_rddata),
        .bus_ack(vid_ack),

        .scanline(scanline),
        .vblank_pulse(vblank_pulse),
        .line_irq(line_irq),

        .vga_r(vga_r),
        .vga_g(vga_g),
        .vga_b(vga_b),
        .vga_hsync(vga_hsync),
        .vga_vsync(vga_vsync));

    //////////////////////////////////////////////////////////////////////////
    // FPGA reconfiguration
    //////////////////////////////////////////////////////////////////////////
`ifndef __ICARUS__
    WARMBOOT warmboot(
        .S1(1'b0),
        .S0(1'b0),
        .BOOT(fpga_reconfigure_r));
`endif

    //////////////////////////////////////////////////////////////////////////
    // SPI interface
    //////////////////////////////////////////////////////////////////////////
    assign spi_ssel_n_sd = !spi_select_r;

    spictrl spictrl(
        .rst(reset),
        .clk(clk),

        // Register interface
        .txdata(spi_txdata),
        .txstart(spi_txstart),
        .rxdata(spi_rxdata),
        .busy(spi_busy),

        .slow(spi_slow_r),

        // SPI interface
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso));

    //////////////////////////////////////////////////////////////////////////
    // Audio: no sound generation.  The CODEC pins stay wired and keep the same LRCK / BCK clocks
    // as the original design, with silent data.
    //////////////////////////////////////////////////////////////////////////
    i2s_idle i2s_idle(
        .rst(reset),
        .clk(clk),
        .i2s_lrck(audio_lrck),
        .i2s_bck(audio_bck),
        .i2s_data(audio_data));

    //////////////////////////////////////////////////////////////////////////
    // IRQ
    //////////////////////////////////////////////////////////////////////////
    wire [2:0] irq_enable = {irq_enable_qde_r, irq_enable_line_r, irq_enable_vsync_r};
    wire [2:0] irq_status = {irq_status_qde_r, irq_status_line_r, irq_status_vsync_r};

    assign extbus_irq_n = (irq_status & irq_enable) == 0;

endmodule
