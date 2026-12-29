# ebreak waits for slow results, ignores code after it
lui x1,0x3fc00
 sw x1,0(x0)
 lui x1,0x40000
 sw x1,4(x0)
 flw f1,0(x0)
 flw f2,4(x0)
 fmul.s f3,f1,f2
 ebreak
 sw x1,16(x0)
 addi x2,x0,2
 ebreak
