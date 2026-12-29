`timescale 1ns/1ns
// Dual-issue in-order superscalar: Fetch(2) -> Decode/Issue -> Execute -> Write-back.
//   POLICY      0 = A (in-order completion), 1 = B (out-of-order completion)
//   ISSUE_WIDTH 1 = scalar reference, 2 = superscalar
//   NUM_ALU     1 or 2 integer ALUs
// Latency (execute cycles): ALU/branch/store 1, load 2, MUL 3, FADD/FMUL 3.
module cpu_ss #(
    parameter POLICY = 0,
    parameter ISSUE_WIDTH = 2,
    parameter NUM_ALU = 2
) (
    input      clk, rst,
    output reg halted
);
    localparam U_ALU = 2'd0, U_LS = 2'd1, U_MUL = 2'd2, U_FP = 2'd3;
    // why an issue slot was not used
    localparam OK = 0, EMPTY = 1, RAW = 2, WAW = 3, ORDER = 4,
               UNIT = 5, BUS = 6, CTRL = 7, DRAIN = 8;

    reg [31:0] imem [0:1023];
    reg [31:0] dmem [0:1023];

    // ---------------- instruction queue (filled by fetch) ----------------
    reg [31:0] pc;
    reg [31:0] q_pc [0:3], q_ins [0:3];
    reg [2:0]  q_cnt;

    // ---------------- decode the two oldest ----------------
    wire [5:0]  d_src1 [0:1], d_src2 [0:1], d_dst [0:1];
    wire [31:0] d_imm [0:1], d_a [0:1], d_b [0:1];
    wire [3:0]  d_op [0:1];
    wire [1:0]  d_unit [0:1];
    wire        d_use1 [0:1], d_use2 [0:1], d_has [0:1], d_ui [0:1], d_re [0:1],
                d_mw [0:1], d_br [0:1], d_jal [0:1], d_halt [0:1], d_fpm [0:1];
    genvar g;
    generate for (g = 0; g < 2; g = g + 1) begin : dec
        decode_ss u (.ins(q_ins[g]), .src1(d_src1[g]), .src2(d_src2[g]), .dst(d_dst[g]),
            .use1(d_use1[g]), .use2(d_use2[g]), .has_dst(d_has[g]), .imm(d_imm[g]),
            .alu_op(d_op[g]), .unit(d_unit[g]), .use_imm(d_ui[g]), .mem_re(d_re[g]),
            .mem_we(d_mw[g]), .is_branch(d_br[g]), .is_jal(d_jal[g]),
            .is_halt(d_halt[g]), .fp_mul(d_fpm[g]));
    end endgenerate

    // ---------------- scoreboard: result-bus calendar ----------------
    // cal[b][k] = the result that completes on bus b, k cycles from now.
    reg        cal_v   [0:1][0:3];
    reg [5:0]  cal_rd  [0:1][0:3];
    reg [2:0]  cal_src [0:1][0:3];   // 0/1 ALU lane, 2 load, 3 MUL, 4 FPU
    reg [31:0] cal_seq [0:1][0:3];   // program order (used by testbench, later ROB)

    // ---------------- issue logic ----------------
    wire       redirect;
    reg        stop;
    reg        iss [0:1];
    reg [3:0]  why [0:1];
    reg [1:0]  lat [0:1];
    reg        bus [0:1];
    reg        war_seen;           // detected, but harmless: see docs
    integer s, b, k;
    reg raw, waw, order, unit_busy, pending, free0, free1;

    always @(*) begin
        for (s = 0; s < 2; s = s + 1) begin
            iss[s] = 0; why[s] = EMPTY; bus[s] = 0;
            lat[s] = (d_unit[s] == U_MUL || d_unit[s] == U_FP) ? 2'd3 :
                     (d_re[s] ? 2'd2 : 2'd1);
        end
        war_seen = 0;
        for (s = 0; s < ISSUE_WIDTH; s = s + 1) begin
            raw = 0; waw = 0; order = 0; pending = 0; unit_busy = 0;
            for (b = 0; b < 2; b = b + 1)
                for (k = 1; k < 4; k = k + 1)
                    if (cal_v[b][k]) begin
                        pending = 1;
                        if (d_use1[s] && d_src1[s] != 0 && cal_rd[b][k] == d_src1[s]) raw = 1;
                        if (d_use2[s] && d_src2[s] != 0 && cal_rd[b][k] == d_src2[s]) raw = 1;
                        if (d_has[s] && cal_rd[b][k] == d_dst[s] && k >= lat[s]) waw = 1;
                        if (POLICY == 0 && k > lat[s]) order = 1;
                    end
            free0 = !cal_v[0][lat[s]];
            free1 = !cal_v[1][lat[s]];
            if (s == 1) begin        // checks against the older one in this group
                if (d_has[0]) begin
                    if (d_use1[1] && d_src1[1] == d_dst[0]) raw = 1;
                    if (d_use2[1] && d_src2[1] == d_dst[0]) raw = 1;
                    if (d_has[1] && d_dst[1] == d_dst[0]) waw = 1;
                    if (lat[0] == lat[1]) begin
                        if (bus[0]) free1 = 0; else free0 = 0;
                    end
                end
                if (POLICY == 0 && lat[1] < lat[0]) order = 1;
                unit_busy = (d_unit[0] == d_unit[1] && d_unit[0] != U_ALU) ||
                            (NUM_ALU == 1 && (d_unit[0] == U_ALU || d_unit[0] == U_MUL)
                                          && (d_unit[1] == U_ALU || d_unit[1] == U_MUL));
                if (d_has[1] && ((d_use1[0] && d_src1[0] == d_dst[1]) ||
                                 (d_use2[0] && d_src2[0] == d_dst[1]))) war_seen = 1;
            end
            bus[s] = !free0;

            if (s >= q_cnt)                                why[s] = EMPTY;
            else if (redirect)                             why[s] = CTRL;
            else if (stop)                                 why[s] = DRAIN;
            else if (s == 1 && (d_br[0] || d_jal[0] || d_halt[0])) why[s] = CTRL;
            else if (s == 1 && !iss[0])                    why[s] = why[0];
            else if (d_halt[s] && (s == 1 || pending))     why[s] = DRAIN;
            else if (raw)                                  why[s] = RAW;
            else if (waw)                                  why[s] = WAW;
            else if (order)                                why[s] = ORDER;
            else if (unit_busy)                            why[s] = UNIT;
            else if (d_has[s] && !free0 && !free1)         why[s] = BUS;
            else begin why[s] = OK; iss[s] = 1; end
        end
    end
    wire [1:0] n_iss = {1'b0, iss[0]} + {1'b0, iss[1]};

    // ---------------- execute stage registers ----------------
    reg        e_v [0:1], e_ui [0:1], e_re [0:1], e_mw [0:1], e_br [0:1],
               e_jal [0:1], e_fpm [0:1];
    reg [31:0] e_pc [0:1], e_a [0:1], e_b [0:1], e_imm [0:1], e_seq [0:1];
    reg [3:0]  e_op [0:1];
    reg [2:0]  e_f3 [0:1];
    reg [1:0]  e_unit [0:1];

    wire [31:0] alu_y [0:1];
    generate for (g = 0; g < 2; g = g + 1) begin : ex
        alu u (.a(e_a[g]), .b(e_ui[g] ? e_imm[g] : e_b[g]), .op(e_op[g]), .y(alu_y[g]));
    end endgenerate
    wire [31:0] res0 = e_jal[0] ? e_pc[0] + 4 : alu_y[0];
    wire [31:0] res1 = e_jal[1] ? e_pc[1] + 4 : alu_y[1];

    // branch unit (only one branch or jal can be in Execute)
    reg        take [0:1];
    integer t;
    always @(*) for (t = 0; t < 2; t = t + 1) begin
        case (e_f3[t])
            3'b000:  take[t] = e_a[t] == e_b[t];
            3'b001:  take[t] = e_a[t] != e_b[t];
            3'b100:  take[t] = $signed(e_a[t]) <  $signed(e_b[t]);
            3'b101:  take[t] = $signed(e_a[t]) >= $signed(e_b[t]);
            default: take[t] = 0;
        endcase
        take[t] = e_v[t] && ((e_br[t] && take[t]) || e_jal[t]);
    end
    assign redirect = take[0] || take[1];
    wire [31:0] target = take[0] ? e_pc[0] + e_imm[0] : e_pc[1] + e_imm[1];

    // load/store unit (one per cycle)
    wire        ls1 = e_v[1] && e_unit[1] == U_LS;
    wire        ls_v = ls1 || (e_v[0] && e_unit[0] == U_LS);
    wire [31:0] ls_addr = ls1 ? e_a[1] + e_imm[1] : e_a[0] + e_imm[0];
    wire [31:0] ls_data = ls1 ? e_b[1] : e_b[0];
    wire        st_v = ls_v && (ls1 ? e_mw[1] : e_mw[0]);
    reg  [31:0] ld_q;

    // multiplier (3 cycles) and FPU (3 cycles), both pipelined
    wire        mu1 = e_v[1] && e_unit[1] == U_MUL;
    reg  [31:0] mul_1, mul_2;
    wire        fp1 = e_v[1] && e_unit[1] == U_FP;
    wire [31:0] fp_y;
    fpu u_fpu (.clk(clk), .rst(rst), .is_mul(fp1 ? e_fpm[1] : e_fpm[0]),
               .a(fp1 ? e_a[1] : e_a[0]), .b(fp1 ? e_b[1] : e_b[0]), .y(fp_y));

    // ---------------- result buses and write-back ----------------
    reg [31:0] rbus [0:1];
    integer u;
    always @(*) for (u = 0; u < 2; u = u + 1)
        case (cal_src[u][0])
            3'd0:    rbus[u] = res0;
            3'd1:    rbus[u] = res1;
            3'd2:    rbus[u] = ld_q;
            3'd3:    rbus[u] = mul_2;
            default: rbus[u] = fp_y;
        endcase

    reg        w_v [0:1];
    reg [5:0]  w_rd [0:1];
    reg [31:0] w_d [0:1], w_seq [0:1];

    wire [31:0] rf_q [0:3];
    regfile_ss rf (.clk(clk), .we0(w_v[0]), .we1(w_v[1]), .wa0(w_rd[0]), .wa1(w_rd[1]),
        .wd0(w_d[0]), .wd1(w_d[1]), .ra0(d_src1[0]), .ra1(d_src2[0]), .ra2(d_src1[1]),
        .ra3(d_src2[1]), .rd0(rf_q[0]), .rd1(rf_q[1]), .rd2(rf_q[2]), .rd3(rf_q[3]));

    // forwarding: result completing now, else register file (write-through)
`define FWD(src, q) ((src) != 0 && cal_v[0][0] && cal_rd[0][0] == (src) ? rbus[0] : \
                     (src) != 0 && cal_v[1][0] && cal_rd[1][0] == (src) ? rbus[1] : (q))
    assign d_a[0] = `FWD(d_src1[0], rf_q[0]);
    assign d_b[0] = `FWD(d_src2[0], rf_q[1]);
    assign d_a[1] = `FWD(d_src1[1], rf_q[2]);
    assign d_b[1] = `FWD(d_src2[1], rf_q[3]);
