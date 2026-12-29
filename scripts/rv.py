"""Assembler and reference model (the 'golden' simulator) for our RV32 subset."""
import ctypes, re, struct, sys

R = {'add':(0,0),'sub':(0,0x20),'sll':(1,0),'slt':(2,0),'xor':(4,0),'srl':(5,0),
     'sra':(5,0x20),'or':(6,0),'and':(7,0),'mul':(0,1)}
I = {'addi':0,'slti':2,'xori':4,'ori':6,'andi':7}
SH = {'slli':(1,0),'srli':(5,0),'srai':(5,0x20)}
B = {'beq':0,'bne':1,'blt':4,'bge':5}

def parse(src):
    labels, ins = {}, []
    for line in src.splitlines():
        line = line.split('#')[0].strip()
        while ':' in line:
            name, line = line.split(':', 1)
            labels[name.strip()] = len(ins) * 4
            line = line.strip()
        if line:
            ins.append([t for t in re.split(r'[\s,()]+', line) if t])
    return labels, ins

def assemble(src):
    labels, ins = parse(src)
    def reg(t):
        if t[0] == 'f':                       # f0..f15 -> 32..47 in the model
            n = int(t[1:])
            if not 0 <= n < 16: raise ValueError('bad FP register ' + t)
            return 32 + n
        return int(t[1:])
    def num(t, lo=-2048, hi=2047):
        v = int(t, 0)
        if not lo <= v <= hi: raise ValueError(f'immediate out of range: {t}')
        return v
    words, prog = [], []
    for n, t in enumerate(ins):
        pc, op, a = n * 4, t[0].lower(), t[1:]
        if op in R:
            f3, f7 = R[op]; d, s1, s2 = map(reg, a)
            w = f7<<25 | s2<<20 | s1<<15 | f3<<12 | d<<7 | 0x33; p = (op, d, s1, s2)
        elif op in I:
            d, s1, i = reg(a[0]), reg(a[1]), num(a[2])
            w = (i&0xfff)<<20 | s1<<15 | I[op]<<12 | d<<7 | 0x13; p = (op, d, s1, i)
        elif op in SH:
            f3, f7 = SH[op]; d, s1, i = reg(a[0]), reg(a[1]), num(a[2], 0, 31)
            w = f7<<25 | i<<20 | s1<<15 | f3<<12 | d<<7 | 0x13; p = (op, d, s1, i)
        elif op == 'lw':                       # lw x1, 8(x2)
            d, i, s1 = reg(a[0]), num(a[1]), reg(a[2])
            w = (i&0xfff)<<20 | s1<<15 | 2<<12 | d<<7 | 0x03; p = (op, d, s1, i)
        elif op == 'sw':                       # sw x1, 8(x2)
            s2, i, s1 = reg(a[0]), num(a[1]), reg(a[2])
            w = (i>>5&0x7f)<<25 | s2<<20 | s1<<15 | 2<<12 | (i&31)<<7 | 0x23; p = (op, s2, s1, i)
        elif op in B:
            s1, s2 = reg(a[0]), reg(a[1]); o = labels[a[2]] - pc
            w = ((o>>12&1)<<31 | (o>>5&0x3f)<<25 | s2<<20 | s1<<15 | B[op]<<12 |
                 (o>>1&0xf)<<8 | (o>>11&1)<<7 | 0x63); p = (op, s1, s2, o)
        elif op in ('fadd.s', 'fmul.s'):
            d, s1, s2 = map(reg, a); f7 = 0 if op == 'fadd.s' else 8
            w = f7<<25 | (s2-32)<<20 | (s1-32)<<15 | (d-32)<<7 | 0x53; p = (op, d, s1, s2)
        elif op == 'flw':
            d, i, s1 = reg(a[0]), num(a[1]), reg(a[2])
            w = (i&0xfff)<<20 | s1<<15 | 2<<12 | (d-32)<<7 | 0x07; p = ('lw', d, s1, i)
        elif op == 'fsw':
            s2, i, s1 = reg(a[0]), num(a[1]), reg(a[2])
            w = (i>>5&0x7f)<<25 | (s2-32)<<20 | s1<<15 | 2<<12 | (i&31)<<7 | 0x27; p = ('sw', s2, s1, i)
        elif op == 'jal':
            d = reg(a[0]); o = labels[a[1]] - pc
            w = ((o>>20&1)<<31 | (o>>1&0x3ff)<<21 | (o>>11&1)<<20 | (o>>12&0xff)<<12 |
                 d<<7 | 0x6f); p = (op, d, o)
        elif op == 'lui':
            d, i = reg(a[0]), num(a[1], 0, 0xfffff)
            w = i<<12 | d<<7 | 0x37; p = (op, d, i)
        elif op == 'nop':    w, p = 0x13, ('nop',)
        elif op == 'ebreak': w, p = 0x00100073, ('ebreak',)
        else: raise ValueError('unknown instruction ' + op)
        words.append(w & 0xffffffff); prog.append(p)
    return words, prog

M32 = 0xffffffff
def signed(v): return v - (1<<32) if v & 0x80000000 else v

def fop(op, a, b):
    """Single precision: compute in double, round once to float (exact for + and *)."""
    x, y = (struct.unpack('<f', struct.pack('<I', v))[0] for v in (a, b))
    r = x + y if op == 'fadd.s' else x * y
    if r != r: return 0x7fc00000
    return struct.unpack('<I', struct.pack('<f', ctypes.c_float(r).value))[0]

def run(prog, limit=100000):
    x, mem, pc, regs, stores, count = [0]*48, [0]*1024, 0, [], [], 0
    f = {'add':lambda a,b:a+b, 'sub':lambda a,b:a-b, 'and':lambda a,b:a&b,
         'or':lambda a,b:a|b, 'xor':lambda a,b:a^b, 'sll':lambda a,b:a<<(b&31),
         'srl':lambda a,b:a>>(b&31), 'sra':lambda a,b:signed(a)>>(b&31),
         'slt':lambda a,b:int(signed(a)<signed(b)), 'mul':lambda a,b:a*b}
    def write(d, v):
        if d:
            x[d] = v & M32; regs.append(f'R {d} {x[d]:08x}')
    while count < limit:
        p = prog[pc//4] if pc//4 < len(prog) else ('nop',)
        op, nxt = p[0], pc + 4
        count += 1
        if op == 'ebreak': return regs, stores, count
        if op in R: write(p[1], f[op](x[p[2]], x[p[3]]))
        elif op in I or op in SH: write(p[1], f[op[:-1]](x[p[2]], p[3] & M32))
        elif op in ('fadd.s', 'fmul.s'): write(p[1], fop(op, x[p[2]], x[p[3]]))
        elif op == 'lw': write(p[1], mem[((x[p[2]]+p[3])>>2) & 1023])
        elif op == 'sw':
            addr = ((x[p[2]]+p[3])>>2) & 1023
            mem[addr] = x[p[1]]; stores.append(f'M {addr} {x[p[1]]:08x}')
        elif op in B:
            a, b = x[p[1]], x[p[2]]
            if {'beq':a==b, 'bne':a!=b, 'blt':signed(a)<signed(b), 'bge':signed(a)>=signed(b)}[op]:
                nxt = pc + p[3]
        elif op == 'jal': write(p[1], pc + 4); nxt = pc + p[2]
        elif op == 'lui': write(p[1], p[2] << 12)
        pc = nxt
    raise RuntimeError('program never reached ebreak')
