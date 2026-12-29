addi x1,x0,8
addi x2,x0,0
addi x3,x0,8
init: sw x3,0(x2)
addi x2,x2,4
addi x3,x3,-1
bne x3,x0,init
addi x4,x1,-1
outer: addi x2,x0,0
add x5,x4,x0
inner: lw x6,0(x2)
lw x7,4(x2)
bge x7,x6,noswap
sw x7,0(x2)
sw x6,4(x2)
noswap: addi x2,x2,4
addi x5,x5,-1
bne x5,x0,inner
addi x4,x4,-1
bne x4,x0,outer
ebreak
