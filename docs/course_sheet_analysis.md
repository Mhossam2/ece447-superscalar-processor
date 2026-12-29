# Superscalar & VLIW Sheet — Mandatory Test Program Analysis

This document maps the course-sheet programs onto our RV32I + MUL + RV32F ISA, lists all RAW, WAR, and WAW dependencies, shows the theoretical sheet-model ALU schedules, and summarizes the actual Verilog simulation results from [cpu_ss.v](../rtl/cpu_ss.v). Full cycle-by-cycle Verilog pipeline tables and functional-unit occupancy are in [m2_cycle_tables.md](m2_cycle_tables.md), and waveforms are in `docs/waves/sheet_q*.vcd`.

## Register Mapping Conventions

Because RISC-V `x0` is hardwired to zero and integer/FP registers live in separate files (`x0`–`x31`, `f0`–`f15`), the sheet programs use the following mapping:

| Sheet notation | RV32 mapping | Reason |
|---|---|---|
| `R0` (writable) | `x21` | `x0` is always zero in RISC-V |
| `R1`–`R20` (int) | `x1`–`x20` | Direct 1-to-1 mapping |
| Constant `2` in `* 2` | `x22` (= 2) | ISA uses register `mul` (no immediate multiply) |
| FP regs in Q1 (`R5, R7, R10, R11, R12, R14`) | `f5, f7, f10, f11, f12, f14` | Separate FP register file (all fit in `f0`–`f15`) |
| `Comp R6, R6` (Q3) | `xori x6, x6, -1` | Bitwise one's complement |
| Q2 renamed temps (`R7` v1, `R7` v2, `R0` new) | `x23, x24, x25` | Eliminates false WAR/WAW dependencies |

---

## Q1: 12-Instruction Dependency Test (`programs/m2/sheet_q1_dependency.s`)

### Kernel
| # | Sheet | RV32 | Unit |
|---|---|---|---|
| 1 | `R4 ← R4 + R7` | `add x4, x4, x7` | I-ALU |
| 2 | `R5 ← R14 f+ R11` | `fadd.s f5, f14, f11` | FP-ALU |
| 3 | `R2 ← R4 * 2` | `mul x2, x4, x22` | I-ALU / MUL |
| 4 | `R0 ← R2 - 3` | `addi x21, x2, -3` | I-ALU |
| 5 | `R10 ← R5 f+ R7` | `fadd.s f10, f5, f7` | FP-ALU |
| 6 | `R3 ← R4 - 5` | `addi x3, x4, -5` | I-ALU |
| 7 | `R15 ← R3 + R1` | `add x15, x3, x1` | I-ALU |
| 8 | `R12 ← R10 f* R5` | `fmul.s f12, f10, f5` | FP-ALU |
| 9 | `R16 ← R15 + R9` | `add x16, x15, x9` | I-ALU |
| 10 | `R6 ← R16 + R9` | `add x6, x16, x9` | I-ALU |
| 11 | `R8 ← R14 + 8` | `addi x8, x14, 8` | I-ALU |
| 12 | `R20 ← R8 - 1` | `addi x20, x8, -1` | I-ALU |

### Data Dependencies
- **RAW (true dependencies):**
  - `1 → 3` (`R4`), `1 → 6` (`R4`)
  - `2 → 5` (`R5`), `2 → 8` (`R5`)
  - `3 → 4` (`R2`)
  - `5 → 8` (`R10`)
  - `6 → 7` (`R3`)
  - `7 → 9` (`R15`)
  - `9 → 10` (`R16`)
  - `11 → 12` (`R8`)
- **WAR (anti-dependencies):** None between distinct instructions (only instruction 1 reads and writes its own destination `R4`). Separating integer and FP register files loses no dependencies (`R7` and `R14` are read-only in both domains).
- **WAW (output dependencies):** None — all 12 destination registers (`R4, R5, R2, R0, R10, R3, R15, R12, R16, R6, R8, R20`) are distinct.

### Theoretical Sheet Model (2 I-ALU, 1 FP-ALU, 1-cycle latency)

**In-Order Issue (7 cycles):**

| Cycle | I ALU 1 | I ALU 2 | FP ALU |
|---|---|---|---|
| 1 | 1 (`R4`) | — | 2 (`R5`) |
| 2 | 3 (`R2`) | — | — |
| 3 | 4 (`R0`) | 6 (`R3`) | 5 (`R10`) |
| 4 | 7 (`R15`) | — | 8 (`R12`) |
| 5 | 9 (`R16`) | — | — |
| 6 | 10 (`R6`) | 11 (`R8`) | — |
| 7 | 12 (`R20`) | — | — |

**Out-of-Order Issue (5 cycles — critical path `1 → 6 → 7 → 9 → 10`):**

| Cycle | I ALU 1 | I ALU 2 | FP ALU |
|---|---|---|---|
| 1 | 1 (`R4`) | 11 (`R8`) | 2 (`R5`) |
| 2 | 3 (`R2`) | 6 (`R3`) | 5 (`R10`) |
| 3 | 4 (`R0`) | 7 (`R15`) | 8 (`R12`) |
| 4 | 9 (`R16`) | 12 (`R20`) | — |
| 5 | 10 (`R6`) | — | — |

