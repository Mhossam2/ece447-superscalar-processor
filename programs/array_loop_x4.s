addi x1,x0,0
addi x2,x0,64
init: slli x3,x1,2
sw x1,0(x3)
addi x1,x1,1
bne x1,x2,init
addi x1,x0,0
addi x9,x0,5
addi x2,x0,256
loop: lw x4,0(x1)
add x4,x4,x9
sw x4,0(x1)
lw x5,4(x1)
add x5,x5,x9
sw x5,4(x1)
lw x6,8(x1)
add x6,x6,x9
sw x6,8(x1)
lw x7,12(x1)
add x7,x7,x9
sw x7,12(x1)
addi x1,x1,16
bne x1,x2,loop
ebreak
