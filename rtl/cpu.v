`timescale 1ns/1ns
// 5-stage scalar pipeline: F, D, E, M, W.
// Forwarding, load-use stall, predict-not-taken, flush on taken branch.
module cpu (
    input  clk, rst,
    output reg halted
);
    reg [31:0] imem [0:1023];    // behavioural instruction memory
    reg [31:0] dmem [0:1023];    // behavioural data memory
    reg [31:0] pc;
    reg        stop_fetch;

    // F/D
    reg        fd_v;
    reg [31:0] fd_pc, fd_ins;

    // Decode
    wire [4:0]  d_rs1, d_rs2, d_rd;
    wire [31:0] d_imm, d_a, d_b;
    wire [3:0]  d_op;
    wire d_use_imm, d_we, d_mre, d_mwe, d_br, d_jal, d_halt, d_u1, d_u2;

    decoder dec (.ins(fd_ins), .rs1(d_rs1), .rs2(d_rs2), .rd(d_rd), .imm(d_imm),
        .alu_op(d_op), .use_imm(d_use_imm), .reg_we(d_we), .mem_re(d_mre),
        .mem_we(d_mwe), .is_branch(d_br), .is_jal(d_jal), .is_halt(d_halt),
        .uses_rs1(d_u1), .uses_rs2(d_u2));

    // D/E
    reg        de_v, de_use_imm, de_we, de_mre, de_mwe, de_br, de_jal, de_halt;
    reg [31:0] de_pc, de_a, de_b, de_imm;
    reg [4:0]  de_rs1, de_rs2, de_rd;
    reg [3:0]  de_op;
    reg [2:0]  de_f3;

    // E/M
    reg        em_v, em_we, em_mre, em_mwe, em_halt;
    reg [31:0] em_res, em_sdata;
    reg [4:0]  em_rd;

    // M/W
    reg        mw_v, mw_we, mw_halt;
    reg [31:0] mw_res;
    reg [4:0]  mw_rd;

    wire wb_we = mw_v && mw_we;
    regfile rf (.clk(clk), .we(wb_we), .rs1(d_rs1), .rs2(d_rs2), .rd(mw_rd),
        .wd(mw_res), .rd1(d_a), .rd2(d_b));

    // Forwarding (newest value wins). A load in M is never forwarded from
    // here because the load-use stall keeps its consumer one stage back.
    wire em_fwd = em_v && em_we && em_rd != 0;
    wire mw_fwd = mw_v && mw_we && mw_rd != 0;

    wire [31:0] ex_a = (em_fwd && em_rd == de_rs1) ? em_res :
                       (mw_fwd && mw_rd == de_rs1) ? mw_res : de_a;
    wire [31:0] ex_b = (em_fwd && em_rd == de_rs2) ? em_res :
                       (mw_fwd && mw_rd == de_rs2) ? mw_res : de_b;

    wire [31:0] alu_y;
    alu u_alu (.a(ex_a), .b(de_use_imm ? de_imm : ex_b), .op(de_op), .y(alu_y));

    reg taken;
    always @(*) begin
        case (de_f3)
            3'b000:  taken = (ex_a == ex_b);
            3'b001:  taken = (ex_a != ex_b);
            3'b100:  taken = ($signed(ex_a) <  $signed(ex_b));
            3'b101:  taken = ($signed(ex_a) >= $signed(ex_b));
            default: taken = 0;
        endcase
    end

    wire redirect = de_v && ((de_br && taken) || de_jal);
    wire halt_ex  = de_v && de_halt;
    wire load_use = de_v && de_mre && de_rd != 0 && fd_v &&
                    ((d_u1 && d_rs1 == de_rd) || (d_u2 && d_rs2 == de_rd));

    always @(posedge clk) begin
        if (rst) begin
            pc <= 0; stop_fetch <= 0; halted <= 0;
            fd_v <= 0; de_v <= 0; em_v <= 0; mw_v <= 0;
        end else if (!halted) begin
            // Fetch
            if (redirect) begin
                pc <= de_pc + de_imm; fd_v <= 0;
            end else if (halt_ex || stop_fetch) begin
                stop_fetch <= 1; fd_v <= 0;
            end else if (!load_use) begin
                fd_v <= 1; fd_pc <= pc; fd_ins <= imem[pc[11:2]]; pc <= pc + 4;
            end

            // Decode -> Execute (bubble on stall or flush)
            de_v <= fd_v && !load_use && !redirect && !halt_ex;
            de_pc <= fd_pc; de_a <= d_a; de_b <= d_b; de_imm <= d_imm;
            de_rs1 <= d_rs1; de_rs2 <= d_rs2; de_rd <= d_rd;
            de_op <= d_op; de_f3 <= fd_ins[14:12];
            de_use_imm <= d_use_imm; de_we <= d_we; de_mre <= d_mre;
            de_mwe <= d_mwe; de_br <= d_br; de_jal <= d_jal; de_halt <= d_halt;

            // Execute -> Memory
            em_v <= de_v; em_we <= de_we; em_mre <= de_mre; em_mwe <= de_mwe;
            em_halt <= de_halt; em_rd <= de_rd; em_sdata <= ex_b;
            em_res <= de_jal ? de_pc + 4 : alu_y;

            // Memory -> Write-back
            if (em_v && em_mwe) dmem[em_res[11:2]] <= em_sdata;
            mw_v <= em_v; mw_we <= em_we; mw_halt <= em_halt; mw_rd <= em_rd;
            mw_res <= em_mre ? dmem[em_res[11:2]] : em_res;

            if (mw_v && mw_halt) halted <= 1;
        end
    end
endmodule
