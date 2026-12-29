`timescale 1ns/1ns
// Integer (0..31) and FP (32..47) registers. 4 read ports, 2 write ports.
// x0 always reads 0. A read in the same cycle as a write sees the new value.
// The scoreboard never lets both write ports target the same register.
module regfile_ss (
    input         clk,
    input         we0, we1,
    input  [5:0]  wa0, wa1,
    input  [31:0] wd0, wd1,
    input  [5:0]  ra0, ra1, ra2, ra3,
    output [31:0] rd0, rd1, rd2, rd3
);
    reg [31:0] r [0:47];
    integer i;
    initial for (i = 0; i < 48; i = i + 1) r[i] = 32'd0;

    always @(posedge clk) begin
        if (we0 && wa0 != 0) r[wa0] <= wd0;
        if (we1 && wa1 != 0) r[wa1] <= wd1;
    end

`define RD(a) ((a) == 0 ? 32'd0 : (we0 && wa0 == (a)) ? wd0 : (we1 && wa1 == (a)) ? wd1 : r[a])
    assign rd0 = `RD(ra0);
    assign rd1 = `RD(ra1);
    assign rd2 = `RD(ra2);
    assign rd3 = `RD(ra3);
`undef RD
endmodule
