# Course Sheet Q2: 8-instruction renaming test (software-renamed baseline)
# Mapping: R0 (in) -> x21, R0 (new) -> x25, R7 (first) -> x23, R7 (second) -> x24,
#          R1..R12 -> x1..x12, const 2 -> x22.
# False dependencies (WAR 3->4, WAR 3->8, WAW 2->4) are eliminated.
# ---- initialization (not part of the 8-instruction kernel) ----
addi x21, x0, 5
addi x1, x0, 10
addi x2, x0, 20
addi x3, x0, 7
addi x10, x0, 3
addi x22, x0, 2
# ---- 8-instruction kernel (Q2 renamed) ----
addi x5, x1, 3
addi x23, x5, 1
add x8, x21, x23
mul x24, x3, x22
addi x11, x1, 7
add x12, x11, x10
add x6, x12, x24
addi x25, x2, 66
ebreak
