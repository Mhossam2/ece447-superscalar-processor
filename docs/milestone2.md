# Milestone 2: dual-issue in-order superscalar

## 1. Words used here
- **Issue**: send a decoded instruction to the unit that will execute it. Like handing an order to a cook.
- **Dual issue**: up to two orders handed out per clock cycle.
- **Latency**: how many cycles a unit needs. **Pipelined**: the unit accepts a new job every cycle even though each takes several.
- **RAW** (read after write): an instruction needs a value that is not ready. **WAW** (write after write): two instructions write one register and must finish in the right order. **WAR** (write after read): a later write must not destroy a value an earlier instruction still has to read.
- **Forwarding**: taking a result straight from the unit's output instead of waiting for the register file.
- **Scoreboard**: the hardware's to-do list of results still on the way.

## 2. Pipeline

```mermaid
flowchart LR
  F[Fetch 2] --> Q[4-entry instruction queue] --> I[Decode, check, issue 2]
  I --> A0[ALU 0 / branch: 1 cycle]
  I --> A1[ALU 1 / branch: 1 cycle]
  I --> M[Multiplier: 3 cycles]
  I --> L[Load 2 cycles, store 1]
  I --> P[FP add / multiply: 3 cycles]
  A0 --> B[2 result buses]
  A1 --> B
  M --> B
  L --> B
  P --> B
  B --> W[Write-back] --> R[Registers: 32 int, 16 FP]
  B -. forward .-> I
  A0 -. redirect .-> F
```

## 3. Design choices

| Question | Options | Chosen | Why |
|---|---|---|---|
| Tracking pending results | Busy bit per register; calendar of future write-backs; reservation stations | Calendar (`cal_v`, `cal_rd` in `cpu_ss.v`) | It knows *when* each result arrives, so one structure answers RAW, WAW, completion order and bus conflicts. Reservation stations belong to Milestone 3 |
| Forwarding point | Into Execute (Milestone 1); at Issue | At Issue | One forwarding point, although units finish after different delays |
| Fetch buffering | Fetch exactly 2 and stall; small queue | 4-entry queue | If only one of a pair issues, the other waits at the head and pairs with the next one |
| Register numbering | Separate int and FP checks; one 6-bit number (f0 = 32) | 6-bit number | The same comparator covers both files |
| Branch prediction | Not-taken; backward-taken; dynamic | Not-taken | Meets the requirement and matches Milestone 1, so comparisons are fair. Backward-taken would help loops |
| FPU | Single-cycle then delay registers; 3 real stages | 3 stages: align/multiply, find leading one, round | Shorter logic per cycle |
| Multiplier | 1 cycle (Milestone 1); 3 cycles | `a*b` plus delay register, 3 cycles | A one-cycle 32-bit multiplier would limit clock speed. Synthesis retiming is expected to spread the logic |

Tools: Icarus Verilog (simulation), GTKWave (waveforms), Python 3 (assembler and reference model), Yosys (elaboration check only; no FPGA synthesis or timing was done).

## 4. Issue rules
The two oldest instructions are checked in program order. If the first cannot issue, neither does the second.

| Check | Stall when |
|---|---|
| RAW | A source is still pending, or the second reads what the first writes |
| WAW | An older write to the same register would land at the same time or later, or both in the pair write it |
| Completion order (policy A only) | The new instruction would finish before an older one. Stores and branches count as 1 cycle |
| Unit conflict | The pair needs the one FPU, load/store unit or multiplier twice (when `NUM_ALU=1`, ALU and MUL share the single integer unit) |
| Result bus | Both buses are already booked for the finishing cycle |
| Control | The first of the pair is a branch or jal, or a branch is redirecting |
| Halt / drain | ebreak waits for all older results; post-ebreak cycles count as `DRAIN` |

**WAR** is detected (`war_seen`) for in-pair WAR (slot 0 reads what slot 1 writes) and never stalls. Older in-flight WAR hazards cannot occur either because issue is in order and operands are read at issue before a younger write can change them.

**Policy A vs B** is one parameter, `POLICY`. A keeps results finishing in program order. B lets a short instruction finish ahead of a long one. See `m2_cycle_tables.md`, program `order`: under A, `addi x2` waits for `fmul.s`; under B it does not.

## 5. Results (cycles and speedup)

