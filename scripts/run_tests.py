"""Assemble every program, run it on the Verilog CPU, compare with the model."""
import glob, os, random, subprocess, sys
import rv

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT); os.makedirs('build', exist_ok=True)

def random_program(seed, n=80):
    r = random.Random(seed); reg = lambda: f'x{r.randint(0,7)}'
    out = [f'addi x{i}, x0, {r.randint(-2048,2047)}' for i in range(1, 8)]
    for k in range(n):
        c = r.random()
        if c < .45: out.append(f'{r.choice(list(rv.R))} {reg()}, {reg()}, {reg()}')
        elif c < .60: out.append(f'{r.choice(list(rv.I))} {reg()}, {reg()}, {r.randint(-2048,2047)}')
        elif c < .66: out.append(f'{r.choice(list(rv.SH))} {reg()}, {reg()}, {r.randint(0,31)}')
        elif c < .76: out.append(f'lw {reg()}, {4*r.randint(0,7)}(x0)')
        elif c < .86: out.append(f'sw {reg()}, {4*r.randint(0,7)}(x0)')
        else:                                   # forward branch only, so it ends
            out.append(f'{r.choice(list(rv.B))} {reg()}, {reg()}, L{k}')
            out += [f'addi {reg()}, {reg()}, 1', f'sw {reg()}, 0(x0)', f'L{k}: nop']
    out.append('ebreak')
    return '\n'.join(out)

def check(name, src):
    words, prog = rv.assemble(src)
    hexfile = f'build/{name}.hex'
    open(hexfile, 'w').write(''.join(f'{w:08x}\n' for w in words))
    regs, stores, count = rv.run(prog)
    out = subprocess.run(['vvp', 'build/sim', f'+PROG={hexfile}'],
                         capture_output=True, text=True).stdout.split('\n')
    got_r = [l for l in out if l.startswith('R ')]
    got_m = [l for l in out if l.startswith('M ')]
    stats = [l for l in out if l.startswith('STATS')]
    ok = bool(stats) and got_r == regs and got_m == stores
    if ok:
        cyc, ins, st, fl = map(int, stats[0].split()[1:])
        ok = ins == count
        print(f'{"PASS" if ok else "FAIL"} {name:24} cycles={cyc:5} instr={ins:5} '
              f'CPI={cyc/ins:.2f} IPC={ins/cyc:.2f} stalls={st} flushes={fl}')
    else:
        print(f'FAIL {name}')
    return ok

subprocess.run(['iverilog', '-g2012', '-Wall', '-o', 'build/sim', 'rtl/alu.v', 'rtl/regfile.v',
                'rtl/decoder.v', 'rtl/cpu.v', 'tb/tb_cpu.v'], check=True)
results = [check(os.path.basename(f)[:-2], open(f).read()) for f in sorted(glob.glob('programs/*.s'))]
rand = [check(f'random_{s}', random_program(s)) for s in range(50)]
total = results + rand
print(f'\n{sum(total)}/{len(total)} passed')
sys.exit(0 if all(total) else 1)
