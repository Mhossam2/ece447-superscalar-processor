`timescale 1ns/1ns
// Policy C: 2-way out-of-order superscalar with explicit register renaming,
// instruction window (wakeup + oldest-first select), and reorder buffer (in-order commit).
//
// Architectural registers (6-bit): 0..31 = x0..x31 (x0 hardwired 0), 32..47 = f0..f15.
// Physical registers: 0..47 initially hold committed arch state; 48..95 form the free pool.
//
// Functional-unit latencies (execute cycles): ALU/branch/store 1, load 2, MUL 3, FADD/FMUL 3.
module cpu_ooo #(
    parameter ISSUE_WIDTH = 2,
    parameter NUM_ALU     = 2,
    parameter WIN_SIZE    = 16,
    parameter ROB_SIZE    = 32,
    parameter N_ARCH      = 48,
    parameter N_PHYS      = 96,
    parameter BTFNT       = 0     // 0 = predict not-taken, 1 = backward-taken/forward-not-taken
) (
    input      clk, rst,
    output reg halted
);
    localparam U_ALU   = 2'd0, U_LS = 2'd1, U_MUL = 2'd2, U_FP = 2'd3;
    localparam N_FREE  = N_PHYS - N_ARCH;   // 48 speculative physical registers
    localparam FL_SIZE = 64;                // power of 2 >= N_FREE (16 guard slots)
    localparam ROB_W   = 5;                 // log2(ROB_SIZE = 32)
    localparam FL_W    = 6;                 // log2(FL_SIZE = 64)
    localparam P_W     = 7;                 // ceil(log2(N_PHYS = 96))

    // Stall/status codes for dispatch telemetry
    localparam OK = 0, EMPTY = 1, FULL = 2, CTRL = 3, DRAIN = 4;

    reg [31:0] imem [0:1023];
    reg [31:0] dmem [0:1023];

    // ---------------- fetch + 4-entry instruction queue ----------------
    reg [31:0] pc;
    reg [31:0] q_pc [0:3], q_ins [0:3];
    reg        q_pred [0:3];
    reg [2:0]  q_cnt;
    reg        stop_fetch, stop_disp;

    wire [31:0] f_ins0 = imem[pc[11:2]];
    wire [31:0] f_ins1 = imem[pc[11:2] + 10'd1];
    wire [31:0] f_immb0 = {{19{f_ins0[31]}}, f_ins0[31], f_ins0[7], f_ins0[30:25], f_ins0[11:8], 1'b0};
    wire [31:0] f_immb1 = {{19{f_ins1[31]}}, f_ins1[31], f_ins1[7], f_ins1[30:25], f_ins1[11:8], 1'b0};
    wire        f_bt0 = (BTFNT != 0) && (f_ins0[6:0] == 7'b1100011) && f_ins0[31];
    wire        f_bt1 = (BTFNT != 0) && (f_ins1[6:0] == 7'b1100011) && f_ins1[31];

    // ---------------- decode the two oldest ----------------
    wire [5:0]  d_src1 [0:1], d_src2 [0:1], d_dst [0:1];
    wire [31:0] d_imm  [0:1];
    wire [3:0]  d_op   [0:1];
    wire [1:0]  d_unit [0:1];
    wire        d_use1 [0:1], d_use2 [0:1], d_has [0:1], d_ui [0:1], d_re [0:1],
                d_mw   [0:1], d_br   [0:1], d_jal [0:1], d_halt [0:1], d_fpm [0:1];
    genvar g;
    generate for (g = 0; g < 2; g = g + 1) begin : dec
        decode_ss u (.ins(q_ins[g]), .src1(d_src1[g]), .src2(d_src2[g]), .dst(d_dst[g]),
            .use1(d_use1[g]), .use2(d_use2[g]), .has_dst(d_has[g]), .imm(d_imm[g]),
            .alu_op(d_op[g]), .unit(d_unit[g]), .use_imm(d_ui[g]), .mem_re(d_re[g]),
            .mem_we(d_mw[g]), .is_branch(d_br[g]), .is_jal(d_jal[g]),
            .is_halt(d_halt[g]), .fp_mul(d_fpm[g]));
    end endgenerate

    // ---------------- rename tables, physical register file, free list ----------------
    reg [P_W-1:0] spec_rat [0:N_ARCH-1];
    reg [P_W-1:0] arch_rat [0:N_ARCH-1];
    reg [31:0]    phys_val [0:N_PHYS-1];
    reg           phys_rdy [0:N_PHYS-1];

    // Circular free list. Invariant: (fl_tail - arch_fl_head) % FL_SIZE == N_FREE.
    // On branch misprediction flush, restoring fl_head <= new_arch_fl_head and
    // fl_cnt <= N_FREE recovers every speculative physical register in 1 cycle.
    reg [P_W-1:0] fl_mem [0:FL_SIZE-1];
    reg [FL_W-1:0] fl_head, fl_tail, arch_fl_head;
    reg [6:0]      fl_cnt;

    // ---------------- reorder buffer (ROB) ----------------
    reg            rob_done    [0:ROB_SIZE-1];
    reg            rob_has_dst [0:ROB_SIZE-1];
    reg [5:0]      rob_arch    [0:ROB_SIZE-1];
    reg [P_W-1:0]  rob_pdst    [0:ROB_SIZE-1];
    reg [P_W-1:0]  rob_oldp    [0:ROB_SIZE-1];
    reg [31:0]     rob_val     [0:ROB_SIZE-1];
    reg            rob_is_sw   [0:ROB_SIZE-1];
    reg [31:0]     rob_saddr   [0:ROB_SIZE-1];
    reg [31:0]     rob_sdata   [0:ROB_SIZE-1];
    reg            rob_is_br   [0:ROB_SIZE-1];
    reg            rob_is_jal  [0:ROB_SIZE-1];
    reg            rob_mispred [0:ROB_SIZE-1];
    reg [31:0]     rob_target  [0:ROB_SIZE-1];
    reg            rob_is_halt [0:ROB_SIZE-1];
    reg [31:0]     rob_pc      [0:ROB_SIZE-1];
    reg [ROB_W-1:0] rob_head, rob_tail;
    reg [5:0]       rob_cnt;

    // ---------------- instruction window (reservation stations) ----------------
    reg            win_v     [0:WIN_SIZE-1];
    reg [ROB_W-1:0] win_rob  [0:WIN_SIZE-1];
    reg [3:0]      win_op    [0:WIN_SIZE-1];
    reg [2:0]      win_f3    [0:WIN_SIZE-1];
    reg [1:0]      win_unit  [0:WIN_SIZE-1];
    reg [31:0]     win_imm   [0:WIN_SIZE-1];
    reg [31:0]     win_pc    [0:WIN_SIZE-1];
    reg            win_ui    [0:WIN_SIZE-1];
    reg            win_re    [0:WIN_SIZE-1];
    reg            win_mw    [0:WIN_SIZE-1];
    reg            win_br    [0:WIN_SIZE-1];
    reg            win_jal   [0:WIN_SIZE-1];
    reg            win_pred  [0:WIN_SIZE-1];
    reg            win_fpm   [0:WIN_SIZE-1];
    reg            win_has   [0:WIN_SIZE-1];
    reg [P_W-1:0]  win_pdst  [0:WIN_SIZE-1];
    reg [P_W-1:0]  win_ps1   [0:WIN_SIZE-1];
    reg [P_W-1:0]  win_ps2   [0:WIN_SIZE-1];
    reg            win_rdy1  [0:WIN_SIZE-1];
    reg            win_rdy2  [0:WIN_SIZE-1];
    reg [31:0]     win_v1    [0:WIN_SIZE-1];
    reg [31:0]     win_v2    [0:WIN_SIZE-1];

    // ---------------- result-bus calendar (2 CDB buses) ----------------
    // cal[b][k] = register result completing on bus b, k cycles from now.
    reg            cal_v    [0:1][0:3];
    reg [P_W-1:0]  cal_pdst [0:1][0:3];
    reg [ROB_W-1:0] cal_rob [0:1][0:3];
    reg [2:0]      cal_src  [0:1][0:3];   // 0/1 ALU lane, 2 load, 3 MUL, 4 FPU

    // ---------------- execute stage registers ----------------
    reg            e_v    [0:1], e_ui [0:1], e_re [0:1], e_mw [0:1],
                   e_br   [0:1], e_jal [0:1], e_pred [0:1], e_fpm [0:1], e_has [0:1];
    reg [31:0]     e_pc   [0:1], e_a  [0:1], e_b  [0:1], e_imm [0:1];
    reg [3:0]      e_op   [0:1];
    reg [2:0]      e_f3   [0:1];
    reg [1:0]      e_unit [0:1];
    reg [ROB_W-1:0] e_rob [0:1];

    wire [31:0] alu_y [0:1];
    generate for (g = 0; g < 2; g = g + 1) begin : ex
        alu u (.a(e_a[g]), .b(e_ui[g] ? e_imm[g] : e_b[g]), .op(e_op[g]), .y(alu_y[g]));
    end endgenerate
    wire [31:0] res0 = e_jal[0] ? e_pc[0] + 4 : alu_y[0];
    wire [31:0] res1 = e_jal[1] ? e_pc[1] + 4 : alu_y[1];

    reg take [0:1];
    integer t;
    always @(*) for (t = 0; t < 2; t = t + 1) begin
        case (e_f3[t])
            3'b000:  take[t] = (e_a[t] == e_b[t]);
            3'b001:  take[t] = (e_a[t] != e_b[t]);
            3'b100:  take[t] = ($signed(e_a[t]) <  $signed(e_b[t]));
            3'b101:  take[t] = ($signed(e_a[t]) >= $signed(e_b[t]));
            default: take[t] = 1'b0;
        endcase
        take[t] = e_v[t] && ((e_br[t] && take[t]) || e_jal[t]);
    end

    // Load/store unit (1 per cycle; stores record address/data in ROB until commit)
    wire        ls1     = e_v[1] && e_unit[1] == U_LS;
    wire        ls_v    = ls1 || (e_v[0] && e_unit[0] == U_LS);
    wire        ls_is_st = ls1 ? e_mw[1] : e_mw[0];
    wire [31:0] ls_addr = ls1 ? (e_a[1] + e_imm[1]) : (e_a[0] + e_imm[0]);
    wire [31:0] ls_data = ls1 ? e_b[1] : e_b[0];
    wire [ROB_W-1:0] ls_rob = ls1 ? e_rob[1] : e_rob[0];
    reg  [31:0] ld_q;

    // Multiplier (3 cycles) and FPU (3 cycles), both pipelined
    wire        mu1 = e_v[1] && e_unit[1] == U_MUL;
    reg  [31:0] mul_1, mul_2;
    wire        fp1 = e_v[1] && e_unit[1] == U_FP;
    wire [31:0] fp_y;
    fpu u_fpu (.clk(clk), .rst(rst), .is_mul(fp1 ? e_fpm[1] : e_fpm[0]),
               .a(fp1 ? e_a[1] : e_a[0]), .b(fp1 ? e_b[1] : e_b[0]), .y(fp_y));

    // ---------------- common data buses (CDB) completing this cycle ----------------
    reg        cdb_v   [0:1];
    reg [P_W-1:0] cdb_p [0:1];
    reg [31:0] cdb_d   [0:1];
    reg [ROB_W-1:0] cdb_rob [0:1];
    integer u;
    always @(*) for (u = 0; u < 2; u = u + 1) begin
        cdb_v[u]   = cal_v[u][0];
        cdb_p[u]   = cal_pdst[u][0];
        cdb_rob[u] = cal_rob[u][0];
        case (cal_src[u][0])
            3'd0:    cdb_d[u] = res0;
            3'd1:    cdb_d[u] = res1;
            3'd2:    cdb_d[u] = ld_q;
            3'd3:    cdb_d[u] = mul_2;
            default: cdb_d[u] = fp_y;
        endcase
    end

    // ---------------- combinational commit decision ----------------
    reg            cm_v     [0:1];
    reg            cm_halt, cm_flush;
    reg [31:0]     cm_target;
    reg [1:0]      n_cm, n_cm_free;
    wire [ROB_W-1:0] h0 = rob_head;
    wire [ROB_W-1:0] h1 = rob_head + 5'd1;

    always @(*) begin
        cm_v[0] = 0; cm_v[1] = 0;
        cm_halt = 0; cm_flush = 0; cm_target = 0;
        n_cm = 0; n_cm_free = 0;
        if (rob_cnt >= 6'd1 && rob_done[h0]) begin
            cm_v[0] = 1; n_cm = 2'd1;
            if (rob_has_dst[h0]) n_cm_free = 2'd1;
            if (rob_is_halt[h0]) begin
                cm_halt = 1;
            end else if (rob_mispred[h0]) begin
                cm_flush = 1;
                cm_target = rob_target[h0];
            end else if (ISSUE_WIDTH >= 2 && rob_cnt >= 6'd2 && rob_done[h1] &&
                         !(rob_is_sw[h0] && rob_is_sw[h1])) begin
                cm_v[1] = 1; n_cm = 2'd2;
                if (rob_has_dst[h1]) n_cm_free = n_cm_free + 2'd1;
                if (rob_is_halt[h1]) begin
                    cm_halt = 1;
                end else if (rob_mispred[h1]) begin
                    cm_flush = 1;
                    cm_target = rob_target[h1];
                end
            end
        end
    end

    // ---------------- combinational dispatch (decode + rename + allocate) ----------------
    reg            disp_ok   [0:1];
    reg [2:0]      disp_why  [0:1];
    reg [P_W-1:0]  dp_ps1    [0:1], dp_ps2 [0:1], dp_newp [0:1], dp_oldp [0:1];
    reg            dp_rdy1   [0:1], dp_rdy2 [0:1];
    reg [31:0]     dp_v1     [0:1], dp_v2 [0:1];
    reg [4:0]      dp_widx   [0:1];
    reg            dp_waw_rm [0:1], dp_war_rm [0:1]; // telemetry: false deps removed by renaming
    reg [1:0]      n_disp, n_alloc;

    integer s, w, fl_used, rob_used, win_used, win_free_i;
    reg found_w, halt_seen, blocked, older_w;
    reg [FL_W-1:0] fl_idx_tmp;
    reg [4:0] free_w0, free_w1;
    integer n_free_w;

    always @(*) begin
        // find up to 2 free window slots
        n_free_w = 0; free_w0 = 0; free_w1 = 0;
        for (w = 0; w < WIN_SIZE; w = w + 1)
            if (!win_v[w]) begin
                if (n_free_w == 0) free_w0 = w[4:0];
                else if (n_free_w == 1) free_w1 = w[4:0];
                n_free_w = n_free_w + 1;
            end

        n_disp = 0; n_alloc = 0;
        fl_used = 0; rob_used = 0; win_used = 0;
        halt_seen = 0; blocked = 0;
        for (s = 0; s < 2; s = s + 1) begin
            disp_ok[s] = 0; disp_why[s] = EMPTY;
            dp_ps1[s] = 0; dp_ps2[s] = 0; dp_newp[s] = 0; dp_oldp[s] = 0;
            dp_rdy1[s] = 1; dp_rdy2[s] = 1; dp_v1[s] = 0; dp_v2[s] = 0;
            dp_widx[s] = (s == 0) ? free_w0 : free_w1;
            dp_waw_rm[s] = 0; dp_war_rm[s] = 0;
        end

        for (s = 0; s < ISSUE_WIDTH; s = s + 1) begin
            if (cm_flush || stop_disp || halt_seen) begin
                disp_why[s] = cm_flush ? CTRL : DRAIN;
                blocked = 1;
            end else if (s >= q_cnt) begin
                disp_why[s] = EMPTY;
                blocked = 1;
            end else if (blocked) begin
                disp_why[s] = disp_why[0];
            end else if ((rob_cnt + rob_used >= ROB_SIZE) ||
                         (!d_halt[s] && (win_used >= n_free_w)) ||
                         (d_has[s] && (fl_cnt <= fl_used))) begin
                disp_why[s] = FULL;
                blocked = 1;
            end else begin
                disp_ok[s] = 1;
                disp_why[s] = OK;
                rob_used = rob_used + 1;
                if (!d_halt[s]) win_used = win_used + 1;
                if (d_halt[s]) halt_seen = 1;

                // Source register rename lookup (slot 1 bypasses slot 0's new pdst)
                dp_ps1[s] = (s == 1 && disp_ok[0] && d_has[0] && d_dst[0] == d_src1[1])
                            ? dp_newp[0] : spec_rat[d_src1[s]];
                dp_ps2[s] = (s == 1 && disp_ok[0] && d_has[0] && d_dst[0] == d_src2[1])
                            ? dp_newp[0] : spec_rat[d_src2[s]];

                // Operand read + CDB bypass
                if (d_use1[s]) begin
                    if (s == 1 && disp_ok[0] && d_has[0] && d_dst[0] == d_src1[1]) begin
                        dp_rdy1[s] = 0; dp_v1[s] = 0;
                    end else if (cdb_v[0] && cdb_p[0] == dp_ps1[s]) begin
                        dp_rdy1[s] = 1; dp_v1[s] = cdb_d[0];
                    end else if (cdb_v[1] && cdb_p[1] == dp_ps1[s]) begin
                        dp_rdy1[s] = 1; dp_v1[s] = cdb_d[1];
                    end else begin
                        dp_rdy1[s] = phys_rdy[dp_ps1[s]];
                        dp_v1[s]   = phys_val[dp_ps1[s]];
                    end
                end
                if (d_use2[s]) begin
                    if (s == 1 && disp_ok[0] && d_has[0] && d_dst[0] == d_src2[1]) begin
                        dp_rdy2[s] = 0; dp_v2[s] = 0;
                    end else if (cdb_v[0] && cdb_p[0] == dp_ps2[s]) begin
                        dp_rdy2[s] = 1; dp_v2[s] = cdb_d[0];
                    end else if (cdb_v[1] && cdb_p[1] == dp_ps2[s]) begin
                        dp_rdy2[s] = 1; dp_v2[s] = cdb_d[1];
                    end else begin
                        dp_rdy2[s] = phys_rdy[dp_ps2[s]];
                        dp_v2[s]   = phys_val[dp_ps2[s]];
                    end
                end

                // Destination register allocation from free list
                if (d_has[s]) begin
                    dp_oldp[s] = (s == 1 && disp_ok[0] && d_has[0] && d_dst[0] == d_dst[1])
                                 ? dp_newp[0] : spec_rat[d_dst[s]];
                    fl_idx_tmp = fl_head + fl_used[FL_W-1:0];
                    dp_newp[s] = fl_mem[fl_idx_tmp];
                    fl_used = fl_used + 1;

                    // Telemetry: count WAW / WAR hazards neutralized by renaming
                    if (!phys_rdy[dp_oldp[s]] ||
                        (s == 1 && disp_ok[0] && d_has[0] && d_dst[0] == d_dst[1]))
                        dp_waw_rm[s] = 1;
                    older_w = (s == 1 && disp_ok[0] &&
                               ((d_use1[0] && d_src1[0] == d_dst[1]) ||
                                (d_use2[0] && d_src2[0] == d_dst[1])));
                    for (w = 0; w < WIN_SIZE; w = w + 1)
                        if (win_v[w] && ((win_ps1[w] == dp_oldp[s]) || (win_ps2[w] == dp_oldp[s])))
                            older_w = 1;
                    if (older_w) dp_war_rm[s] = 1;
                end

                n_disp = n_disp + 2'd1;
                if (d_has[s]) n_alloc = n_alloc + 2'd1;
            end
        end
    end

    // ---------------- wakeup + oldest-first select (out-of-order issue) ----------------
    reg            sel_v    [0:1];
    reg [4:0]      sel_widx [0:1];
    reg [1:0]      sel_lat  [0:1];
    reg            sel_bus  [0:1];
    reg            sel_has_ls, sel_has_mul, sel_has_fp;
    reg [1:0]      sel_alu_cnt;
    reg [1:0]      lat_w;
    reg            r1_w, r2_w, bus0_ok, bus1_ok, can_iss, st_block;
    reg            picked   [0:WIN_SIZE-1];
    reg [ROB_W-1:0] best_age, age_w, age_k;
    reg [4:0]      best_w;
    reg [31:0]     ld_addr_w, v1_w;
    reg            best_bus, best_found;
    reg [1:0]      best_lat;
    reg            sel_has0;
    reg [1:0]      sel_lat0;
    reg            sel_bus0;
    reg            sel_u0_int; // ALU or MUL used in slot 0 (for NUM_ALU==1 check)
    integer        k, p;

    always @(*) begin
        for (w = 0; w < WIN_SIZE; w = w + 1) picked[w] = 0;
        sel_v[0] = 0; sel_v[1] = 0;
        sel_widx[0] = 0; sel_widx[1] = 0;
        sel_lat[0] = 1; sel_lat[1] = 1;
        sel_bus[0] = 0; sel_bus[1] = 0;
        sel_has_ls = 0; sel_has_mul = 0; sel_has_fp = 0;
        sel_alu_cnt = 0; sel_has0 = 0; sel_lat0 = 0; sel_bus0 = 0; sel_u0_int = 0;

        for (p = 0; p < ISSUE_WIDTH; p = p + 1) begin
            best_found = 0; best_age = 5'd31; best_w = 0; best_bus = 0; best_lat = 1;
            if (!cm_flush) begin
                for (w = 0; w < WIN_SIZE; w = w + 1) if (win_v[w] && !picked[w]) begin
                    // include same-cycle CDB wakeup for operand readiness
                    r1_w = win_rdy1[w] || (cdb_v[0] && cdb_p[0] == win_ps1[w]) ||
                                          (cdb_v[1] && cdb_p[1] == win_ps1[w]);
                    r2_w = win_rdy2[w] || (cdb_v[0] && cdb_p[0] == win_ps2[w]) ||
                                          (cdb_v[1] && cdb_p[1] == win_ps2[w]);
                    v1_w = win_rdy1[w] ? win_v1[w] :
                           (cdb_v[0] && cdb_p[0] == win_ps1[w]) ? cdb_d[0] : cdb_d[1];

                    lat_w = (win_unit[w] == U_MUL || win_unit[w] == U_FP) ? 2'd3 :
                            (win_re[w] ? 2'd2 : 2'd1);

                    // Result-bus availability check (only instructions producing a reg result)
                    bus0_ok = !cal_v[0][lat_w];
                    bus1_ok = !cal_v[1][lat_w];
                    if (p == 1 && sel_has0 && sel_lat0 == lat_w) begin
                        if (sel_bus0) bus1_ok = 0; else bus0_ok = 0;
                    end

                    // Load disambiguation: wait if any older uncommitted store is
                    // unresolved OR targets the same word address.
                    st_block = 0;
                    age_w = win_rob[w] - rob_head;
                    if (win_re[w] && r1_w) begin
                        ld_addr_w = v1_w + win_imm[w];
                        for (k = 0; k < ROB_SIZE; k = k + 1) begin
                            age_k = k[ROB_W-1:0] - rob_head;
                            if (age_k < rob_cnt[4:0] && age_k < age_w && rob_is_sw[k]) begin
                                if (!rob_done[k] || rob_saddr[k][11:2] == ld_addr_w[11:2])
                                    st_block = 1;
                            end
                        end
                        // handle full ROB (rob_cnt == 32 -> rob_cnt[4:0] == 0)
                        if (rob_cnt == ROB_SIZE) begin
                            for (k = 0; k < ROB_SIZE; k = k + 1) begin
                                age_k = k[ROB_W-1:0] - rob_head;
                                if (age_k < age_w && rob_is_sw[k]) begin
                                    if (!rob_done[k] || rob_saddr[k][11:2] == ld_addr_w[11:2])
                                        st_block = 1;
                                end
                            end
                        end
                    end

                    can_iss = r1_w && r2_w && !st_block;
                    // Structural unit checks
                    if (win_unit[w] == U_LS  && sel_has_ls)  can_iss = 0;
                    if (win_unit[w] == U_MUL && sel_has_mul) can_iss = 0;
                    if (win_unit[w] == U_FP  && sel_has_fp)  can_iss = 0;
                    if (NUM_ALU == 1 && (win_unit[w] == U_ALU || win_unit[w] == U_MUL) && sel_u0_int)
                        can_iss = 0;
                    if (win_unit[w] == U_ALU && sel_alu_cnt >= NUM_ALU) can_iss = 0;
                    if (win_has[w] && !bus0_ok && !bus1_ok) can_iss = 0;

                    if (can_iss && (!best_found || age_w < best_age)) begin
                        best_found = 1; best_age = age_w; best_w = w[4:0];
                        best_lat = lat_w; best_bus = !bus0_ok;
                    end
                end
            end

            if (best_found) begin
                sel_v[p]    = 1;
                sel_widx[p] = best_w;
                sel_lat[p]  = best_lat;
                sel_bus[p]  = best_bus;
                picked[best_w] = 1;
                if (win_unit[best_w] == U_LS)  sel_has_ls  = 1;
                if (win_unit[best_w] == U_MUL) sel_has_mul = 1;
                if (win_unit[best_w] == U_FP)  sel_has_fp  = 1;
                if (win_unit[best_w] == U_ALU) sel_alu_cnt = sel_alu_cnt + 2'd1;
                if (win_unit[best_w] == U_ALU || win_unit[best_w] == U_MUL) sel_u0_int = 1;
                if (p == 0) begin
                    sel_has0 = win_has[best_w]; sel_lat0 = best_lat; sel_bus0 = best_bus;
                end
            end
        end
    end

    // ---------------- sequential state updates ----------------
    integer i, j, left;
    reg [ROB_W-1:0] ridx;
    reg [4:0] wi;
    reg [31:0] ov1, ov2;
    reg [FL_W-1:0] nxt_fl_tail, nxt_arch_fl_head;
    reg [P_W-1:0] nxt_arch_rat_val;
    reg [31:0] n_iss_seq;

    always @(posedge clk) begin
        if (rst) begin
            pc <= 0; q_cnt <= 0; stop_fetch <= 0; stop_disp <= 0; halted <= 0;
            rob_head <= 0; rob_tail <= 0; rob_cnt <= 0;
            fl_head <= 0; fl_tail <= N_FREE[FL_W-1:0]; arch_fl_head <= 0; fl_cnt <= N_FREE[6:0];
            for (i = 0; i < N_ARCH; i = i + 1) begin
                spec_rat[i] <= i[P_W-1:0];
                arch_rat[i] <= i[P_W-1:0];
            end
            for (i = 0; i < N_PHYS; i = i + 1) begin
                phys_val[i] <= 32'd0;
                phys_rdy[i] <= (i < N_ARCH) ? 1'b1 : 1'b0;
            end
            for (i = 0; i < FL_SIZE; i = i + 1)
                fl_mem[i] <= (i < N_FREE) ? (N_ARCH + i) : 7'd0;
            for (i = 0; i < ROB_SIZE; i = i + 1) begin
                rob_done[i] <= 0; rob_has_dst[i] <= 0; rob_is_sw[i] <= 0;
                rob_is_br[i] <= 0; rob_is_jal[i] <= 0; rob_mispred[i] <= 0;
                rob_is_halt[i] <= 0;
            end
            for (i = 0; i < WIN_SIZE; i = i + 1) win_v[i] <= 0;
            for (i = 0; i < 2; i = i + 1) begin
                e_v[i] <= 0;
                for (j = 0; j < 4; j = j + 1) cal_v[i][j] <= 0;
            end
        end else if (!halted) begin
            // ---- 1. Commit (in program order, up to 2/cycle) ----
            nxt_fl_tail = fl_tail;
            nxt_arch_fl_head = arch_fl_head;
            for (i = 0; i < 2; i = i + 1) if (cm_v[i]) begin
                ridx = (i == 0) ? h0 : h1;
                if (rob_has_dst[ridx]) begin
                    arch_rat[rob_arch[ridx]] <= rob_pdst[ridx];
                    fl_mem[nxt_fl_tail] <= rob_oldp[ridx];
                    nxt_fl_tail = nxt_fl_tail + 6'd1;
                    nxt_arch_fl_head = nxt_arch_fl_head + 6'd1;
                end
                if (rob_is_sw[ridx])
                    dmem[rob_saddr[ridx][11:2]] <= rob_sdata[ridx];
            end
            fl_tail <= nxt_fl_tail;
            arch_fl_head <= nxt_arch_fl_head;
            if (cm_halt) halted <= 1;

            // ---- 2. Branch/JAL misprediction flush at commit point ----
            if (cm_flush) begin
                pc <= cm_target;
                q_cnt <= 0;
                stop_fetch <= 0;
                stop_disp <= 0;
                rob_head <= 0; rob_tail <= 0; rob_cnt <= 0;
                fl_head <= nxt_arch_fl_head;
                fl_cnt <= N_FREE[6:0];
                // Copy committed RAT into speculative RAT (including committing jal write!)
                for (i = 0; i < N_ARCH; i = i + 1) begin
                    nxt_arch_rat_val = arch_rat[i];
                    if (cm_v[0] && rob_has_dst[h0] && rob_arch[h0] == i[5:0])
                        nxt_arch_rat_val = rob_pdst[h0];
                    if (cm_v[1] && rob_has_dst[h1] && rob_arch[h1] == i[5:0])
                        nxt_arch_rat_val = rob_pdst[h1];
                    spec_rat[i] <= nxt_arch_rat_val;
                end
                for (i = 0; i < WIN_SIZE; i = i + 1) win_v[i] <= 0;
                for (i = 0; i < 2; i = i + 1) begin
                    e_v[i] <= 0;
                    for (j = 0; j < 4; j = j + 1) cal_v[i][j] <= 0;
                end
            end else begin
                // ---- Normal cycle (no flush) ----

                // CDB writeback to physical register file + ROB
                for (i = 0; i < 2; i = i + 1) if (cdb_v[i]) begin
                    phys_val[cdb_p[i]] <= cdb_d[i];
                    phys_rdy[cdb_p[i]] <= 1'b1;
                    rob_done[cdb_rob[i]] <= 1'b1;
                    rob_val[cdb_rob[i]] <= cdb_d[i];
                end

                // Wakeup waiting window entries from CDB
                for (i = 0; i < WIN_SIZE; i = i + 1) if (win_v[i]) begin
                    if (!win_rdy1[i]) begin
                        if (cdb_v[0] && cdb_p[0] == win_ps1[i]) begin
                            win_v1[i] <= cdb_d[0]; win_rdy1[i] <= 1'b1;
                        end else if (cdb_v[1] && cdb_p[1] == win_ps1[i]) begin
                            win_v1[i] <= cdb_d[1]; win_rdy1[i] <= 1'b1;
                        end
                    end
                    if (!win_rdy2[i]) begin
                        if (cdb_v[0] && cdb_p[0] == win_ps2[i]) begin
                            win_v2[i] <= cdb_d[0]; win_rdy2[i] <= 1'b1;
                        end else if (cdb_v[1] && cdb_p[1] == win_ps2[i]) begin
                            win_v2[i] <= cdb_d[1]; win_rdy2[i] <= 1'b1;
                        end
                    end
                end

                // Execute completion of branches & stores (no CDB bus needed)
                for (i = 0; i < 2; i = i + 1) if (e_v[i]) begin
                    if (e_br[i]) begin
                        rob_done[e_rob[i]] <= 1'b1;
                        rob_mispred[e_rob[i]] <= (take[i] != e_pred[i]);
                        rob_target[e_rob[i]] <= take[i] ? (e_pc[i] + e_imm[i]) : (e_pc[i] + 32'd4);
                    end else if (e_jal[i]) begin
                        rob_done[e_rob[i]] <= 1'b1;
                        rob_mispred[e_rob[i]] <= 1'b1;
                        rob_target[e_rob[i]] <= e_pc[i] + e_imm[i];
                    end else if (!e_has[i] && !e_mw[i]) begin
                        // x0-destination ALU/load/MUL/NOP ops produce no CDB write
                        rob_done[e_rob[i]] <= 1'b1;
                    end
                end
                if (ls_v && ls_is_st) begin
                    rob_done[ls_rob] <= 1'b1;
                    rob_saddr[ls_rob] <= ls_addr;
                    rob_sdata[ls_rob] <= ls_data;
                end

                // Functional units advance
                if (ls_v && !ls_is_st) ld_q <= dmem[ls_addr[11:2]];
                mul_1 <= mu1 ? (e_a[1] * e_b[1]) : (e_a[0] * e_b[0]);
                mul_2 <= mul_1;

                // Calendar shift
                for (i = 0; i < 2; i = i + 1) begin
                    for (j = 0; j < 3; j = j + 1) begin
                        cal_v[i][j]    <= cal_v[i][j+1];
                        cal_pdst[i][j] <= cal_pdst[i][j+1];
                        cal_rob[i][j]  <= cal_rob[i][j+1];
                        cal_src[i][j]  <= cal_src[i][j+1];
                    end
                    cal_v[i][3] <= 0;
                end

                // Selected window entries -> Execute + book calendar
                for (i = 0; i < 2; i = i + 1) begin
                    e_v[i] <= sel_v[i];
                    if (sel_v[i]) begin
                        wi = sel_widx[i];
                        win_v[wi] <= 0;
                        ov1 = win_rdy1[wi] ? win_v1[wi] :
                              (cdb_v[0] && cdb_p[0] == win_ps1[wi]) ? cdb_d[0] : cdb_d[1];
                        ov2 = win_rdy2[wi] ? win_v2[wi] :
                              (cdb_v[0] && cdb_p[0] == win_ps2[wi]) ? cdb_d[0] : cdb_d[1];
                        e_pc[i]   <= win_pc[wi];
                        e_a[i]    <= ov1;
                        e_b[i]    <= ov2;
                        e_imm[i]  <= win_imm[wi];
                        e_op[i]   <= win_op[wi];
                        e_f3[i]   <= win_f3[wi];
                        e_unit[i] <= win_unit[wi];
                        e_ui[i]   <= win_ui[wi];
                        e_re[i]   <= win_re[wi];
                        e_mw[i]   <= win_mw[wi];
                        e_br[i]   <= win_br[wi];
                        e_jal[i]  <= win_jal[wi];
                        e_pred[i] <= win_pred[wi];
                        e_fpm[i]  <= win_fpm[wi];
                        e_has[i]  <= win_has[wi];
                        e_rob[i]  <= win_rob[wi];
                        if (win_has[wi]) begin
                            cal_v[sel_bus[i]][sel_lat[i]-1]    <= 1'b1;
                            cal_pdst[sel_bus[i]][sel_lat[i]-1] <= win_pdst[wi];
                            cal_rob[sel_bus[i]][sel_lat[i]-1]  <= win_rob[wi];
                            cal_src[sel_bus[i]][sel_lat[i]-1]  <= (win_unit[wi] == U_ALU) ? i[2:0] :
                                                                  (win_unit[wi] == U_LS)  ? 3'd2 :
                                                                  (win_unit[wi] == U_MUL) ? 3'd3 : 3'd4;
                        end
                    end
                end

                // Dispatch (Rename -> ROB + Window)
                for (i = 0; i < 2; i = i + 1) if (disp_ok[i]) begin
                    ridx = rob_tail + i[ROB_W-1:0];
                    rob_done[ridx]    <= d_halt[i];
                    rob_has_dst[ridx] <= d_has[i];
                    rob_arch[ridx]    <= d_dst[i];
                    rob_pdst[ridx]    <= dp_newp[i];
                    rob_oldp[ridx]    <= dp_oldp[i];
                    rob_is_sw[ridx]   <= d_mw[i];
                    rob_is_br[ridx]   <= d_br[i];
                    rob_is_jal[ridx]  <= d_jal[i];
                    rob_mispred[ridx] <= 1'b0;
                    rob_is_halt[ridx] <= d_halt[i];
                    rob_pc[ridx]      <= q_pc[i];

                    if (d_has[i]) begin
                        spec_rat[d_dst[i]] <= dp_newp[i];
                        phys_rdy[dp_newp[i]] <= 1'b0;
                    end
                    if (d_halt[i]) begin
                        stop_fetch <= 1'b1;
                        stop_disp  <= 1'b1;
                    end else begin
                        wi = dp_widx[i];
                        win_v[wi]    <= 1'b1;
                        win_rob[wi]  <= ridx;
                        win_op[wi]   <= d_op[i];
                        win_f3[wi]   <= q_ins[i][14:12];
                        win_unit[wi] <= d_unit[i];
                        win_imm[wi]  <= d_imm[i];
                        win_pc[wi]   <= q_pc[i];
                        win_ui[wi]   <= d_ui[i];
                        win_re[wi]   <= d_re[i];
                        win_mw[wi]   <= d_mw[i];
                        win_br[wi]   <= d_br[i];
                        win_jal[wi]  <= d_jal[i];
                        win_pred[wi] <= q_pred[i];
                        win_fpm[wi]  <= d_fpm[i];
                        win_has[wi]  <= d_has[i];
                        win_pdst[wi] <= dp_newp[i];
                        win_ps1[wi]  <= dp_ps1[i];
                        win_ps2[wi]  <= dp_ps2[i];
                        win_rdy1[wi] <= d_use1[i] ? dp_rdy1[i] : 1'b1;
                        win_rdy2[wi] <= d_use2[i] ? dp_rdy2[i] : 1'b1;
                        win_v1[wi]   <= dp_v1[i];
                        win_v2[wi]   <= dp_v2[i];
                    end
                end

                rob_head <= rob_head + {3'd0, n_cm};
                rob_tail <= rob_tail + {3'd0, n_disp};
                rob_cnt  <= rob_cnt + {4'd0, n_disp} - {4'd0, n_cm};
                fl_head  <= fl_head + {4'd0, n_alloc};
                fl_cnt   <= fl_cnt - {5'd0, n_alloc} + {5'd0, n_cm_free};

                // Fetch and update instruction queue
                left = q_cnt - n_disp;
                for (i = 0; i < 4; i = i + 1)
                    if (i < left) begin
                        q_pc[i]   <= q_pc[i + n_disp];
                        q_ins[i]  <= q_ins[i + n_disp];
                        q_pred[i] <= q_pred[i + n_disp];
                    end
                if (left <= 2 && !stop_fetch && !halt_seen) begin
                    if (f_bt0) begin
                        q_pc[left] <= pc; q_ins[left] <= f_ins0; q_pred[left] <= 1'b1;
                        q_cnt <= left + 1;
                        pc <= pc + f_immb0;
                    end else begin
                        q_pc[left]     <= pc;     q_ins[left]     <= f_ins0; q_pred[left]     <= 1'b0;
                        q_pc[left + 1] <= pc + 4; q_ins[left + 1] <= f_ins1; q_pred[left + 1] <= f_bt1;
                        q_cnt <= left + 2;
                        pc <= f_bt1 ? (pc + 32'd4 + f_immb1) : (pc + 32'd8);
                    end
                end else begin
                    q_cnt <= left;
                end
            end
        end
    end
endmodule
