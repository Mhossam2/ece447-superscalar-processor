# Same-address store/load/fstore/fload ordering with long FP ops in flight
lui x1, 0x3f800
sw x1, 0(x0)
flw f1, 0(x0)
lui x2, 0x40000
sw x2, 0(x0)
flw f2, 0(x0)
fmul.s f3, f1, f2
fsw f3, 0(x0)
lw x3, 0(x0)
sw x3, 4(x0)
flw f4, 4(x0)
fadd.s f5, f4, f1
fsw f5, 8(x0)
lw x4, 8(x0)
ebreak
