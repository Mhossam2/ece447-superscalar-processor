addi x1,x0,1
beq x1,x1,skip
addi x2,x0,99
sw x1,0(x0)
skip: addi x3,x0,2
ebreak
