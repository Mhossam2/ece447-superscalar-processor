# two memory ops compete for one load/store unit
addi x1,x0,9
 addi x2,x0,8
 sw x1,0(x0)
 sw x2,4(x0)
 lw x3,0(x0)
 lw x4,4(x0)
 add x5,x3,x4
 ebreak
