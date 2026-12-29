"""Milestone 3 regression: Policy C (renaming + OoO window + ROB) vs golden model,
plus parameter sweeps (WIN_SIZE, NUM_ALU), rename proof, cycle tables, and VCDs."""
import csv, glob, os, random, subprocess, sys
import rv

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
os.makedirs('build', exist_ok=True)
os.makedirs('docs/waves', exist_ok=True)

RTL_C = ['rtl/alu.v', 'rtl/decoder.v', 'rtl/decode_ss.v', 'rtl/fpu.v', 'rtl/cpu_ooo.v', 'tb/tb_ooo.v']
CONFIGS = {
    'C':        (2, 2, 16, 0),   # ISSUE_WIDTH=2, NUM_ALU=2, WIN_SIZE=16, BTFNT=0 (fair vs A/B)
    'C_btfnt':  (2, 2, 16, 1),   # BTFNT=1 (backward-taken static predictor)
    'C_w8':     (2, 2, 8,  0),
    'C_w4':     (2, 2, 4,  0),
    'C_1alu':   (2, 1, 16, 0),
    'C_scalar': (1, 2, 16, 0),
}

for name, (width, alus, win, btfnt) in CONFIGS.items():
    subprocess.run([
        'iverilog', '-g2012',
        f'-Ptb_ooo.ISSUE_WIDTH={width}',
        f'-Ptb_ooo.NUM_ALU={alus}',
        f'-Ptb_ooo.WIN_SIZE={win}',
        f'-Ptb_ooo.BTFNT={btfnt}',
        '-o', f'build/{name}'
    ] + RTL_C, check=True)

# Also verify unified wrapper cpu_top elaborates for POLICY=0, 1, 2
for pol in (0, 1, 2):
    subprocess.run([
        'iverilog', '-g2012', f'-Pcpu_top.POLICY={pol}', '-o', f'build/top_check_{pol}',
        'rtl/alu.v', 'rtl/decoder.v', 'rtl/decode_ss.v', 'rtl/regfile_ss.v',
        'rtl/fpu.v', 'rtl/cpu_ss.v', 'rtl/cpu_ooo.v', 'rtl/cpu_top.v'
    ], check=True)

def random_program(seed, n=100):
    r = random.Random(seed)
    x = lambda: f'x{r.randint(0, 7)}'
    f = lambda: f'f{r.randint(0, 7)}'
    out = [f'addi x{i}, x0, {r.randint(-2048, 2047)}' for i in range(1, 8)]
    for i in range(8):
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

def simulate(cfg, hexfile, *extra):
    return subprocess.run(['vvp', f'build/{cfg}', f'+PROG={hexfile}', *extra],
                          capture_output=True, text=True).stdout.split('\n')

def check(cfg, name, src):
    words, prog = rv.assemble(src)
    hexfile = f'build/{name}.hex'
    if not os.path.exists(hexfile):
        open(hexfile, 'w').write(''.join(f'{w:08x}\n' for w in words))
    regs, stores, count = rv.run(prog)
    out = simulate(cfg, hexfile)
    tag = lambda t: [l for l in out if l.startswith(t)]
    if not tag('STATS'):
        return None, 'NO STATS'
    cyc, ins, flush, waw_rm, war_rm, dual_iss, dual_cm = map(int, tag('STATS')[0].split()[1:])
    got_r = tag('R ')
    got_m = tag('M ')
    # Policy C commits in program order, so global R and M sequences must match rv.py EXACTLY!
    if got_r != regs:
        return None, f'R mismatch (got {len(got_r)} vs exp {len(regs)})'
    if got_m != stores:
        return None, f'M mismatch (got {len(got_m)} vs exp {len(stores)})'
    if ins != count:
        return None, f'INS mismatch (got {ins} vs exp {count})'
    lost = list(map(int, tag('LOST')[0].split()[1:]))
    used = list(map(int, tag('USED')[0].split()[1:]))
    num_alu = CONFIGS[cfg][1]
    row = dict(
        program=name, config=cfg, cycles=cyc, instructions=ins,
        CPI=round(cyc/ins, 3), IPC=round(ins/cyc, 3), flushes=flush,
        waw_removed=waw_rm, war_removed=war_rm,
        dual_issue_cycles=dual_iss, dual_commit_cycles=dual_cm,
        lost_empty=lost[0], lost_full=lost[1], lost_control=lost[2], lost_drain=lost[3],
        util_int_alu=round((used[0] + used[2]) / (num_alu * cyc), 3),
        util_lsu=round(used[1] / cyc, 3), util_fpu=round(used[3] / cyc, 3),
    )
    return row, ''

# Load M2 A/B/scalar baseline from docs/m2_counters.csv for side-by-side comparison
m2_by = {}
if os.path.exists('docs/m2_counters.csv'):
    with open('docs/m2_counters.csv') as f:
        for r in csv.DictReader(f):
            m2_by[(r['program'], r['config'])] = int(r['cycles'])

named = sorted(glob.glob('programs/*.s') + glob.glob('programs/m2/*.s'))
tests = [(os.path.basename(f)[:-2], open(f).read()) for f in named]
tests += [(f'random_{s}', random_program(s)) for s in range(200)]

