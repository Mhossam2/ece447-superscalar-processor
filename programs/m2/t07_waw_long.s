# slow write followed by fast write to the same register
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 fmul.s f3,f1,f2
 flw f3,4(x0)
 fadd.s f4,f3,f3
 addi x5,x0,3
 mul x6,x5,x5
 addi x6,x0,1
 add x7,x6,x6
 ebreak
