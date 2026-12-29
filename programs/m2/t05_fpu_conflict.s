# two FP ops compete for one FPU
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 fadd.s f3,f1,f2
 fadd.s f4,f1,f1
 fmul.s f5,f2,f2
 fmul.s f6,f1,f1
 ebreak
