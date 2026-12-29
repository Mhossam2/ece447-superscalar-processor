`timescale 1ns/1ns
// Runs one program (+PROG=file.hex), logs every write, prints counters.
module tb_cpu;
    reg clk = 0, rst = 1;
    wire halted;
    reg [1023:0] prog;
    integer i, cycles = 0, instrs = 0, stalls = 0, flushes = 0;

    cpu dut (.clk(clk), .rst(rst), .halted(halted));
    always #5 clk = ~clk;

    initial begin
        for (i = 0; i < 1024; i = i + 1) begin
            dut.imem[i] = 32'h00000013;   // NOP
            dut.dmem[i] = 0;
        end
        if (!$value$plusargs("PROG=%s", prog)) begin $display("no +PROG"); $finish; end
        $readmemh(prog, dut.imem);
        if ($test$plusargs("WAVES")) begin $dumpfile("wave.vcd"); $dumpvars(0, tb_cpu); end
        repeat (2) @(negedge clk);
        rst = 0;
    end

    // Sample in the middle of the cycle, when signals are stable.
    always @(negedge clk) if (!rst) begin
        if (halted) begin
            $display("STATS %0d %0d %0d %0d", cycles, instrs, stalls, flushes);
            $finish;
        end
        cycles = cycles + 1;
        if (dut.mw_v) instrs = instrs + 1;
        if (dut.load_use && !dut.redirect) stalls = stalls + 1;
        if (dut.redirect) flushes = flushes + 1;
        if (dut.wb_we && dut.mw_rd != 0) $display("R %0d %08x", dut.mw_rd, dut.mw_res);
        if (dut.em_v && dut.em_mwe) $display("M %0d %08x", dut.em_res[11:2], dut.em_sdata);
        if (cycles > 200000) begin $display("TIMEOUT"); $finish; end
    end
endmodule
