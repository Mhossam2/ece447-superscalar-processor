# integer, FP and memory mix
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 fmul.s f3,f1,f2
 addi x2,x0,7
 fadd.s f4,f3,f1
 mul x3,x2,x2
 lw x4,0(x0)
 add x5,x2,x2
 add x6,x4,x5
 fsw f4,8(x0)
 sub x7,x3,x2
 ebreak
