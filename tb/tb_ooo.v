`timescale 1ns/1ns
// Testbench for cpu_ooo (Policy C: renaming + instruction window + ROB).
// Logs committed register writes (R), committed stores (M), optional +TRACE
// (issue cycle per instruction), optional +RENAME (physical register renames),
// optional +VCD=file.vcd, and performance counters.
module tb_ooo;
    parameter ISSUE_WIDTH = 2;
    parameter NUM_ALU     = 2;
    parameter WIN_SIZE    = 16;
    parameter BTFNT       = 0;

    reg clk = 0, rst = 1;
    wire halted;
    reg [1023:0] prog, vcd;
    integer i, cycles = 0, instrs = 0, flushes = 0, dual_iss = 0, dual_cm = 0;
    integer waw_rm = 0, war_rm = 0, full_stalls = 0;
    integer lost [0:4];
    integer used [0:3];
    reg [4:0] wi;
    reg [4:0] ridx;

    cpu_ooo #(.ISSUE_WIDTH(ISSUE_WIDTH), .NUM_ALU(NUM_ALU), .WIN_SIZE(WIN_SIZE), .BTFNT(BTFNT))
        dut (.clk(clk), .rst(rst), .halted(halted));
    always #5 clk = ~clk;

    initial begin
        for (i = 0; i < 1024; i = i + 1) begin
            dut.imem[i] = 32'h00000013;
            dut.dmem[i] = 32'd0;
        end
        for (i = 0; i < 5; i = i + 1) lost[i] = 0;
        for (i = 0; i < 4; i = i + 1) used[i] = 0;
        if (!$value$plusargs("PROG=%s", prog)) begin $display("no +PROG"); $finish; end
        $readmemh(prog, dut.imem);
        if ($value$plusargs("VCD=%s", vcd)) begin
            $dumpfile(vcd);
            $dumpvars(0, tb_ooo);
            $dumpvars(0, dut.sel_v[0], dut.sel_v[1], dut.cm_v[0], dut.cm_v[1],
                      dut.disp_ok[0], dut.disp_ok[1], dut.dp_oldp[0], dut.dp_newp[0],
                      dut.dp_oldp[1], dut.dp_newp[1], dut.cdb_v[0], dut.cdb_v[1],
                      dut.cdb_p[0], dut.cdb_p[1]);
        end
        repeat (2) @(negedge clk);
        rst = 0;
    end

    always @(negedge clk) if (!rst) begin
        if (halted) begin
            $display("STATS %0d %0d %0d %0d %0d %0d %0d",
                     cycles, instrs, flushes, waw_rm, war_rm, dual_iss, dual_cm);
            $display("LOST %0d %0d %0d %0d", lost[1], lost[2], lost[3], lost[4]);
            $display("USED %0d %0d %0d %0d", used[0], used[1], used[2], used[3]);
            $finish;
        end
        cycles = cycles + 1;

        // Dispatch telemetry + optional rename trace
        for (i = 0; i < ISSUE_WIDTH; i = i + 1) begin
            if (dut.disp_ok[i]) begin
                if (dut.dp_waw_rm[i]) waw_rm = waw_rm + 1;
                if (dut.dp_war_rm[i]) war_rm = war_rm + 1;
                if ($test$plusargs("RENAME") && dut.d_has[i])
                    $display("REN %0d %0d %0d %0d %0d %0d %0d",
                             cycles, dut.q_pc[i] / 4, dut.d_dst[i], dut.dp_oldp[i],
                             dut.dp_newp[i], dut.dp_waw_rm[i], dut.dp_war_rm[i]);
            end else begin
                lost[dut.disp_why[i]] = lost[dut.disp_why[i]] + 1;
            end
        end

        // Issue telemetry (out-of-order from window)
        for (i = 0; i < ISSUE_WIDTH; i = i + 1) if (dut.sel_v[i]) begin
            wi = dut.sel_widx[i];
            used[dut.win_unit[wi]] = used[dut.win_unit[wi]] + 1;
            if ($test$plusargs("TRACE"))
                $display("I %0d %0d %0d %0d %0d",
                         dut.win_pc[wi] / 4, i, cycles, dut.win_unit[wi], dut.sel_lat[i]);
        end
        if (dut.sel_v[0] && dut.sel_v[1]) dual_iss = dual_iss + 1;

        // Commit logging (strictly in program order!)
        for (i = 0; i < 2; i = i + 1) if (dut.cm_v[i]) begin
            ridx = (i == 0) ? dut.h0 : dut.h1;
            instrs = instrs + 1;
            if (dut.rob_has_dst[ridx])
                $display("R %0d %08x", dut.rob_arch[ridx], dut.rob_val[ridx]);
            if (dut.rob_is_sw[ridx])
                $display("M %0d %08x", dut.rob_saddr[ridx][11:2], dut.rob_sdata[ridx]);
        end
        if (dut.cm_v[0] && dut.cm_v[1]) dual_cm = dual_cm + 1;
        if (dut.cm_flush) flushes = flushes + 1;

        if (cycles > 200000) begin $display("TIMEOUT"); $finish; end
    end
endmodule
