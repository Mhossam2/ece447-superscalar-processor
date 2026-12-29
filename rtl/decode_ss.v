`timescale 1ns/1ns
// Adds RV32F (fadd.s, fmul.s, flw, fsw) on top of the Milestone 1 decoder.
// Registers use one 6-bit number: 0..31 = x0..x31, 32..47 = f0..f15.
module decode_ss (
    input      [31:0] ins,
    output reg [5:0]  src1, src2, dst,
    output reg        use1, use2, has_dst,
    output reg [31:0] imm,
    output reg [3:0]  alu_op,
    output reg [1:0]  unit,          // 0 ALU, 1 load/store, 2 MUL, 3 FP
    output reg        use_imm, mem_re, mem_we, is_branch, is_jal, is_halt, fp_mul
);
    wire [4:0]  rs1, rs2, rd;
    wire [31:0] i_imm;
    wire [3:0]  i_op;
    wire i_ui, i_we, i_re, i_mw, i_br, i_jal, i_halt, i_u1, i_u2;

    decoder base (.ins(ins), .rs1(rs1), .rs2(rs2), .rd(rd), .imm(i_imm), .alu_op(i_op),
        .use_imm(i_ui), .reg_we(i_we), .mem_re(i_re), .mem_we(i_mw), .is_branch(i_br),
        .is_jal(i_jal), .is_halt(i_halt), .uses_rs1(i_u1), .uses_rs2(i_u2));

    wire [2:0] f3 = ins[14:12];
    wire [6:0] f7 = ins[31:25];

    always @(*) begin
        src1 = {1'b0, rs1}; src2 = {1'b0, rs2}; dst = {1'b0, rd};
        use1 = i_u1; use2 = i_u2; has_dst = i_we && rd != 0;
        imm = i_imm; alu_op = i_op; use_imm = i_ui; mem_re = i_re; mem_we = i_mw;
        is_branch = i_br; is_jal = i_jal; is_halt = i_halt; fp_mul = 0;
        unit = (i_re || i_mw) ? 2'd1 : (i_op == 4'd9) ? 2'd2 : 2'd0;
        case (ins[6:0])
            7'b1010011: begin                       // fadd.s / fmul.s (f0..f15, RNE rm=000)
                if ((f7 == 7'b0000000 || f7 == 7'b0001000) && f3 == 3'b000 &&
                    !rs1[4] && !rs2[4] && !rd[4]) begin
                    src1 = {2'b10, rs1[3:0]}; src2 = {2'b10, rs2[3:0]}; dst = {2'b10, rd[3:0]};
                    use1 = 1; use2 = 1; has_dst = 1; unit = 2'd3; fp_mul = (f7 == 7'b0001000);
                end
            end
            7'b0000111: begin                       // flw (f0..f15, funct3=010)
                if (f3 == 3'b010 && !rd[4]) begin
                    dst = {2'b10, rd[3:0]};
                    use1 = 1; has_dst = 1; unit = 2'd1; mem_re = 1; use_imm = 1;
                    imm = {{20{ins[31]}}, ins[31:20]};
                end
            end
            7'b0100111: begin                       // fsw (f0..f15, funct3=010)
                if (f3 == 3'b010 && !rs2[4]) begin
                    src2 = {2'b10, rs2[3:0]};
                    use1 = 1; use2 = 1; unit = 2'd1; mem_we = 1; use_imm = 1;
                    imm = {{20{ins[31]}}, ins[31:25], ins[11:7]};
                end
            end
            default: ;
        endcase
    end
endmodule
