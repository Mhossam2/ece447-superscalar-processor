"""Random and corner-case vectors for the FPU, checked against the reference model."""
import os, random, subprocess, sys
import rv
os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); os.makedirs('build', exist_ok=True)
r = random.Random(1)
EDGE = [0, 1, 2, 0x007fffff, 0x00800000, 0x00800001, 0x3f800000, 0x3f800001, 0x33800000,
        0x34000000, 0x7f7fffff, 0x7f800000, 0x7fc00000, 0x7f800001, 0x4b800000, 0x00ffffff]
EDGE += [e | 0x80000000 for e in EDGE]
def rnd():
    c = r.random()
    if c < .2: return r.choice(EDGE)
    if c < .5: return r.getrandbits(32)
    exp = r.choice([0, 1, 2, 24, 63, 64, 126, 127, 128, 150, 190, 253, 254]) if c < .75 else r.randint(115, 140)
    return r.getrandbits(1) << 31 | exp << 23 | r.getrandbits(23)
vec = [(m, a, b) for m in (0, 1) for a in EDGE for b in EDGE]
vec += [(r.getrandbits(1), rnd(), rnd()) for _ in range(100000)]
with open('build/fpu.hex', 'w') as f:
    for m, a, b in vec:
        f.write(f'{m:02x}{a:08x}{b:08x}{rv.fop("fmul.s" if m else "fadd.s", a, b):08x}\n')
subprocess.run(['iverilog', '-g2012', '-o', 'build/fpu_sim', 'rtl/fpu.v', 'tb/tb_fpu.v'], check=True)
out = subprocess.run(['vvp', 'build/fpu_sim', f'+N={len(vec)}'], capture_output=True, text=True).stdout
print(out.strip())
sys.exit(0 if 'errors=0' in out else 1)
