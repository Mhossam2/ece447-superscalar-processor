`timescale 1ns/1ns
// Runs one program on cpu_ss. Logs register writes (R), stores (M), issues (I)
// with +TRACE, and prints performance counters.
module tb_ss;
    parameter POLICY = 0;
    parameter ISSUE_WIDTH = 2;
    parameter NUM_ALU = 2;
    reg clk = 0, rst = 1;
    wire halted;
    reg [1023:0] prog, vcd;
    integer i, cycles = 0, instrs = 0, flushes = 0, war = 0, dual = 0;
    integer lost [0:8];
    integer used [0:3];

    cpu_ss #(.POLICY(POLICY), .ISSUE_WIDTH(ISSUE_WIDTH), .NUM_ALU(NUM_ALU))
        dut (.clk(clk), .rst(rst), .halted(halted));
    always #5 clk = ~clk;

    initial begin
        for (i = 0; i < 1024; i = i + 1) begin dut.imem[i] = 32'h00000013; dut.dmem[i] = 0; end
        for (i = 0; i < 9; i = i + 1) lost[i] = 0;
        for (i = 0; i < 4; i = i + 1) used[i] = 0;
        if (!$value$plusargs("PROG=%s", prog)) begin $display("no +PROG"); $finish; end
        $readmemh(prog, dut.imem);
        if ($value$plusargs("VCD=%s", vcd)) begin $dumpfile(vcd); $dumpvars(0, tb_ss);
            $dumpvars(0, dut.iss[0], dut.iss[1], dut.why[0], dut.why[1], dut.e_v[0], dut.e_v[1],
                      dut.w_v[0], dut.w_v[1], dut.w_rd[0], dut.w_rd[1], dut.w_d[0], dut.w_d[1],
                      dut.cal_v[0][0], dut.cal_v[0][1], dut.cal_v[0][2], dut.cal_v[1][0],
                      dut.cal_v[1][1], dut.cal_v[1][2], dut.cal_rd[0][0], dut.cal_rd[1][0]);
        end
        repeat (2) @(negedge clk);
        rst = 0;
    end

    task wr(input integer p);
        $display("R %0d %08x", dut.w_rd[p], dut.w_d[p]);
    endtask

    always @(negedge clk) if (!rst) begin
        if (halted) begin
            $display("STATS %0d %0d %0d %0d %0d", cycles, instrs, flushes, war, dual);
            $display("LOST %0d %0d %0d %0d %0d %0d %0d %0d", lost[1], lost[2], lost[3],
                     lost[4], lost[5], lost[6], lost[7], lost[8]);
            $display("USED %0d %0d %0d %0d", used[0], used[1], used[2], used[3]);
            $finish;
        end
        cycles = cycles + 1;
        for (i = 0; i < ISSUE_WIDTH; i = i + 1) begin
            if (dut.iss[i]) begin
                instrs = instrs + 1;
                used[dut.d_unit[i]] = used[dut.d_unit[i]] + 1;
                if ($test$plusargs("TRACE"))
                    $display("I %0d %0d %0d %0d %0d %0d", dut.seq + i, dut.q_pc[i] / 4, i,
                             cycles, dut.d_unit[i], dut.lat[i]);
            end else lost[dut.why[i]] = lost[dut.why[i]] + 1;
        end
        if (dut.iss[1]) dual = dual + 1;
        if (dut.iss[1] && dut.war_seen) war = war + 1;
        if (dut.redirect) flushes = flushes + 1;
        // two write-backs in one cycle are logged in program order
        if (dut.w_v[0] && dut.w_v[1] && dut.w_seq[1] < dut.w_seq[0]) begin wr(1); wr(0); end
        else begin
            if (dut.w_v[0]) wr(0);
            if (dut.w_v[1]) wr(1);
        end
        if (dut.st_v) $display("M %0d %08x", dut.ls_addr[11:2], dut.ls_data);
        if (cycles > 200000) begin $display("TIMEOUT"); $finish; end
    end
endmodule
