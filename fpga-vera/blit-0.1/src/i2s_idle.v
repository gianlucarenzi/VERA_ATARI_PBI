//`default_nettype none

// Idle I2S transmitter for the WM8524 CODEC.
//
// blit-0.1 generates no sound, but the CODEC pins stay wired exactly as on
// the VERA module and must keep behaving as before: this module drives the
// same LRCK and BCK as dacif.v of 48.0.1 (BCK = clk/2, LRCK = clk/512, both
// low in reset) and sends digital silence (data always 0).  The CODEC keeps
// seeing a valid, steady clock, as with the original design at rest.
//
// test/run.sh checks the outputs cycle by cycle against the original dacif.v.

module i2s_idle(
    input  wire rst,
    input  wire clk,

    output wire i2s_lrck,
    output wire i2s_bck,
    output wire i2s_data);

    reg [8:0] cnt_r;

    always @(posedge clk or posedge rst) begin
        if (rst) cnt_r <= 9'd0;
        else     cnt_r <= cnt_r + 9'd1;
    end

    assign i2s_bck  = cnt_r[0];
    assign i2s_lrck = cnt_r[8];
    assign i2s_data = 1'b0;

endmodule
