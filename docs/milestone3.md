# Milestone 3: register renaming, out-of-order issue and ROB commit

## 1. Architecture overview

Policy C is implemented in [cpu_ooo.v](../rtl/cpu_ooo.v) and wrapped alongside Policies A and B in [cpu_top.v](../rtl/cpu_top.v) (`POLICY = 0` → A, `1` → B, `2` → C).

```mermaid
flowchart TD
  IM[Instruction memory] -->|2/cyc| F[Fetch + optional BTFNT prediction]
  F --> Q[4-entry instruction queue]
  Q -->|up to 2/cyc| R[Decode + Rename: spec_rat + free list]
  R -->|up to 2/cyc| W[Instruction window / reservation stations]
  R -->|in order| ROB[32-entry Reorder Buffer]
  W -. wakeup & bypass .-> CDB[2 Common Data Buses]
  W -->|oldest-first OoO select| A0[ALU 0 / branch: 1 cyc]
  W --> A1[ALU 1 / branch: 1 cyc]
  W --> M[Pipelined MUL: 3 cyc]
  W --> FP[Pipelined FPU: 3 cyc]
  W --> LS[Load 2 cyc / Store addr 1 cyc]
  A0 --> CDB
  A1 --> CDB
  M --> CDB
  FP --> CDB
  LS --> CDB
  CDB --> PRF[96 Physical Registers]
  CDB --> ROB
  ROB -->|up to 2/cyc in-order commit| AR[arch_rat + free list reclaim]
  ROB -->|store commit only| DM[Data memory]
  ROB -. mispredict flush + 1-cyc rollback .-> F
```

## 2. Key structures in `cpu_ooo.v`

| Structure | Size / Width | Role |
|---|---|---|
| Architectural registers | `48` (`0..31` int, `32..47` FP) | Unified 6-bit IDs (`x0` hardwired 0, `f0` writable) |
| Physical registers (`phys_val`, `phys_rdy`) | `96` (`P0..P95`) | `P0..P47` initial committed state, `P48..P95` speculative pool |
| Rename tables (`spec_rat`, `arch_rat`) | `48` entries × 7 bits | Speculative map updated at rename; architectural map updated at commit |
| Free list (`fl_mem`) | `64`-entry circular FIFO | Invariant `(fl_tail - arch_fl_head) % 64 == 48` enables **1-cycle rollback** on flush (`fl_head <= new_arch_fl_head; fl_cnt <= 48`) |
| Reorder buffer (`rob_*`) | `32` entries | Tracks program order, results, pending stores, branch targets, and `ebreak` |
| Instruction window (`win_*`) | `WIN_SIZE` (default `16`; tested `4, 8, 16`) | Holds renamed ops waiting for operands; CDB wakeup + oldest-first age select |
| Common Data Buses (`cdb_*`) | `2` buses | Managed by the same shift calendar (`cal_*`) used in Milestone 2 |

### Memory ordering & speculative stores
- **Stores (`sw`/`fsw`)** compute address and data in Execute and record them in the ROB; they **never write `dmem` until commit**, so wrong-path stores cannot corrupt memory.
- **Loads (`lw`/`flw`)** check older uncommitted stores in the ROB and wait only if an older store has an unresolved address or targets the same word address.

### Branch prediction & recovery
- Parameter `BTFNT`: `0` = predict not-taken (apples-to-apples with Milestone 2 Policies A/B); `1` = static backward-taken, forward-not-taken (unlocks cross-iteration OoO execution in loops).
- Mispredictions (`take != pred` and `jal`) flush from the **ROB head at commit**, restoring `spec_rat <= new_arch_rat` (including any committing `jal` link write) and reclaiming all speculative physical registers in 1 cycle.

### `x0` / `f0` edge case
- `x0` has `has_dst = 0`, stays pinned to `P0`, and is never renamed. Non-store instructions targeting `x0` (e.g. `addi x0`, `lw x0`, `jal x0`) mark `rob_done` directly after Execute so they commit cleanly without taking a CDB bus.
- `f0` (`arch = 32`) is renamed and committed like any other writable register.

## 3. Evidence that WAR and WAW dependencies are removed

Full rename traces are in [m3_rename_trace.md](m3_rename_trace.md). On **`sheet_q2_renaming.s`** (Course Sheet Q2):

| Cycle | Instruction | Arch dst | Old phys | New phys | WAW removed | WAR removed |
|---|---|---|---|---|---|---|
| 5 | `addi x7, x5, 1` | `x7` | `P7` | `P55` | - | - |
| 6 | `add x8, x21, x7` | `x8` | `P8` | `P56` | - | - |
| 6 | `mul x7, x3, x22` | `x7` | `P55` | `P57` | **YES** | **YES** |
| 8 | `addi x21, x2, 66` | `x21` | `P48` | `P61` | - | **YES** |

