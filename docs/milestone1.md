# Milestone 1: specification and scalar baseline

## Instruction set
RV32I subset plus MUL, with standard RISC-V encodings. 32 integer registers, x0 is always zero.

| Format | Bits 31..0 | Instructions |
|---|---|---|
| R | funct7, rs2, rs1, funct3, rd, 0110011 | add sub sll slt xor srl sra or and, mul (funct7=0000001) |
| I | imm[11:0], rs1, funct3, rd, 0010011 | addi slti xori ori andi slli srli srai |
| Load | imm[11:0], rs1, 010, rd, 0000011 | lw |
| S | imm[11:5], rs2, rs1, 010, imm[4:0], 0100011 | sw |
| B | imm[12,10:5], rs2, rs1, funct3, imm[4:1,11], 1100011 | beq bne blt bge |
| J | imm[20,10:1,11,19:12], rd, 1101111 | jal |
| U | imm[31:12], rd, 0110111 | lui |
| System | 00100073 | ebreak (used as HALT) |

NOP is `addi x0, x0, 0`. `bgez rs, label` is implemented as the standard RV32I pseudo-instruction `bge rs, x0, label`.

### Floating-point instructions (defined now, implemented from Milestone 2)
Standard RV32F single-precision encodings. There are 16 FP registers, f0 to f15, so bit 4 of every FP register field must be 0. Unlike x0, f0 is an ordinary register. The simplified FP unit supports only round-to-nearest-even (funct3 = 000).

| Instruction | Format | Encoding (bits 31..0) | Operation |
|---|---|---|---|
| fadd.s | R | 0000000, rs2, rs1, 000, rd, 1010011 | f[rd] = f[rs1] + f[rs2] |
| fmul.s | R | 0001000, rs2, rs1, 000, rd, 1010011 | f[rd] = f[rs1] * f[rs2] |
| flw | I | imm[11:0], rs1, 010, rd, 0000111 | f[rd] = mem[x[rs1] + imm] |
| fsw | S | imm[11:5], rs2, rs1, 010, imm[4:0], 0100111 | mem[x[rs1] + imm] = f[rs2] |

For flw and fsw, the base register rs1 is an integer register.

## Register conventions
| Register | Use |
|---|---|
| x0 | Always zero. Writes are ignored |
| x1 to x31 | General purpose. The hardware treats them all the same |
| f0 to f15 | General-purpose single-precision registers (from Milestone 2) |
| pc | Separate register, not part of either register file |

jal can write its return address to any integer register (x1 by RISC-V custom). The Milestone 1 test programs make no function calls, so they use x1 as an ordinary register. All registers start at zero in simulation.

## Block diagram: Milestone 1 scalar baseline
```mermaid
flowchart LR
  F[Fetch] --> D[Decode and register read] --> E[Execute and branch] --> M[Data memory] --> W[Write back]
  M -. forward .-> E
  W -. forward .-> E
  E -. redirect and flush .-> F
  W --> D
```

## Block diagram: target 2-way superscalar
This is the planned design (implemented progressively across Milestones 2 and 3).

```mermaid
flowchart TD
  IM[Instruction memory] -->|2 instructions| F[Fetch, predict not-taken]
  F --> Q[4-entry instruction queue]
  Q -->|2| D[Dual decode]
  D -->|2| R[Register rename: policy C]
  R -->|2| IS[Issue: dependency and resource checks, instruction window]
  RF[Integer and FP register files] --> IS
  IS --> A0[Integer ALU 0 and branch]
  IS --> A1[Integer ALU 1]
  IS --> MUL[Pipelined multiplier: 3 cycles]
  IS --> FP[FP adder and multiplier: 3 cycles]
  IS --> LS[Load/store unit]
  LS <--> DM[Data memory]
  A0 --> WB[2 result buses]
  A1 --> WB
  MUL --> WB
  FP --> WB
  LS --> WB
  WB -. forward and wakeup .-> IS
  WB --> C[Write-back, with reorder buffer for policy C]
  C --> RF
  A0 -. redirect and flush .-> F
```

The issue policy is selected by a parameter: A (in-order issue and completion), B (in-order issue, out-of-order completion) or C (out-of-order issue with renaming, in-order commit).

## How hazards are handled
Results are forwarded from the Memory and Write-back stages into Execute. An instruction that needs a value being loaded by the instruction directly ahead of it waits one cycle. Branches are predicted not taken and resolved in Execute, so a taken branch or jump discards the two younger instructions.

## Verification
A Python model in `scripts/rv.py` runs each program one instruction at a time. The Verilog processor must produce the same sequence of register writes and the same sequence of memory writes, and commit the same number of instructions. `make test` runs 15 written programs and 50 random ones. All 65 pass. The full output is in `docs/test_results.txt`.

## Results
| Program | Cycles | Instructions | CPI |
|---|---|---|---|
| Bubble sort (8 elements) | 389 | 289 | 1.35 |
| Array loop | 902 | 582 | 1.55 |
| Array loop, unrolled by 2 | 774 | 518 | 1.49 |
| Array loop, unrolled by 4 | 710 | 486 | 1.46 |

Cycle and instruction counts include the array initialisation code and the final ebreak.

## Current limits
No floating point yet, MUL takes one cycle, only word loads and stores, and memories are simulation models. The design has been simulated but not synthesised.

## AI assistance declaration
The initial Milestone 1 code, tests and this document, including the later additions of the superscalar diagram, floating-point definitions and register conventions, were generated with Claude (Anthropic).

**[TEAM TO COMPLETE: what you reviewed, tested and changed yourselves.]**
