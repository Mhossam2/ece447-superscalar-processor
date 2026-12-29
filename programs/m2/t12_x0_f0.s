# x0 stays zero, f0 is an ordinary register
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 addi x0,x0,5
 add x2,x0,x0
 fadd.s f0,f1,f2
 fadd.s f3,f0,f0
 lw x0,0(x0)
 add x4,x0,x0
 ebreak