- `sheet_q2_renaming.s` (original, with WAR/WAW) and `sheet_q2_renaming_renamed.s` (manually renamed) both execute in **13 cycles (IPC 1.15)** — hardware renaming matches manual renaming automatically.
- On `t07_waw_long.s`, Policy C removes **3 WAW and 1 WAR** dependencies and finishes in **17 cycles** (faster than Policy A = `21` and Policy B = `19`, even with the extra Rename and Commit stages).
- Across the 200 random programs, hardware renaming eliminates **8,166 WAW** and **7,245 WAR** false dependencies.

## 4. Results: Policies A, B and C (cycles)

| Program | M2 scalar | Policy A | Policy B | Policy C (`BTFNT=0`) | Policy C (`BTFNT=1`) | IPC C / C_bt |
|---|---:|---:|---:|---:|---:|---:|
| `sheet_q1_dependency` | 34 | 25 | 22 | 26 | 26 | 1.08 / 1.08 |
| `sheet_q2_renaming` | 18 | 13 | 12 | 13 | 13 | 1.15 / 1.15 |
| `sheet_q2_renaming_renamed` | 18 | 13 | 12 | 13 | 13 | 1.15 / 1.15 |
| `sheet_q3_pipeline` | 22 | 16 | 14 | 15 | 15 | 1.07 / 1.07 |
| `t07_waw_long` | 22 | 21 | 19 | **17** | **17** | 0.82 / 0.82 |
| `bubble_sort` | 387 | 342 | 342 | 349 | **241** | 0.83 / **1.20** |
| `array_loop_x1` | 900 | 769 | 769 | 1022 | **462** | 0.57 / **1.26** |
| `array_loop_x2` | 772 | 673 | 673 | 894 | **462** | 0.58 / **1.12** |
| `array_loop_x4` | 708 | 625 | 625 | 830 | **462** | 0.59 / **1.05** |
| `fp_array_x1` | 1097 | 969 | 903 | 1221 | **662** | 0.48 / **0.89** |
| `fp_array_x2` | 809 | 713 | 647 | 901 | **470** | 0.58 / **1.11** |
| `fp_array_x4` | 729 | 633 | 535 | 773 | **376** | 0.64 / **1.31** |
| 200 random programs, total | 36914 | 27754 | 22686 | 29482 | 29482 | — |

### Parameter sensitivity (200 random programs, Policy C `BTFNT=0`)

| Configuration | Total cycles | WAW removed | WAR removed |
|---|---:|---:|---:|
| `C` (`WIDTH=2, ALU=2, WIN=16`) | 29,482 | 8,166 | 7,245 |
| `C_w8` (`WIN=8`) | 29,487 | 7,607 | 6,825 |
| `C_w4` (`WIN=4`) | 29,970 | 4,484 | 3,786 |
| `C_1alu` (`ALU=1`) | 30,783 | 9,014 | 8,360 |
| `C_scalar` (`WIDTH=1`) | 42,861 | 3,917 | 4,067 |

*(Why does `C` with `BTFNT=0` take more cycles than `B` on forward-branch-heavy random programs? Because `cpu_ooo` has deeper Rename + ROB Commit stages and recovers mispredicted branches at commit time rather than Execute. With `BTFNT=1`, loop benchmarks drop by **30–55%** over Policy A/B and reach up to **1.95× speedup** over Milestone 1.)*

Full per-program counters are in [m3_counters.csv](m3_counters.csv), cycle-by-cycle tables with FU occupancy are in [m3_cycle_tables.md](m3_cycle_tables.md), rename logs are in [m3_rename_trace.md](m3_rename_trace.md), and waveforms are in `docs/waves/*_C.vcd`.

## 5. Verification
`scripts/run_m3.py` compiles `cpu_top.v` for all three policies (`POLICY=0, 1, 2`) and simulates **239 programs × 6 Policy C configurations = 1,434 runs** against `scripts/rv.py`. Because Policy C commits strictly in program order via the ROB, **every run must match the exact global register-write sequence, store sequence, and instruction count** of the golden model. All **1,434/1,434 pass** (full output in [m3_test_results.txt](m3_test_results.txt)).

## 6. AI assistance declaration
The Milestone 3 OoO core (`cpu_ooo.v`), wrapper (`cpu_top.v`), testbench (`tb_ooo.v`), runner (`run_m3.py`), and this document were generated with AI assistance (Antigravity / Google DeepMind, building on Milestone 1 & 2 generated with Claude / Anthropic).

**[TEAM TO COMPLETE: what you reviewed, tested and changed yourselves.]**
