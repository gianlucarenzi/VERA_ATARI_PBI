// tb_qde_core.v - the core against the instruction set simulator: it prints, at each completed
// instruction, the state before it (same format as iss_trace.c).  The I/O unit is a stub with a
// random number of wait clocks, so the stall logic of the core is exercised.
`timescale 1ns/1ps
module tb_qde_core;
    reg clk = 0, rst = 1;
    always #20 clk = ~clk;
    wire io_req, io_out, io_wide, io_waiting, retire;
    wire [5:0] io_port; wire [15:0] io_wdata; wire [11:0] pc_o;
    reg [15:0] io_rdata;
    reg [31:0] lf = 32'h1234567;
    reg busy = 0; reg [1:0] cnt = 0;
    wire [1:0] d = lf[9:8];
    wire io_ack = io_req && ((!busy && d == 0) || (busy && cnt == 0));
    always @(posedge clk) begin
        lf <= lf * 32'd1664525 + 32'd1013904223;
        if (io_req && !io_ack) begin
            if (!busy) begin busy <= 1; cnt <= d - 2'd1; end else cnt <= cnt - 2'd1;
        end
        if (io_ack) busy <= 0;
    end
    always @* case (io_port) 6'd6: io_rdata = 16'h8001; default: io_rdata = 16'd0; endcase
    qde_core dut(.clk(clk), .rst(rst), .halt(1'b0), .pm_we(1'b0), .pm_waddr(12'd0), .pm_wdata(16'd0),
                 .io_req(io_req), .io_out(io_out), .io_wide(io_wide), .io_port(io_port), .io_wdata(io_wdata),
                 .io_ack(io_ack), .io_rdata(io_rdata), .io_waiting(io_waiting), .retire(retire), .pc_o(pc_o));
    integer cnt_ret = 0, nmax, k, f;
    reg [255:0] hexname;
    initial begin
        if (!$value$plusargs("N=%d", nmax)) nmax = 1000;
        for (k = 0; k < 4096; k = k + 1) dut.pm[k] = 16'd0;
        if ($value$plusargs("HEX=%s", hexname)) $readmemh(hexname, dut.pm);
        f = $fopen("rtl_trace.txt", "w");
        repeat (4) @(posedge clk);
        rst <= 0;
    end
    always @(posedge clk) if (!rst && retire && cnt_ret < nmax) begin
        $fwrite(f, "%03x", pc_o);
        for (k = 0; k < 16; k = k + 1) $fwrite(f, " %04x", dut.rf[k]);
        $fwrite(f, " %0d%0d%0d%0d %04x\n", dut.z, dut.n, dut.c, dut.v, dut.mh);
        cnt_ret = cnt_ret + 1;
        if (cnt_ret == nmax) begin
            for (k = 0; k < 512; k = k + 1) $fwrite(f, "dm%03x %04x\n", k[11:0], dut.dm[k]);
            $fclose(f);
            $display("PASS-DONE %0d instructions", cnt_ret);
            $finish;
        end
    end
    initial begin #50000000; $display("TIMEOUT"); $finish; end
endmodule
