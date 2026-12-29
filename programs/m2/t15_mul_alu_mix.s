# MUL + integer ALU + FP mix (stresses NUM_ALU=1 sharing and parallel issue)
lui x1, 0x3fc00
sw x1, 0(x0)
lui x1, 0x40000
sw x1, 4(x0)
flw f1, 0(x0)
flw f2, 4(x0)
addi x2, x0, 6
addi x3, x0, 4
mul x4, x2, x3
addi x5, x0, 10
add x6, x5, x3
fmul.s f3, f1, f2
addi x7, x6, 2
mul x8, x7, x2
fadd.s f4, f3, f1
add x9, x4, x8
ebreak
