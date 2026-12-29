"""Cross-platform single-command regression runner for ECE447 Milestone 4."""
import os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

SCRIPTS = [
    ('Milestone 1 (scalar baseline)', 'scripts/run_tests.py'),
    ('FPU verification (102,048 vectors)', 'scripts/test_fpu.py'),
    ('Milestone 2 (Policies A & B)', 'scripts/run_m2.py'),
    ('Milestone 3 (Policy C OoO + renaming + ROB)', 'scripts/run_m3.py'),
    ('Milestone 4 (tb_top, NUM_ALU=4, tables & charts)', 'scripts/evaluate_m4.py'),
]

for label, script in SCRIPTS:
    print(f'\n=== {label}: {script} ===')
    res = subprocess.run([sys.executable, script])
    if res.returncode != 0:
        print(f'FAILED: {script} (exit {res.returncode})')
        sys.exit(res.returncode)

print('\nALL MILESTONES PASSED.')
