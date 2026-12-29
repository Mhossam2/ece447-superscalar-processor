addi x1,x0,1
sw x1,0(x0)
lw x2,0(x0)
beq x2,x1,ok
addi x3,x0,99
ok: addi x4,x0,4
ebreak
