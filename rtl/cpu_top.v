`timescale 1ns/1ns
// Unified top-level wrapper selecting the issue/completion policy by parameter:
//   POLICY = 0 : Policy A (in-order issue, in-order completion)
//   POLICY = 1 : Policy B (in-order issue, out-of-order completion)
//   POLICY = 2 : Policy C (out-of-order issue with renaming & ROB, in-order commit)
module cpu_top #(
    parameter POLICY      = 2,
    parameter ISSUE_WIDTH = 2,
    parameter NUM_ALU     = 2,
    parameter WIN_SIZE    = 16,
    parameter BTFNT       = 0
) (
    input  clk, rst,
    output halted
);
    generate
        if (POLICY == 2) begin : g_ooo
            cpu_ooo #(.ISSUE_WIDTH(ISSUE_WIDTH), .NUM_ALU(NUM_ALU), .WIN_SIZE(WIN_SIZE), .BTFNT(BTFNT))
                u (.clk(clk), .rst(rst), .halted(halted));
        end else begin : g_inorder
            cpu_ss #(.POLICY(POLICY), .ISSUE_WIDTH(ISSUE_WIDTH), .NUM_ALU(NUM_ALU))
                u (.clk(clk), .rst(rst), .halted(halted));
        end
    endgenerate
endmodule
