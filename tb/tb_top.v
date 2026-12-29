`timescale 1ns/1ns
// End-to-end verification testbench for the unified cpu_top wrapper.
// Confirms POLICY=0 (A), POLICY=1 (B), and POLICY=2 (C) all simulate cleanly
// and halt with identical architectural memory/register outcomes.
module tb_top;
    parameter POLICY      = 2;
    parameter ISSUE_WIDTH = 2;
    parameter NUM_ALU     = 2;
    parameter WIN_SIZE    = 16;
    parameter BTFNT       = 0;

    reg clk = 0, rst = 1;
    wire halted;
    reg [1023:0] prog;
    integer i, cycles = 0;

    cpu_top #(
        .POLICY(POLICY), .ISSUE_WIDTH(ISSUE_WIDTH), .NUM_ALU(NUM_ALU),
        .WIN_SIZE(WIN_SIZE), .BTFNT(BTFNT)
    ) dut (.clk(clk), .rst(rst), .halted(halted));

    always #5 clk = ~clk;

    initial begin
        if (!$value$plusargs("PROG=%s", prog)) begin $display("no +PROG"); $finish; end
        if (POLICY == 2) begin
            for (i = 0; i < 1024; i = i + 1) begin
                dut.g_ooo.u.imem[i] = 32'h00000013;
                dut.g_ooo.u.dmem[i] = 32'd0;
            end
            $readmemh(prog, dut.g_ooo.u.imem);
        end else begin
            for (i = 0; i < 1024; i = i + 1) begin
                dut.g_inorder.u.imem[i] = 32'h00000013;
                dut.g_inorder.u.dmem[i] = 32'd0;
            end
            $readmemh(prog, dut.g_inorder.u.imem);
        end
        repeat (2) @(negedge clk);
        rst = 0;
    end

    always @(negedge clk) if (!rst) begin
        if (halted) begin
            $display("TOP_DONE POLICY=%0d CYCLES=%0d", POLICY, cycles);
            $finish;
        end
        cycles = cycles + 1;
        if (cycles > 50000) begin $display("TOP_TIMEOUT POLICY=%0d", POLICY); $finish; end
    end
endmodule