### Actual Verilog Simulation (`cpu_ss.v`, includes init + `ebreak`)
- **M2 scalar:** 34 cycles
- **Policy A (in-order completion):** 25 cycles (IPC = 1.12, **1.36×** vs M2 scalar)
- **Policy B (out-of-order completion):** 22 cycles (IPC = 1.27, **1.54×** vs M2 scalar)

*(In our hardware model, `mul` and `fadd.s`/`fmul.s` take 3 cycles rather than 1, so Policy B pulls independent integer instructions ahead of the 3-cycle FP ops.)*

---

## Q2: 8-Instruction Renaming Test (`programs/m2/sheet_q2_renaming.s`)

### Kernel
| # | Original | Renamed | Unit |
|---|---|---|---|
| 1 | `R5 ← R1 + 3` (`addi x5, x1, 3`) | `addi x5, x1, 3` | I-ALU |
| 2 | `R7 ← R5 + 1` (`addi x7, x5, 1`) | `addi x23, x5, 1` (`T1`) | I-ALU |
| 3 | `R8 ← R0 + R7` (`add x8, x21, x7`) | `add x8, x21, x23` | I-ALU |
| 4 | `R7 ← R3 * 2` (`mul x7, x3, x22`) | `mul x24, x3, x22` (`T2`) | I-ALU / MUL |
| 5 | `R11 ← R1 + 7` (`addi x11, x1, 7`) | `addi x11, x1, 7` | I-ALU |
| 6 | `R12 ← R11 + R10` (`add x12, x11, x10`) | `add x12, x11, x10` | I-ALU |
| 7 | `R6 ← R12 + R7` (`add x6, x12, x7`) | `add x6, x12, x24` | I-ALU |
| 8 | `R0 ← R2 + 66` (`addi x21, x2, 66`) | `addi x25, x2, 66` (`T3`) | I-ALU |

### Data Dependencies
- **RAW (true):** `1 → 2` (`R5`), `2 → 3` (`R7`), `4 → 7` (`R7`), `5 → 6` (`R11`), `6 → 7` (`R12`)
- **WAR (false — removed by renaming):** `3 → 4` (`R7`), `3 → 8` (`R0`)
- **WAW (false — removed by renaming):** `2 → 4` (`R7`)

### Theoretical Sheet Model (4 I-ALU, 1-cycle latency, OOO Issue)

**Before renaming (preserving WAR/WAW strictly after reader — 5 cycles):**

| Cycle | I ALU 1 | I ALU 2 | I ALU 3 | I ALU 4 |
|---|---|---|---|---|
| 1 | 1 (`R5`) | 5 (`R11`) | — | — |
| 2 | 2 (`R7`) | 6 (`R12`) | — | — |
| 3 | 3 (`R8`) | — | — | — |
| 4 | 4 (`R7`) | 8 (`R0`) | — | — |
| 5 | 7 (`R6`) | — | — | — |

*(If operands are captured at issue before commit, instructions 4 and 8 can issue in cycle 3 for 4 cycles total.)*

**After renaming (3 cycles — matches critical paths `1 → 2 → 3` and `5 → 6 → 7`):**

| Cycle | I ALU 1 | I ALU 2 | I ALU 3 | I ALU 4 |
|---|---|---|---|---|
| 1 | 1 (`R5`) | 4 (`T2`) | 5 (`R11`) | 8 (`T3`) |
| 2 | 2 (`T1`) | 6 (`R12`) | — | — |
| 3 | 3 (`R8`) | 7 (`R6`) | — | — |

### Actual Verilog Simulation (`cpu_ss.v`, includes init + `ebreak`)
- Both `sheet_q2_renaming.s` and `sheet_q2_renaming_renamed.s`:
  - **M1 scalar:** 19 cycles | **M2 scalar:** 18 cycles
  - **Policy A:** 13 cycles (IPC = 1.15, **1.46×** vs M1)
  - **Policy B:** 12 cycles (IPC = 1.25, **1.58×** vs M1)
- Because Milestone 2 is **in-order issue** (and reads operands in program order at issue), software renaming alone does not speed it up yet; the gains will appear under **Policy C (out-of-order issue with hardware renaming)** in Milestone 3.

---

## Q3: 6-Instruction Mixed-Latency Program (`programs/m2/sheet_q3_pipeline.s`)

### Kernel & Dependencies
- `I1: lw x1, 0(x8)` → `I2: add x2, x2, x1` (**RAW** on `R1`)
- `I3: add x3, x3, x4` → `I4: mul x4, x4, x5` (**WAR** on `R4`)
- `I5: xori x6, x6, -1` → `I6: mul x6, x6, x7` (**RAW** on `R6`)

### Actual Verilog Simulation (`cpu_ss.v`, includes init + `ebreak`)
- **M1 scalar:** 21 cycles | **M2 scalar:** 22 cycles
- **Policy A:** 16 cycles (IPC = 1.00, **1.31×** vs M1)
- **Policy B:** 14 cycles (IPC = 1.14, **1.50×** vs M1)
