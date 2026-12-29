`timescale 1ns/1ns
// Arithmetic unit. MUL is single-cycle in Milestone 1.
module alu (
    input      [31:0] a, b,
    input      [3:0]  op,
    output reg [31:0] y
);
    always @(*) begin
        case (op)
            4'd0:  y = a + b;
            4'd1:  y = a - b;
            4'd2:  y = a & b;
            4'd3:  y = a | b;
            4'd4:  y = a ^ b;
            4'd5:  y = a << b[4:0];
            4'd6:  y = a >> b[4:0];
            4'd7:  y = $signed(a) >>> b[4:0];
            4'd8:  y = {31'd0, $signed(a) < $signed(b)};
            4'd9:  y = a * b;
            4'd10: y = b;                       // LUI
            default: y = 32'd0;
        endcase
    end
endmodule
