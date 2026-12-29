# Course Sheet Q2: 8-instruction renaming test (original, with WAR and WAW)
# Mapping: R0 -> x21, R1..R12 -> x1..x12, const 2 -> x22.
# ---- initialization (not part of the 8-instruction kernel) ----
addi x21, x0, 5
addi x1, x0, 10
addi x2, x0, 20
addi x3, x0, 7
addi x10, x0, 3
addi x22, x0, 2
# ---- 8-instruction kernel (Q2) ----
addi x5, x1, 3
addi x7, x5, 1
add x8, x21, x7
mul x7, x3, x22
addi x11, x1, 7
add x12, x11, x10
add x6, x12, x7
addi x21, x2, 66
ebreak
