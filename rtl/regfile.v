`timescale 1ns/1ns
// 32 registers, 2 read ports, 1 write port. x0 is always 0.
// A read in the same cycle as a write sees the new value.
module regfile (
    input         clk,
    input         we,
    input  [4:0]  rs1, rs2, rd,
    input  [31:0] wd,
    output [31:0] rd1, rd2
);
    reg [31:0] r [0:31];
    integer i;
    initial for (i = 0; i < 32; i = i + 1) r[i] = 32'd0;

    always @(posedge clk)
        if (we && rd != 0) r[rd] <= wd;

    assign rd1 = (rs1 == 0) ? 32'd0 : (we && rd == rs1) ? wd : r[rs1];
    assign rd2 = (rs2 == 0) ? 32'd0 : (we && rd == rs2) ? wd : r[rs2];
endmodule
