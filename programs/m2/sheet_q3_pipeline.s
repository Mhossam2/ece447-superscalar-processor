# Course Sheet Q3: 6-instruction mixed-latency program (Load, Add, Mul, Comp)
# Comp R6, R6 (bitwise NOT) is encoded as xori x6, x6, -1.
# ---- initialization ----
addi x8, x0, 0
addi x9, x0, 12
sw x9, 0(x8)
addi x2, x0, 4
addi x3, x0, 5
addi x4, x0, 6
addi x5, x0, 3
addi x6, x0, 9
addi x7, x0, 7
# ---- 6-instruction kernel (Q3) ----
lw x1, 0(x8)
add x2, x2, x1
add x3, x3, x4
mul x4, x4, x5
xori x6, x6, -1
mul x6, x6, x7
ebreak
