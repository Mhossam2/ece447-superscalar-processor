# BGEZ (implemented as bge rs, x0, label) with negative, zero and positive values
addi x1, x0, -5
addi x2, x0, 0
addi x3, x0, 7
addi x10, x0, 0
bge x1, x0, bad1
addi x10, x10, 1
bge x2, x0, ok1
addi x10, x10, 100
ok1: bge x3, x0, ok2
addi x10, x10, 100
ok2: addi x10, x10, 2
jal x0, done
bad1: addi x10, x10, 100
done: ebreak
