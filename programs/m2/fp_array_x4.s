# x[i] = x[i] + s, 64 floats, unrolled by 4
lui x1,0x3f800
sw x1,512(x0)
flw f2,512(x0)
flw f1,516(x0)
addi x1,x0,0
addi x2,x0,256
init: fsw f1,0(x1)
fadd.s f1,f1,f2
addi x1,x1,4
bne x1,x2,init
lui x3,0x40a00
sw x3,512(x0)
flw f9,512(x0)
addi x1,x0,0
loop: flw f3,0(x1)
flw f4,4(x1)
flw f5,8(x1)
flw f6,12(x1)
fadd.s f10,f3,f9
fadd.s f11,f4,f9
fadd.s f12,f5,f9
fadd.s f13,f6,f9
fsw f10,0(x1)
fsw f11,4(x1)
fsw f12,8(x1)
fsw f13,12(x1)
addi x1,x1,16
bne x1,x2,loop
ebreak
