// i2s_idle must drive LRCK / BCK / DATA exactly like the original dacif.v of
// 48.0.1 does when it has nothing to play (both left_data and right_data 0).
`timescale 1ns/1ps
module tb_i2s_idle;
    reg clk = 0;
    reg rst = 1;
    always #20 clk = !clk;

    wire ref_lrck, ref_bck, ref_data, ref_next;
    wire new_lrck, new_bck, new_data;

    dacif ref_dac(.rst(rst), .clk(clk), .next_sample(ref_next),
        .left_data(24'd0), .right_data(24'd0),
        .i2s_lrck(ref_lrck), .i2s_bck(ref_bck), .i2s_data(ref_data));

    i2s_idle new_dac(.rst(rst), .clk(clk),
        .i2s_lrck(new_lrck), .i2s_bck(new_bck), .i2s_data(new_data));

    integer cycles = 0, errors = 0, lrck_edges = 0;
    reg prev_lrck = 0;

    always @(negedge clk) begin
        if (!rst) begin
            cycles = cycles + 1;
            if ({ref_lrck, ref_bck, ref_data} !== {new_lrck, new_bck, new_data}) begin
                errors = errors + 1;
                if (errors < 5)
                    $display("MISMATCH cycle %0d: ref lrck/bck/data=%b%b%b new=%b%b%b",
                        cycles, ref_lrck, ref_bck, ref_data, new_lrck, new_bck, new_data);
            end
            if (new_lrck !== prev_lrck) lrck_edges = lrck_edges + 1;
            prev_lrck = new_lrck;
        end
    end

    initial begin
        #200 rst = 0;
        #(40 * 20000);
        if (errors == 0 && lrck_edges > 70)
            $display("PASS i2s_idle: %0d cycles identical to dacif.v, %0d LRCK edges", cycles, lrck_edges);
        else
            $display("FAIL i2s_idle: %0d mismatches, %0d LRCK edges in %0d cycles", errors, lrck_edges, cycles);
        $finish;
    end
endmodule
