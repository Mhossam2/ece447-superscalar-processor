# long FP op followed by short independent ops
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 fmul.s f3,f1,f2
 addi x2,x0,1
 addi x3,x0,2
 addi x4,x0,3
 add x5,x2,x3
 fadd.s f4,f3,f1
 ebreak
