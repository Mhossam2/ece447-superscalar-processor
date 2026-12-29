`timescale 1ns/1ns
// Feeds one vector per cycle: is_mul a b expected. Checks 3 cycles later.
module tb_fpu;
    reg clk = 0, rst = 1, m = 0; reg [31:0] a = 0, b = 0; wire [31:0] y;
    fpu dut (.clk(clk), .rst(rst), .is_mul(m), .a(a), .b(b), .y(y));
    always #5 clk = ~clk;
    reg [103:0] v [0:199999]; reg [31:0] e1, e2; integer n, i, bad = 0;
    initial begin
        if (!$value$plusargs("N=%d", n)) n = 0;
        $readmemh("build/fpu.hex", v, 0, n-1);
        repeat (2) @(negedge clk);
        rst = 0;
        for (i = 0; i < n + 2; i = i + 1) begin
            @(negedge clk);
            if (i < n) begin m = v[i][96]; a = v[i][95:64]; b = v[i][63:32]; end
            @(posedge clk); #1;
            if (i >= 1 && i - 1 < n) ;
            if (i >= 1 && y !== v[i-1][31:0] && i-1 < n) begin
                bad = bad + 1;
                if (bad < 6) $display("BAD %h got %h", v[i-1], y);
            end
        end
        $display("FPU vectors=%0d errors=%0d", n, bad);
        $finish;
    end
endmodule
