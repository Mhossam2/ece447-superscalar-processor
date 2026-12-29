"""Milestone 2 regression: policies A and B (plus a scalar reference) against the model."""
import csv, glob, os, random, subprocess, sys
import rv
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT); os.makedirs('build', exist_ok=True); os.makedirs('docs', exist_ok=True)

RTL = ['rtl/alu.v', 'rtl/decoder.v', 'rtl/decode_ss.v', 'rtl/regfile_ss.v', 'rtl/fpu.v',
       'rtl/cpu_ss.v', 'tb/tb_ss.v']
CONFIGS = {'scalar': (0, 1, 2), 'A': (0, 2, 2), 'B': (1, 2, 2), 'A_1alu': (0, 2, 1), 'B_1alu': (1, 2, 1)}
for name, (pol, width, alus) in CONFIGS.items():
    subprocess.run(['iverilog', '-g2012', f'-Ptb_ss.POLICY={pol}', f'-Ptb_ss.ISSUE_WIDTH={width}',
                    f'-Ptb_ss.NUM_ALU={alus}', '-o', f'build/{name}'] + RTL, check=True)

def random_program(seed, n=100):
    r = random.Random(seed)
    x = lambda: f'x{r.randint(0, 7)}'
    f = lambda: f'f{r.randint(0, 7)}'
    out = [f'addi x{i}, x0, {r.randint(-2048, 2047)}' for i in range(1, 8)]
    for i in range(8):                      # FP registers start with interesting values
        hi = r.choice([0x3f800, 0x40000, 0xbfc00, 0x7f7ff, 0x7f800, 0x00800, 0x00001, r.getrandbits(20)])
        out += [f'lui x1, {hi}', f'sw x1, {4*i}(x0)', f'flw f{i}, {4*i}(x0)']
    for k in range(n):
        c = r.random()
        addr = f'{4*r.randint(0, 7)}(x0)'
        if   c < .22: out.append(f'{r.choice(list(rv.R))} {x()}, {x()}, {x()}')
        elif c < .34: out.append(f'{r.choice(list(rv.I))} {x()}, {x()}, {r.randint(-2048, 2047)}')
        elif c < .40: out.append(f'{r.choice(list(rv.SH))} {x()}, {x()}, {r.randint(0, 31)}')
        elif c < .48: out.append(f'lw {x()}, {addr}')
        elif c < .54: out.append(f'sw {x()}, {addr}')
        elif c < .62: out.append(f'flw {f()}, {addr}')
        elif c < .68: out.append(f'fsw {f()}, {addr}')
        elif c < .90: out.append(f'{r.choice(["fadd.s", "fmul.s"])} {f()}, {f()}, {f()}')
        else:
            out.append(f'{r.choice(list(rv.B))} {x()}, {x()}, L{k}')
            out += [f'addi {x()}, {x()}, 1', f'fsw {f()}, {addr}', f'L{k}: nop']
    out.append('ebreak')
    return '\n'.join(out)

def per_reg(lines):
    d = {}
    for l in lines:
        _, reg, val = l.split(); d.setdefault(reg, []).append(val)
    return d

def simulate(cfg, hexfile, *extra):
    return subprocess.run(['vvp', f'build/{cfg}', f'+PROG={hexfile}', *extra],
                          capture_output=True, text=True).stdout.split('\n')

LOST = ['empty', 'raw', 'waw', 'order', 'unit', 'bus', 'control', 'drain']
def check(cfg, name, src):
    words, prog = rv.assemble(src)
    hexfile = f'build/{name}.hex'
    open(hexfile, 'w').write(''.join(f'{w:08x}\n' for w in words))
    regs, stores, count = rv.run(prog)
    out = simulate(cfg, hexfile)
    tag = lambda t: [l for l in out if l.startswith(t)]
    if not tag('STATS'): return None
    cyc, ins, flush, war, dual = map(int, tag('STATS')[0].split()[1:])
    got = tag('R ')
    same = got == regs if CONFIGS[cfg][0] == 0 else per_reg(got) == per_reg(regs)
    if not (same and tag('M ') == stores and ins == count): return None
    row = dict(program=name, config=cfg, cycles=cyc, instructions=ins, CPI=round(cyc/ins, 3),
               IPC=round(ins/cyc, 3), flushes=flush, war_pairs=war, dual_issue_cycles=dual)
    row.update({'lost_' + k: int(v) for k, v in zip(LOST, tag('LOST')[0].split()[1:])})
    used = list(map(int, tag('USED')[0].split()[1:]))
    row.update(util_int_alu=round((used[0] + used[2]) / (CONFIGS[cfg][2] * cyc), 3),
               util_lsu=round(used[1] / cyc, 3), util_fpu=round(used[3] / cyc, 3))
    return row

named = sorted(glob.glob('programs/*.s') + glob.glob('programs/m2/*.s'))
tests = [(os.path.basename(f)[:-2], open(f).read()) for f in named]
tests += [(f'random_{s}', random_program(s)) for s in range(200)]
rows, fails = [], []
for name, src in tests:
    for cfg in CONFIGS:
        row = check(cfg, name, src)
        if (row is None): fails.append((name, cfg))
        else: rows.append(row)