| Program | Milestone 1 core | M2 scalar | M2 A | M2 B | Speedup A | Speedup B |
|---|---|---|---|---|---|---|
| Bubble sort | 389 | 387 | 342 | 342 | 1.14x vs M1 | 1.14x vs M1 |
| Array loop (int) | 902 | 900 | 769 | 769 | 1.17x vs M1 | 1.17x vs M1 |
| Array loop x2 (int) | 774 | 772 | 673 | 673 | 1.15x vs M1 | 1.15x vs M1 |
| Array loop x4 (int) | 710 | 708 | 625 | 625 | 1.14x vs M1 | 1.14x vs M1 |
| FP array loop | - | 1097 | 969 | 903 | 1.13x vs scalar | 1.22x vs scalar |
| FP array loop x2 | - | 809 | 713 | 647 | 1.14x vs scalar | 1.25x vs scalar |
| FP array loop x4 | - | 729 | 633 | 535 | 1.15x vs scalar | 1.36x vs scalar |
| `t15_mul_alu_mix` | - | 22 | 20 | 16 | 1.10x vs scalar | 1.38x vs scalar |
| `sheet_q1_dependency` | - | 34 | 25 | 22 | 1.36x vs scalar | 1.54x vs scalar |
| `sheet_q2_renaming` | 19 | 18 | 13 | 12 | 1.46x vs M1 | 1.58x vs M1 |
| `sheet_q2_renaming_renamed` | 19 | 18 | 13 | 12 | 1.46x vs M1 | 1.58x vs M1 |
| `sheet_q3_pipeline` | 21 | 22 | 16 | 14 | 1.31x vs M1 | 1.50x vs M1 |
| 200 random programs, total | - | 36914 | 27754 | 22686 | 1.33x vs scalar | 1.63x vs scalar |

"M2 scalar" is the new core with `ISSUE_WIDTH=1`, used as the baseline for FP programs, which the Milestone 1 core cannot run. Note the structural differences between M1 and M2 scalar: M1 has a 1-cycle `MUL` and no fetch queue, while M2 has a 3-cycle pipelined `MUL`, a 4-entry fetch queue, and forwarding at issue. Integer loops gain nothing from B because they have few long operations. Full counters (including `speedup_vs_scalar`, `speedup_vs_m1`, stall causes, unit utilisation, and 1-ALU runs) are in `m2_counters.csv`. Note that `lost_*` columns count **unused issue slots** (up to 2 per cycle); `lost_control` covers branch/jal redirects and serialization, while `lost_drain` covers post-`ebreak` drain and halt wait.

## 6. Verification
`make test` runs the Milestone 1 tests (65 programs), 102,048 FPU vectors, and 239 programs in 5 configurations (1,195 runs), all passing. Extra directed tests in `programs/m2/` include `t13_bgez_pseudo.s` (`bge rs, x0`), `t14_mem_order.s` (same-address int/FP load-store ordering), `t15_mul_alu_mix.s` (`MUL` + ALU + FP mix), and the course-sheet programs (`sheet_q1_dependency.s`, `sheet_q2_renaming.s`, `sheet_q2_renaming_renamed.s`, `sheet_q3_pipeline.s`; full analysis in [course_sheet_analysis.md](course_sheet_analysis.md)). Each run compares register writes, stores and instruction count with `scripts/rv.py`. Policy A must match the whole write sequence. Policy B must match the sequence for each register, since writes to different registers may reorder.

Disabling any one of the WAW, completion-order, in-pair RAW or bus checks makes the regression fail.

## 7. Waveforms
`docs/waves/` holds VCD files for `mixed`, `order`, `sheet_q1_dependency`, `sheet_q2_renaming`, and `sheet_q3_pipeline` under A and B. Open one with `gtkwave docs/waves/order_B.vcd` and add, under `tb_ss.dut`: `clk`, `pc`, `q_cnt`, `iss[0..1]`, `why[0..1]`, `e_v[0..1]`, `cal_v`, `w_v`, `w_rd`, `w_d`.

`why` codes: 0 issued, 1 queue empty, 2 RAW, 3 WAW, 4 order, 5 unit, 6 bus, 7 control (redirect/branch slot), 8 drain (halt wait / post-ebreak stop).

## 8. Limits
- A branch or jal ends its issue group.
- Predict not-taken only: each taken branch costs 2 cycles.
- Word loads and stores only. FP rounding is nearest-even only, with no exception flags.
- `fpu.v` has synchronous reset; `regfile_ss.v` relies on `initial` zeroing for simulation.
- Hardware register renaming and out-of-order issue (Policy C) are planned for Milestone 3; consequently `sheet_q2_renaming` and `sheet_q2_renaming_renamed` tie in Milestone 2.

## 9. AI assistance declaration
The Milestone 2 code, tests and this document were generated with Claude (Anthropic).

**[TEAM TO COMPLETE: what you reviewed, tested and changed yourselves.]**