`undef FWD

    // ---------------- sequential ----------------
    reg [31:0] seq;
    reg        halt_1;
    integer i, j, left;

    always @(posedge clk) begin
        if (rst) begin
            pc <= 0; q_cnt <= 0; stop <= 0; halt_1 <= 0; halted <= 0; seq <= 0;
            for (i = 0; i < 2; i = i + 1) begin
                e_v[i] <= 0; w_v[i] <= 0;
                for (j = 0; j < 4; j = j + 1) cal_v[i][j] <= 0;
            end
        end else if (!halted) begin
            // fetch and queue
            if (redirect) begin
                pc <= target; q_cnt <= 0;
            end else begin
                left = q_cnt - n_iss;
                for (i = 0; i < 4; i = i + 1)
                    if (i < left) begin
                        q_pc[i] <= q_pc[i + n_iss]; q_ins[i] <= q_ins[i + n_iss];
                    end
                if (left <= 2 && !stop) begin
                    q_pc[left]      <= pc;     q_ins[left]      <= imem[pc[11:2]];
                    q_pc[left + 1]  <= pc + 4; q_ins[left + 1]  <= imem[pc[11:2] + 10'd1];
                    q_cnt <= left + 2; pc <= pc + 8;
                end else q_cnt <= left;
            end

            // issue -> execute
            for (i = 0; i < 2; i = i + 1) begin
                e_v[i] <= iss[i];
                e_pc[i] <= q_pc[i]; e_a[i] <= d_a[i]; e_b[i] <= d_b[i];
                e_imm[i] <= d_imm[i]; e_op[i] <= d_op[i]; e_f3[i] <= q_ins[i][14:12];
                e_unit[i] <= d_unit[i]; e_ui[i] <= d_ui[i]; e_re[i] <= d_re[i];
                e_mw[i] <= d_mw[i]; e_br[i] <= d_br[i]; e_jal[i] <= d_jal[i];
                e_fpm[i] <= d_fpm[i]; e_seq[i] <= seq + i;
            end
            seq <= seq + n_iss;

            // calendar: advance one cycle, then book the new results
            for (i = 0; i < 2; i = i + 1) begin
                for (j = 0; j < 3; j = j + 1) begin
                    cal_v[i][j] <= cal_v[i][j+1];     cal_rd[i][j] <= cal_rd[i][j+1];
                    cal_src[i][j] <= cal_src[i][j+1]; cal_seq[i][j] <= cal_seq[i][j+1];
                end
                cal_v[i][3] <= 0;
            end
            for (i = 0; i < 2; i = i + 1)
                if (iss[i] && d_has[i]) begin
                    cal_v[bus[i]][lat[i]-1]   <= 1;
                    cal_rd[bus[i]][lat[i]-1]  <= d_dst[i];
                    cal_src[bus[i]][lat[i]-1] <= (d_unit[i] == U_ALU) ? i :
                                                 (d_unit[i] == U_LS)  ? 3'd2 :
                                                 (d_unit[i] == U_MUL) ? 3'd3 : 3'd4;
                    cal_seq[bus[i]][lat[i]-1] <= seq + i;
                end

            // functional units
            if (ls_v && !st_v) ld_q <= dmem[ls_addr[11:2]];
            if (st_v) dmem[ls_addr[11:2]] <= ls_data;
            mul_1 <= mu1 ? e_a[1] * e_b[1] : e_a[0] * e_b[0];
            mul_2 <= mul_1;

            // result bus -> write-back
            for (i = 0; i < 2; i = i + 1) begin
                w_v[i] <= cal_v[i][0]; w_rd[i] <= cal_rd[i][0];
                w_d[i] <= rbus[i];     w_seq[i] <= cal_seq[i][0];
            end

            // ebreak issues only after everything older has finished
            if (iss[0] && d_halt[0]) begin stop <= 1; halt_1 <= 1; end
            halted <= halt_1;
        end
    end
endmodule