# Measure M1 scalar baseline cycles for programs that use only M1 instructions
m1_cycles = {}
if os.path.exists('build/sim'):
    for name, src in tests:
        if name.startswith('random') or name.startswith('fp_') or any(
            k in src for k in ('fadd.s', 'fmul.s', 'flw', 'fsw')
        ):
            continue
        out = subprocess.run(['vvp', 'build/sim', f'+PROG=build/{name}.hex'],
                             capture_output=True, text=True).stdout.split('\n')
        st = [l for l in out if l.startswith('STATS')]
        if st:
            m1_cycles[name] = int(st[0].split()[1])

by = {(r['program'], r['config']): r for r in rows}
for r in rows:
    sc = by.get((r['program'], 'scalar'))
    r['speedup_vs_scalar'] = round(sc['cycles'] / r['cycles'], 3) if sc else ''
    m1 = m1_cycles.get(r['program'])
    r['speedup_vs_m1'] = round(m1 / r['cycles'], 3) if m1 else ''

with open('docs/m2_counters.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, rows[0].keys()); w.writeheader(); w.writerows(rows)
print(f'{"program":24}{"M1":>6}{"scalar":>7}{"A":>6}{"B":>6}{"IPC A":>7}{"IPC B":>7}{"Spd A":>7}{"Spd B":>7}')
for name, _ in tests:
    if not name.startswith('random') and all((name, c) in by for c in ('scalar', 'A', 'B')):
        s, a, b = (by[name, c] for c in ('scalar', 'A', 'B'))
        m1_s = str(m1_cycles[name]) if name in m1_cycles else '-'
        sp_a = f'{a["speedup_vs_m1"]:.2f}*' if name in m1_cycles else f'{a["speedup_vs_scalar"]:.2f}'
        sp_b = f'{b["speedup_vs_m1"]:.2f}*' if name in m1_cycles else f'{b["speedup_vs_scalar"]:.2f}'
        print(f'{name:24}{m1_s:>6}{s["cycles"]:7}{a["cycles"]:6}{b["cycles"]:6}'
              f'{a["IPC"]:7.2f}{b["IPC"]:7.2f}{sp_a:>7}{sp_b:>7}')
print('(* speedup vs Milestone 1 scalar; others vs M2 scalar baseline)')
for c in CONFIGS:
    rs = [r for r in rows if r['config'] == c and r['program'].startswith('random')]
    print(f'random total cycles {c:8} {sum(r["cycles"] for r in rs)}')
print(f'\n{len(rows)}/{len(tests)*len(CONFIGS)} runs passed ({len(tests)} programs x {len(CONFIGS)} configurations)')
for x in fails[:10]: print('FAIL', *x)

# ---- cycle-by-cycle tables ----
def table(name, cfg):
    src = open(f'programs/m2/{name}.s').read()
    text = [l.split('#')[0].split(':')[-1].strip() for l in src.splitlines()]
    text = [l for l in text if l]
    _, prog = rv.assemble(src)
    rv_lines = [l.split() for l in simulate(cfg, f'build/{name}.hex', '+TRACE') if l.startswith('I ')]
    issued = [tuple(map(int, l[1:])) for l in rv_lines]
    last = max(c + lat + 1 for _, _, _, c, _, lat in issued)
    md = [f'### {name}, policy {cfg}', '', 'I = issue (decode), E = execute, W = write-back.', '',
          '| Instruction | Slot | ' + ' | '.join(map(str, range(1, last + 1))) + ' |',
          '|---' * (last + 2) + '|']
    unit_names = ('ALU', 'LSU', 'MUL', 'FPU')
    occ = [[0] * last for _ in range(4)]
    for _, idx, slot, c, unit, lat in issued:
        cells = [''] * last
        cells[c - 1] = 'I'
        for k in range(lat):
            if c + k < last:
                cells[c + k] = 'E' + ('' if lat == 1 else str(k + 1))
                occ[unit][c + k] += 1
        if prog[idx][0] not in ('sw', 'beq', 'bne', 'blt', 'bge', 'ebreak', 'nop') and c + lat < last:
            cells[c + lat] = 'W'
        md.append(f'| `{text[idx]}` | {slot} | ' + ' | '.join(cells) + ' |')
    md += ['', '**Functional-unit occupancy (instructions in Execute per cycle)**', '',
           '| Unit | | ' + ' | '.join(map(str, range(1, last + 1))) + ' |',
           '|---' * (last + 2) + '|']
    for u_idx, u_name in enumerate(unit_names):
        md.append(f'| {u_name} | | ' + ' | '.join(str(x) if x else '' for x in occ[u_idx]) + ' |')
    return '\n'.join(md) + '\n'

TABLE_PROGS = ('mixed', 'order', 'sheet_q1_dependency', 'sheet_q2_renaming',
               'sheet_q2_renaming_renamed', 'sheet_q3_pipeline')
with open('docs/m2_cycle_tables.md', 'w') as f:
    f.write('# Cycle-by-cycle execution (generated by scripts/run_m2.py)\n\n')
    f.write('\n'.join(table(n, c) for n in TABLE_PROGS for c in ('A', 'B')))
os.makedirs('docs/waves', exist_ok=True)
for n in ('mixed', 'order', 'sheet_q1_dependency', 'sheet_q2_renaming', 'sheet_q3_pipeline'):
    for c in ('A', 'B'):
        simulate(c, f'build/{n}.hex', f'+VCD=docs/waves/{n}_{c}.vcd')
sys.exit(1 if fails else 0)
