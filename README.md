# ECE447 Superscalar Processor (Final — Milestone 4)

Dual-issue 32-bit RISC superscalar processor (RV32I + `mul` + RV32F subset) supporting **Policies A, B, and C** selectable by parameter in `rtl/cpu_top.v`.

## Quick Start
Requires Python 3 (with Pillow for regenerating charts) and Icarus Verilog.
- Cross-platform: `python3 scripts/run_all.py` (or `python scripts/run_all.py` on Windows)
- Makefile (Linux/macOS/WSL/MSYS2): `make test`
- Waveform example: `gtkwave docs/waves/sheet_q2_renaming_C.vcd`

## Directory Structure
- `rtl/` — Verilog modules: `cpu.v` (M1), `cpu_ss.v` (M2 Policies A/B), `cpu_ooo.v` (M3 Policy C), `cpu_top.v` (unified wrapper), `alu.v`, `decoder.v`, `decode_ss.v`, `regfile.v`, `regfile_ss.v`, `fpu.v`
- `tb/` — Self-checking testbenches: `tb_cpu.v`, `tb_fpu.v`, `tb_ss.v`, `tb_ooo.v`, `tb_top.v`
- `programs/` — Benchmarks, directed tests (`d01`–`d11`, `t01`–`t15`), and course-sheet programs (`sheet_q1`–`q3`)
- `scripts/` — Assembler/golden ISS (`rv.py`), regression runners (`run_tests.py`, `test_fpu.py`, `run_m2.py`, `run_m3.py`, `evaluate_m4.py`, `run_all.py`)
- `docs/` — Milestone docs, `final_report.pdf` (`final_report.md`), `presentation_outline.md`, `course_sheet_analysis.md`, CSV counters, cycle tables, rename traces, waveforms (`waves/`), and evaluation charts (`charts/`)
