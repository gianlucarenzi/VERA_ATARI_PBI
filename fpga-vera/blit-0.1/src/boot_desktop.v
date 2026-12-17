// boot_desktop.v - paints the power-on desktop: a 50% gray (the Apple System 6/7 desktop
// pattern) on the 640x480 1 bpp bitmap at VRAM $0000-$95FF, using the blitter.
//
// After reset this module plays the same writes a CPU would make through the blitter window
// ($1B index, $1C data, $1D go), then waits for the blitter:
//   blit 1: 240 rows, every second row (DPITCH = 160 bytes) from row 0, constant byte $AA
//   blit 2: the same from row 1, constant byte $55
// so that pixel (x, y) is set when x + y is even: a checkerboard, which the eye sees as gray.
// The blitter registers keep their values between blits, so the second blit only changes DST
// and K.  It takes about 2.4 ms, less than a frame.
//
//   active   high from reset until the desktop is done.  The top ORs it into the BUSY bit of
//            $1D (a CPU that polls BUSY waits for the desktop), ignores CPU writes to the
//            blitter window and does not raise the blit-done interrupt for these two blits.
//   finish   one-clock pulse at the end: the top then turns layer 0 and the VGA output on
//            (unless the CPU already wrote DC_VIDEO), so the screen never shows the RAM
//            garbage of the power-up.
module boot_desktop(
    input  wire       clk,
    input  wire       rst,
    input  wire       blt_busy,        // BUSY of the blitter

    output reg        wr,              // write to the blitter window, one clock
    output reg  [4:0] addr,
    output reg  [7:0] data,
    output reg        active,
    output reg        finish);

    // the 19 values of blitter registers 00-12 for the first blit
    function [7:0] regval(input [4:0] i);
        case (i)
            5'd0, 5'd1, 5'd2: regval = 8'h00;     // DST = 0
            5'd3:             regval = 8'h00;     // DBIT
            5'd4, 5'd5, 5'd6, 5'd7: regval = 8'h00;   // SRC, SBIT (not used by a constant fill)
            5'd8:             regval = 8'hA0;     // DPITCH = 160: every second row
            5'd9:             regval = 8'h00;
            5'd10, 5'd11:     regval = 8'h00;     // SPITCH
            5'd12:            regval = 8'h7F;     // WM1 = 639 (640 pixels)
            5'd13:            regval = 8'h02;
            5'd14:            regval = 8'hEF;     // HM1 = 239 (240 rows)
            5'd15:            regval = 8'h00;
            5'd16:            regval = 8'h0C;     // ROP = copy
            5'd17:            regval = 8'h00;     // MODE = constant byte
            default:          regval = 8'hAA;     // K
        endcase
    endfunction

    localparam S_REGS  = 3'd0,   // write the registers of one blit, one write every 2 clocks
               S_SETTLE = 3'd1,  // GO written: wait until the blitter has taken it
               S_WAIT  = 3'd2,   // wait for the blitter to be idle
               S_DONE  = 3'd3;

    reg [2:0] state_r;
    reg       second_r;          // the second blit
    reg [4:0] step_r;
    reg       gap_r;             // every other clock is a pause
    reg [2:0] settle_r;

    // the writes of one blit: step 0 = index 0, steps 1-19 = registers 00-12, step 20 = GO.
    // The second blit: step 0 = index 0, 1 = DST low, 2 = index $12, 3 = K, 4 = GO.
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state_r  <= S_REGS;
            second_r <= 1'b0;
            step_r   <= 5'd0;
            gap_r    <= 1'b0;
            settle_r <= 3'd0;
            wr       <= 1'b0;
            addr     <= 5'd0;
            data     <= 8'd0;
            active   <= 1'b1;
            finish   <= 1'b0;
        end else begin
            wr     <= 1'b0;
            finish <= 1'b0;
            case (state_r)
                S_REGS: begin
                    gap_r <= !gap_r;
                    if (gap_r) begin
                        wr     <= 1'b1;
                        step_r <= step_r + 5'd1;
                        if (!second_r) begin
                            if (step_r == 5'd0)       begin addr <= 5'h1B; data <= 8'h00; end
                            else if (step_r == 5'd20) begin addr <= 5'h1D; data <= 8'h01; end
                            else                      begin addr <= 5'h1C; data <= regval(step_r - 5'd1); end
                            if (step_r == 5'd20) begin state_r <= S_SETTLE; settle_r <= 3'd0; end
                        end else begin
                            case (step_r)
                                5'd0:    begin addr <= 5'h1B; data <= 8'h00; end
                                5'd1:    begin addr <= 5'h1C; data <= 8'h50; end   // DST = 80: row 1
                                5'd2:    begin addr <= 5'h1B; data <= 8'h12; end
                                5'd3:    begin addr <= 5'h1C; data <= 8'h55; end   // K
                                default: begin addr <= 5'h1D; data <= 8'h01; end   // GO
                            endcase
                            if (step_r == 5'd4) begin state_r <= S_SETTLE; settle_r <= 3'd0; end
                        end
                    end
                end

                // BUSY rises a few clocks after GO: do not look at it before
                S_SETTLE: begin
                    settle_r <= settle_r + 3'd1;
                    if (settle_r == 3'd5) state_r <= S_WAIT;
                end

                S_WAIT: begin
                    if (!blt_busy) begin
                        if (!second_r) begin
                            second_r <= 1'b1;
                            step_r   <= 5'd0;
                            gap_r    <= 1'b0;
                            state_r  <= S_REGS;
                        end else begin
                            state_r <= S_DONE;
                            finish  <= 1'b1;
                        end
                    end
                end

                S_DONE: active <= 1'b0;
            endcase
        end
    end
endmodule
