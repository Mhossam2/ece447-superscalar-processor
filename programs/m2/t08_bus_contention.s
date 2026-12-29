# several results want to complete together
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 addi x2,x0,3
 fadd.s f3,f1,f2
 mul x3,x2,x2
 lw x4,0(x0)
 addi x5,x0,1
 addi x6,x0,2
 addi x7,x0,4
 ebreak
