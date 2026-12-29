# ECE447 Final Presentation & Live Demo Outline (15 minutes + Q&A)

Target duration: **15 minutes** (10 min slides + 5 min live demo), followed by Q&A. Every team member should be prepared to explain and modify any module.

---

## Slide Outline (~10 min)

1. **Title & Team (0:30)** — Project title, course (ECE447, Nile University, Fall 2026), Dr. Ibrahim Qamar, team member names.
2. **Design Goals & ISA Subset (1:00)** — Dual-issue 32-bit RISC processor (RV32I + `mul` + RV32F subset: `fadd.s`, `fmul.s`, `flw`, `fsw`), unified 6-bit register numbering (`x0`–`x31`, `f0`–`f15`), 3 selectable execution policies (`POLICY = 0/1/2` in `cpu_top.v`).
3. **Architecture Evolution: M1 → M2 → M3 (2:00)**
   - M1: 5-stage scalar pipeline (`cpu.v`), forwarding + load-use stall, predict not-taken.
   - M2: Dual-issue in-order superscalar (`cpu_ss.v`), 4-entry fetch queue, scoreboard result-bus calendar (`cal_v`/`cal_rd`), 2 int ALUs + 3-cycle pipelined `MUL` + 3-cycle IEEE-754 FPU + LSU, Policies A & B.
   - M3: Out-of-order superscalar (`cpu_ooo.v`), `spec_rat`/`arch_rat` + 96 physical registers + 64-entry circular free list (1-cycle flush rollback), configurable instruction window with CDB wakeup & oldest-first select, 32-entry ROB for in-order commit, speculative stores deferred until commit, optional `BTFNT` predictor.
4. **Deep Dive: One Key Design Decision (1:30)** — *Choose one member to walk through in detail:*
   - **Recommended:** Circular free-list 1-cycle rollback invariant `(fl_tail - arch_fl_head) % 64 == 48` (how speculative physical registers are reclaimed instantaneously on branch misprediction with zero loops), **OR** the shift-register result-bus calendar (`cal_v`/`cal_rd`) handling RAW, WAW, completion order, and dual-bus contention in one structure.
5. **Hazard Handling & Renaming Proof (1:30)**
   - Show `sheet_q2_renaming.s` trace (`docs/m3_rename_trace.md`): `mul x7` renamed `P55 → P57` (WAW + WAR removed), `addi x21` renamed `P48 → P61` (WAR removed).
   - Hardware renaming achieves the exact same 13 cycles as manual renaming; 8,166 WAW + 7,245 WAR removed across 200 random programs.
6. **Verification Strategy (1:00)**
   - Golden Python ISS (`scripts/rv.py`), self-checking testbenches (`tb_cpu.v`, `tb_fpu.v`, `tb_ss.v`, `tb_ooo.v`, `tb_top.v`).
   - Coverage: 65/65 M1 + 102,048 FPU vectors + 1,195/1,195 M2 + 1,434/1,434 M3 + `cpu_top` end-to-end simulation.
7. **Performance Evaluation & Analysis (1:30)**
   - Show Figures 1–6 (`docs/charts/fig*.png`):
     - Policy B beats A on mixed int/FP workloads (up to 1.36× on `fp_array_x4`).
     - Policy C (`BTFNT=0`) beats B on `t07_waw_long` (`17` vs `19` cyc), while commit-time branch recovery penalizes forward-branch-heavy random tests.
     - Policy C (`BTFNT=1`) unlocks cross-iteration renaming & OoO: `fp_array_x4` drops `729 → 376` (**1.94×**, IPC **1.31**); `array_loop_x1` drops `902 → 462` (**1.95×**, IPC **1.26**); `bubble_sort` drops `389 → 241` (**1.61×**, IPC **1.20**).
     - Parameter sweep: `WIN_SIZE` saturates around 8–16; `NUM_ALU=4` matches `NUM_ALU=2` because `ISSUE_WIDTH=2`.
8. **Limitations & Future Work (0:30)** — Commit-time vs checkpointed branch recovery, store-to-load forwarding, widening issue/commit width to 4, FPGA synthesis & timing closure.

---

## Live Demo Script (~5 min)

Run from `ece447_milestone4/` (use MSYS2/WSL/Git Bash, or `python` on Windows):

1. **Show unified wrapper & renaming test in terminal (1:30):**
   ```sh
   vvp build/top_sim_0 +PROG=build/sheet_q2_renaming.hex
   vvp build/top_sim_1 +PROG=build/sheet_q2_renaming.hex
   vvp build/top_sim_2 +PROG=build/sheet_q2_renaming.hex
   vvp build/C +PROG=build/sheet_q2_renaming.hex +RENAME | grep REN
   ```
   Point out `mul x7` (`P55 -> P57`, `WAW=1, WAR=1`) and `addi x21` (`P48 -> P61`, `WAR=1`).

2. **Show loop speedup with `BTFNT=1` (1:00):**
   ```sh
   vvp build/C       +PROG=build/fp_array_x4.hex | grep STATS
   vvp build/C_btfnt +PROG=build/fp_array_x4.hex | grep STATS
   ```
   Contrast `773` cycles (78 flushes) vs `376` cycles (2 flushes, IPC **1.31**).

3. **Open GTKWave waveform (2:00):**
   ```sh
   gtkwave docs/waves/sheet_q2_renaming_C.vcd
   ```
   Signals to add under `tb_ooo.dut`:
   - `clk`, `pc`, `rob_head`, `rob_tail`, `rob_cnt`, `fl_cnt`
   - `disp_ok[0]`, `disp_ok[1]`, `dp_oldp[0]`, `dp_newp[0]`, `dp_oldp[1]`, `dp_newp[1]`
   - `sel_v[0]`, `sel_v[1]`, `cdb_v[0]`, `cdb_v[1]`, `cm_v[0]`, `cm_v[1]`

   Walk through one cycle where `mul x7` renames while `add x8` still reads `P55`, and where `cm_v` commits strictly in program order.

4. **Show regression summary (0:30):** Point to `docs/m4_summary.csv`, `docs/charts/`, and `docs/final_report.pdf`.
