`timescale 1ns/1ns
// Turns a 32-bit instruction into control signals.
module decoder (
    input      [31:0] ins,
    output     [4:0]  rs1, rs2, rd,
    output reg [31:0] imm,
    output reg [3:0]  alu_op,
    output reg        use_imm, reg_we, mem_re, mem_we,
    output reg        is_branch, is_jal, is_halt, uses_rs1, uses_rs2
);
    wire [6:0] opc = ins[6:0];
    wire [2:0] f3  = ins[14:12];
    wire [6:0] f7  = ins[31:25];
    assign rs1 = ins[19:15];
    assign rs2 = ins[24:20];
    assign rd  = ins[11:7];

    wire [31:0] imm_i = {{20{ins[31]}}, ins[31:20]};
    wire [31:0] imm_s = {{20{ins[31]}}, ins[31:25], ins[11:7]};
    wire [31:0] imm_b = {{19{ins[31]}}, ins[31], ins[7], ins[30:25], ins[11:8], 1'b0};
    wire [31:0] imm_u = {ins[31:12], 12'd0};
    wire [31:0] imm_j = {{11{ins[31]}}, ins[31], ins[19:12], ins[20], ins[30:21], 1'b0};

    // alt selects SUB (register form only) and SRA
    function [3:0] arith(input [2:0] fn, input sub, input sra);
        case (fn)
            3'b000: arith = sub ? 4'd1 : 4'd0;
            3'b001: arith = 4'd5;
            3'b010: arith = 4'd8;
            3'b100: arith = 4'd4;
            3'b101: arith = sra ? 4'd7 : 4'd6;
            3'b110: arith = 4'd3;
            3'b111: arith = 4'd2;
            default: arith = 4'd0;
        endcase
    endfunction

    always @(*) begin
        imm = imm_i; alu_op = 4'd0;
        use_imm = 0; reg_we = 0; mem_re = 0; mem_we = 0;
        is_branch = 0; is_jal = 0; is_halt = 0; uses_rs1 = 0; uses_rs2 = 0;
        case (opc)
            7'b0110011: begin            // register-register
                reg_we = 1; uses_rs1 = 1; uses_rs2 = 1;
                alu_op = (f7 == 7'b0000001) ? 4'd9 : arith(f3, f7[5], f7[5]);
            end
            7'b0010011: begin            // register-immediate
                reg_we = 1; use_imm = 1; uses_rs1 = 1;
                alu_op = arith(f3, 1'b0, f7[5]);
            end
            7'b0000011: begin reg_we = 1; mem_re = 1; use_imm = 1; uses_rs1 = 1; end
            7'b0100011: begin mem_we = 1; use_imm = 1; imm = imm_s; uses_rs1 = 1; uses_rs2 = 1; end
            7'b1100011: begin is_branch = 1; imm = imm_b; uses_rs1 = 1; uses_rs2 = 1; end
            7'b1101111: begin is_jal = 1; reg_we = 1; imm = imm_j; end
            7'b0110111: begin reg_we = 1; use_imm = 1; imm = imm_u; alu_op = 4'd10; end
            7'b1110011: if (ins == 32'h00100073) is_halt = 1; // EBREAK only
            default: ;
        endcase
    end
endmodule
