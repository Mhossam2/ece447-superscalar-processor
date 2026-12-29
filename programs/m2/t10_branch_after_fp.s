# branch and store behind a slow FP op
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 fmul.s f3,f1,f2
 addi x2,x0,1
 beq x2,x2,L
 fsw f1,8(x0)
 L: fsw f3,12(x0)
 flw f4,12(x0)
 ebreak
