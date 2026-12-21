// tb_qd_sys.v - the bus-level features of the whole chip, one by one: discovery, the command and
// answer FIFOs and their counters, the system commands (cursor, video, interrupt, version), the
// cursor registers written directly, halt / restart, and loading the program.  Build with
// -DQD_SIM_NODESKTOP (the reset routine then leaves the VRAM alone).
`timescale 1ns/1ps
module tb_qd_sys;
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

    integer errs = 0, k;
    reg [7:0] v, st;
    task expect8(input [255:0] what, input [7:0] got, input [7:0] want);
    begin
        if (got !== want) begin $display("FAIL %0s: %02x, expected %02x", what, got, want); errs = errs + 1; end
    end endtask
    task expectn(input [255:0] what, input integer got, input integer want);
    begin
        if (got !== want) begin $display("FAIL %0s: %0d (%0h), expected %0d (%0h)", what, got, got, want, want); errs = errs + 1; end
    end endtask
    task cmd(input [7:0] b); begin bwr(5'h0D, b); end endtask
    task cmd16(input [15:0] w); begin bwr(5'h0D, w[7:0]); bwr(5'h0D, w[15:8]); end endtask
    task rect(input [15:0] t, input [15:0] l, input [15:0] b, input [15:0] r); begin cmd16(t); cmd16(l); cmd16(b); cmd16(r); end endtask
    task getpix(input [15:0] h, input [15:0] vv); begin cmd(8'h1F); cmd16(h); cmd16(vv); end endtask
    task wait_idle;
        integer t;
        begin
            brd(5'h0E, st); t = 0;
            while (st[7] !== 1'b0 && t < 4000) begin brd(5'h0E, st); t = t + 1; end
            if (st[7] !== 1'b0) begin $display("FAIL: BUSY stays high"); errs = errs + 1; end
        end
    endtask

    initial begin
        idle_clks(300);
        wait_idle;
        // discovery: DCSEL 63 / 62 / 61
        bwr(5'h05, 8'h7E); brd(5'h09, v); expect8("DCSEL63 [09]", v, "V"); brd(5'h0A, v); expect8("DCSEL63 [0A]", v, 0); brd(5'h0B, v); expect8("DCSEL63 [0B]", v, 2); brd(5'h0C, v); expect8("DCSEL63 [0C]", v, 0);
        bwr(5'h05, 8'h7C); brd(5'h09, v); expect8("DCSEL62 [09]", v, "Q"); brd(5'h0A, v); expect8("DCSEL62 [0A]", v, "D");
        brd(5'h0B, v); expect8("DCSEL62 [0B]", v, "R"); brd(5'h0C, v); expect8("DCSEL62 [0C]", v, "W");
        bwr(5'h05, 8'h7A); brd(5'h09, v); expect8("DCSEL61 iface", v, 1); brd(5'h0A, v); expect8("DCSEL61 caps", v, 8'hFF);
        bwr(5'h05, 8'h00);

        // status and counters at rest
        brd(5'h0E, st); expect8("status at rest", st, 8'b0000_1000);          // cmd empty only
        brd(5'h0F, v); expect8("QD_FREE", v, 255);
        brd(5'h10, v); expect8("QD_RCOUNT", v, 0);

        // SYNC -> 55, ECHO 9C -> 9C, GET_VERSION -> 8101 (the simulation build has no desktop, bit 8: pictures)
        cmd(8'h7E); wait_idle; brd(5'h10, v); expect8("RCOUNT after SYNC", v, 1);
        brd(5'h0E, st); expect8("status with an answer", st[5], 1);
        brd(5'h0D, v); expect8("SYNC answer", v, 8'h55);
        brd(5'h10, v); expect8("RCOUNT drained", v, 0);
        cmd(8'h7F); cmd(8'h9C); wait_idle; brd(5'h0D, v); expect8("ECHO answer", v, 8'h9C);
        cmd(8'h6F); wait_idle; brd(5'h10, v); expect8("RCOUNT after GET_VERSION", v, 2);
        brd(5'h0D, v); expect8("version low", v, 8'h01); brd(5'h0D, v); expect8("version high", v, 8'h81);
        // CLEAR_RESULT
        cmd(8'h7E); cmd(8'h7E); cmd(8'h7E); wait_idle; brd(5'h10, v); expect8("three answers", v, 3);
        bwr(5'h0E, 8'h04); brd(5'h10, v); expect8("after CLEAR_RESULT", v, 0);

        // pictures: REC_BEGIN / REC_END write the commands to the VRAM, EXEC_LIST runs them again from there
        cmd(8'h01); cmd16(16'h0000); cmd(8'h01); cmd16(16'h0004); rect(0, 0, 32, 32);       // INIT_PORT $10000, 4 bytes a row, 32 x 32
        cmd(8'h12); rect(0, 0, 32, 32);                                                     // ERASE_RECT: all white
        cmd(8'h70); cmd16(16'hFC00); cmd(8'h01); cmd16(16'd1024);                            // REC_BEGIN $1FC00, room for 1024 bytes
        cmd(8'h11); rect(2, 2, 6, 6);                                                       // PAINT_RECT (9 bytes)
        cmd(8'h13); rect(10, 10, 14, 20);                                                   // INVERT_RECT (9)
        getpix(3, 3);                                                                       // GET_PIXEL (5) -> 1
        cmd(8'h71);                                                                         // REC_END -> 23
        wait_idle;
        brd(5'h10, v); expect8("RCOUNT after the record", v, 3);
        brd(5'h0D, v); expect8("pixel while recording", v, 1);
        brd(5'h0D, v); expect8("REC_END length low", v, 23); brd(5'h0D, v); expect8("REC_END length high", v, 0);
        expectn("rec is off", dut.qde_sys.rec, 0); expectn("rn", dut.qde_sys.rn, 24);
        cmd(8'h12); rect(0, 0, 32, 32); getpix(3, 3); getpix(12, 12); wait_idle;            // wipe: both pixels white
        brd(5'h0D, v); expect8("pixel (3,3) after the wipe", v, 0); brd(5'h0D, v); expect8("pixel (12,12) after the wipe", v, 0);
        cmd(8'h72); cmd16(16'hFC00); cmd(8'h01); cmd16(23);                                 // EXEC_LIST
        getpix(3, 3); getpix(12, 12); getpix(30, 30); wait_idle;
        brd(5'h10, v); expect8("RCOUNT after EXEC_LIST", v, 4);
        brd(5'h0D, v); expect8("pixel read by the list", v, 1);
        brd(5'h0D, v); expect8("pixel (3,3) from the list", v, 1);
        brd(5'h0D, v); expect8("pixel (12,12) from the list", v, 1);
        brd(5'h0D, v); expect8("pixel (30,30) untouched", v, 0);
        expectn("the stream is used up", dut.qde_sys.sn, 0);
        // a record that does not fit: REC_END answers 0 and the VRAM past the limit is left alone
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h70); cmd16(16'hFE00); cmd(8'h01); cmd16(16'd10);                             // REC_BEGIN $1FE00, room for 10 bytes
        cmd(8'h11); rect(2, 2, 6, 6);                                                       // PAINT_RECT (9 bytes) and the REC_END opcode: 10, they fit
        cmd(8'h13); rect(10, 10, 14, 20);                                                   // INVERT_RECT: 9 bytes more: does not fit
        getpix(3, 3);
        cmd(8'h71); wait_idle;
        brd(5'h10, v); expect8("RCOUNT after the overflow", v, 3);
        brd(5'h0D, v); expect8("the pixel (the commands were executed all the same)", v, 1);
        brd(5'h0D, v); expect8("overflow: REC_END answers 0", v, 0); brd(5'h0D, v); expect8("overflow: high byte", v, 0);
        expectn("overflow: the record is off", dut.qde_sys.rec, 0); expectn("overflow: rov", dut.qde_sys.rov, 1);
        cmd(8'h70); cmd16(16'hFE00); cmd(8'h01); cmd16(16'd10);                             // a second record, that fits: rov is cleared
        cmd(8'h11); rect(2, 2, 6, 6); cmd(8'h71); wait_idle;
        brd(5'h10, v); expect8("RCOUNT after a record that fits", v, 2);
        brd(5'h0D, v); expect8("a record of 9 bytes in room for 10", v, 9); brd(5'h0D, v); expect8("high byte", v, 0);
        expectn("rov cleared", dut.qde_sys.rov, 0);
        cmd(8'h72); cmd16(16'hFE00); cmd(8'h01); cmd16(0); wait_idle;                       // EXEC_LIST of 0 bytes: nothing
        expectn("EXEC_LIST of nothing", dut.qde_sys.sn, 0);

        // a list that jumps to another list: EXEC_LIST inside a list replaces the rest of it
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h70); cmd16(16'hFD00); cmd(8'h01); cmd16(16'd256);                             // REC_BEGIN $1FD00, room for 256
        cmd(8'h72); cmd16(16'hFC00); cmd(8'h01); cmd16(23);                                 // EXEC_LIST: runs now, from the FIFO (its 6 bytes are recorded, the 23 of the list are not)
        cmd(8'h71); wait_idle;
        brd(5'h10, v); expect8("RCOUNT with the nested record", v, 3);
        brd(5'h0D, v); expect8("nested: the pixel the first list reads", v, 1);
        brd(5'h0D, v); expect8("nested: length low", v, 6); brd(5'h0D, v); expect8("nested: length high", v, 0);
        cmd(8'h12); rect(0, 0, 32, 32);
        cmd(8'h72); cmd16(16'hFD00); cmd(8'h01); cmd16(6);                                  // the list of 6 bytes jumps to the first list
        getpix(3, 3); getpix(12, 12); wait_idle;
        brd(5'h10, v); expect8("RCOUNT after the jump", v, 3);
        brd(5'h0D, v); expect8("jump: the pixel the list reads", v, 1);
        brd(5'h0D, v); expect8("jump: pixel (3,3)", v, 1); brd(5'h0D, v); expect8("jump: pixel (12,12)", v, 1);
        expectn("jump: the stream is used up", dut.qde_sys.sn, 0);

        // cursor commands
        cmd(8'h68); cmd(8'h2C); cmd(8'h01); cmd(8'hF9); cmd(8'hFF); wait_idle;       // CURSOR_POS 300, -7
        expectn("cur_x", dut.qde_sys.cur_x, 300); expectn("cur_y", dut.qde_sys.cur_y, 11'h7F9);
        cmd(8'h69); cmd(8'h40); cmd(8'hF0); cmd(8'h01); wait_idle;                  // CURSOR_SHAPE $1F040
        expectn("cur_ptr", dut.qde_sys.cur_ptr, 15'h7C10);
        cmd(8'h6A); cmd(8'h01); wait_idle; expectn("cur_en on", dut.qde_sys.cur_en, 1);
        cmd(8'h6A); cmd(8'h00); wait_idle; expectn("cur_en off", dut.qde_sys.cur_en, 0);
        // the cursor registers written directly (the engine need not be idle)
        bwr(5'h16, 8'h34); bwr(5'h17, 8'h02); bwr(5'h18, 8'h56); bwr(5'h19, 8'h01); bwr(5'h15, 8'h01);
        expectn("direct cur_x", dut.qde_sys.cur_x, 11'h234); expectn("direct cur_y", dut.qde_sys.cur_y, 11'h156); expectn("direct cur_en", dut.qde_sys.cur_en, 1);
        brd(5'h16, v); expect8("read CUR_X_L", v, 8'h34); brd(5'h17, v); expect8("read CUR_X_H", v, 8'h02);
        brd(5'h19, v); expect8("read CUR_Y_H", v, 8'h01); brd(5'h15, v); expect8("read CUR_CTRL", v, 8'h01);

        // video commands
        cmd(8'h6B); cmd(8'h23); cmd(8'h01); cmd(8'hED); cmd(8'h0F); wait_idle;       // VIDEO_COLORS $0123 $0FED
        expectn("col0", dut.qde_sys.col0, 12'h123); expectn("col1", dut.qde_sys.col1, 12'hFED);
        cmd(8'h6C); cmd(8'h00); cmd(8'h80); cmd(8'h00); wait_idle;                  // VIDEO_BASE $008000
        expectn("fb_base", dut.qde_sys.fb_base, 15'h2000);
        cmd(8'h6D); cmd(8'h01); wait_idle; bwr(5'h05, 8'h00); brd(5'h09, v); expect8("DC_VIDEO on", v, 1);
        cmd(8'h6D); cmd(8'h00); wait_idle; brd(5'h09, v); expect8("DC_VIDEO off", v, 0);

        // interrupt: the IRQ command and the end of the queue
        brd(5'h07, v); expect8("ISR bit 3 set by the idle edges of the commands so far", v & 8'h08, 8'h08);
        bwr(5'h07, 8'h08); brd(5'h07, v); expect8("ISR bit 3 clean", v & 8'h08, 0);
        bwr(5'h06, 8'h08);                                        // IEN bit 3
        cmd(8'h6E); wait_idle; idle_clks(20);
        brd(5'h07, v); expect8("ISR bit 3", v & 8'h08, 8'h08); expectn("irq_n", irq_n, 0);
        bwr(5'h07, 8'h08); brd(5'h07, v); expect8("ISR bit 3 cleared", v & 8'h08, 0); expectn("irq_n released", irq_n, 1);
        cmd(8'h7E); wait_idle; idle_clks(20);                     // the engine going idle raises it as well
        brd(5'h07, v); expect8("ISR after idle", v & 8'h08, 8'h08);
        bwr(5'h07, 8'h08); bwr(5'h06, 8'h00); bwr(5'h0E, 8'h04);

        // halt: the raw blitter window is the CPU's, the engine is stopped
        bwr(5'h0E, 8'h01); idle_clks(40); brd(5'h0E, st); expect8("halted", st[6], 1); expect8("not busy while halted", st[7], 0);
        bwr(5'h1B, 8'h10); bwr(5'h1C, 8'h0C); bwr(5'h1B, 8'h10); brd(5'h1B, v); expect8("blitter index", v, 8'h10);
        brd(5'h1C, v); expect8("blitter ROP", v, 8'h0C);
        // the program loader: a word at the end of the program memory
        bwr(5'h11, 8'hFE); bwr(5'h12, 8'h0F); bwr(5'h13, 8'hCD); bwr(5'h14, 8'hAB); bwr(5'h13, 8'h34); bwr(5'h14, 8'h12);
        expectn("pm[FFE]", dut.qde_sys.core.pm[12'hFFE], 16'hABCD); expectn("pm[FFF]", dut.qde_sys.core.pm[12'hFFF], 16'h1234);
        brd(5'h11, v); expect8("FW_ADDR_L after two words", v, 8'h00); brd(5'h12, v); expect8("FW_ADDR_H (12 bit address wraps)", v, 8'h00);
        // restart: the engine runs again and answers
        bwr(5'h11, 8'h00); bwr(5'h12, 8'h00);
        bwr(5'h0E, 8'h02); idle_clks(200); wait_idle;
        cmd(8'h7E); wait_idle; brd(5'h0D, v); expect8("SYNC after restart", v, 8'h55);

        // the command FIFO: fill it, QD_FREE and CMD_FULL, then it drains
        bwr(5'h0E, 8'h01);                                         // halted: nothing is consumed
        for (k = 0; k < 400; k = k + 1) cmd(8'h00);
        brd(5'h0F, v); expect8("QD_FREE with 400 queued (saturated: 111)", v, 111);
        for (k = 0; k < 112; k = k + 1) cmd(8'h00);
        brd(5'h0E, st); expect8("CMD_FULL", st[4], 1); brd(5'h0F, v); expect8("QD_FREE full", v, 0);
        bwr(5'h0E, 8'h00);                                         // let it run: 512 NOPs
        wait_idle; brd(5'h0F, v); expect8("QD_FREE drained", v, 255);
        cmd(8'h7E); wait_idle; brd(5'h0D, v); expect8("SYNC after 512 NOPs", v, 8'h55);

        if (errs == 0) $display("PASS qd_sys: discovery, FIFOs, system commands, pictures, cursor registers, halt, loader");
        else $display("FAIL qd_sys: %0d errors", errs);
        $finish;
    end
endmodule
