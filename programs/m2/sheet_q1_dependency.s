# Course Sheet Q1: 12-instruction dependency test (mixed int + FP)
# Mapping: R0 -> x21, R1..R20 -> x1..x20, const 2 -> x22;
#          FP R5,R7,R10,R11,R12,R14 -> f5,f7,f10,f11,f12,f14.
# ---- initialization (not part of the 12-instruction kernel) ----
addi x1, x0, 1
addi x4, x0, 10
addi x7, x0, 3
addi x9, x0, 4
addi x14, x0, 8
addi x22, x0, 2
lui x23, 0x3fc00
sw x23, 0(x0)
lui x23, 0x40000
sw x23, 4(x0)
lui x23, 0x40400
sw x23, 8(x0)
flw f14, 0(x0)
flw f11, 4(x0)
flw f7, 8(x0)
# ---- 12-instruction kernel (Q1) ----
add x4, x4, x7
fadd.s f5, f14, f11
mul x2, x4, x22
addi x21, x2, -3
fadd.s f10, f5, f7
addi x3, x4, -5
add x15, x3, x1
fmul.s f12, f10, f5
add x16, x15, x9
add x6, x16, x9
addi x8, x14, 8
addi x20, x8, -1
ebreak