rows, fails = [], []
for name, src in tests:
    # Ensure hex is generated once for all configs
    words, _ = rv.assemble(src)
    open(f'build/{name}.hex', 'w').write(''.join(f'{w:08x}\n' for w in words))
    for cfg in CONFIGS:
        row, err = check(cfg, name, src)
        if row is None:
            fails.append((name, cfg, err))
        else:
            sc = m2_by.get((name, 'scalar'))
            row['speedup_vs_m2_scalar'] = round(sc / row['cycles'], 3) if sc else ''
            rows.append(row)

with open('docs/m3_counters.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, rows[0].keys())
    w.writeheader()
    w.writerows(rows)

by = {(r['program'], r['config']): r for r in rows}
print(f'{"program":26}{"Sc":>6}{"A":>6}{"B":>6}{"C":>6}{"C_bt":>6}{"IPC C":>7}{"IPC Bt":>7}{"WAW":>5}{"WAR":>5}')
for name, _ in tests:
    if not name.startswith('random') and (name, 'C') in by:
        c = by[(name, 'C')]
        cb = by[(name, 'C_btfnt')]
        sc = m2_by.get((name, 'scalar'), '-')
        a = m2_by.get((name, 'A'), '-')
        b = m2_by.get((name, 'B'), '-')
        print(f'{name:26}{str(sc):>6}{str(a):>6}{str(b):>6}{c["cycles"]:6}{cb["cycles"]:6}'
              f'{c["IPC"]:7.2f}{cb["IPC"]:7.2f}{c["waw_removed"]:5}{c["war_removed"]:5}')

print('\n--- Random 200 programs total cycles ---')
for k in ('scalar', 'A', 'B'):
    tot = sum(m2_by[(f'random_{s}', k)] for s in range(200) if (f'random_{s}', k) in m2_by)
    print(f'M2 {k:10} {tot}')
for k in CONFIGS:
    rs = [r for r in rows if r['config'] == k and r['program'].startswith('random')]
    print(f'M3 {k:10} {sum(r["cycles"] for r in rs)}  (WAW_rm={sum(r["waw_removed"] for r in rs)}, WAR_rm={sum(r["war_removed"] for r in rs)})')

print(f'\n{len(rows)}/{len(tests)*len(CONFIGS)} runs passed ({len(tests)} programs x {len(CONFIGS)} configurations)')
for x in fails[:15]:
    print('FAIL', *x)

# ---- Generate rename proof log for sheet_q2_renaming and t07_waw_long ----
def arch_name(n):
    return f'x{n}' if n < 32 else f'f{n-32}'

rename_md = ['# Register Renaming Evidence (Policy C, generated by scripts/run_m3.py)\n']
for name in ('sheet_q2_renaming', 'sheet_q1_dependency', 't07_waw_long', 't04_pair_war'):
    src = open(f'programs/m2/{name}.s').read()
    text = [l.split('#')[0].split(':')[-1].strip() for l in src.splitlines()]
    text = [l for l in text if l]
    out = simulate('C', f'build/{name}.hex', '+RENAME')
    ren_lines = [tuple(map(int, l.split()[1:])) for l in out if l.startswith('REN ')]
    rename_md += [
        f'## `{name}`', '',
        '| Cycle | Instr | Arch dst | Old phys | New phys | WAW removed | WAR removed |',
        '|---|---|---|---|---|---|---|'
    ]
    for cyc, idx, adst, oldp, newp, waw, war in ren_lines:
        rename_md.append(
            f'| {cyc} | `{text[idx]}` | `{arch_name(adst)}` | `P{oldp}` | `P{newp}` | '
            f'{"YES" if waw else "-"} | {"YES" if war else "-"} |'
        )
    rename_md.append('')
open('docs/m3_rename_trace.md', 'w').write('\n'.join(rename_md))

# ---- Cycle-by-cycle tables & waveforms for Policy C ----
def table_c(name):
    src = open(f'programs/m2/{name}.s').read()
    text = [l.split('#')[0].split(':')[-1].strip() for l in src.splitlines()]
    text = [l for l in text if l]
    _, prog = rv.assemble(src)
    out = simulate('C', f'build/{name}.hex', '+TRACE')
    issued = [tuple(map(int, l.split()[1:])) for l in out if l.startswith('I ')]
    if not issued:
        return ''
    last = max(c + lat + 1 for _, _, c, _, lat in issued)
    unit_names = ('ALU', 'LSU', 'MUL', 'FPU')
    occ = [[0] * last for _ in range(4)]
    md = [f'### {name}, policy C (OoO issue + renaming + ROB)', '',
          'I = issue (from window, may be out of order), E = execute, W = CDB write-back.', '',
          '| Instruction | Slot | ' + ' | '.join(map(str, range(1, last + 1))) + ' |',
          '|---' * (last + 2) + '|']
    for idx, slot, c, unit, lat in issued:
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

with open('docs/m3_cycle_tables.md', 'w') as f:
    f.write('# Milestone 3 Cycle-by-Cycle Execution (Policy C, generated by scripts/run_m3.py)\n\n')
    f.write('\n'.join(table_c(n) for n in ('sheet_q1_dependency', 'sheet_q2_renaming', 'sheet_q3_pipeline', 'mixed', 'order')))

for n in ('sheet_q1_dependency', 'sheet_q2_renaming', 'sheet_q3_pipeline', 'mixed', 'order'):
    simulate('C', f'build/{n}.hex', f'+VCD=docs/waves/{n}_C.vcd')

sys.exit(1 if fails else 0)
