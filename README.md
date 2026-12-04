# Dual-issue RISC-V CPU

Inspired by concept taught in a computer architecture course (CPEN 411) on dual-issue cpus. 5-stage pipeline (IF/ID/EX/MEM/WB), two issue lanes: 
    Lane 0 - handles all ops
    Lane 1 - ALU-only 
    
Verified against Spike and tested to run on the DE1-SoC 

## Architecture

- Banked instruction memory (even/odd) for 2-word fetch per cycle
- 4-entry circular fetch buffer
- 4R/2W register file
- Cross-lane forwarding (EX1 > EX0 > MEM1 > MEM0)
- Hazard Detection: RAW, WAW, structural, load-use
- Halts on tohost write, counters freeze for readout

## Results

| | Scalar (v1) | Dual-issue (v2) |
|---|---|---|
| ALMs | 1,431 (4%) | 3,177 (10%) |
| Fmax | 79.1 MHz | 77.5 MHz |
| IPC (ALU test) | ~1.0 | 1.30 |

Figures from Quartus compilation


### On-board counters (ALU test, 26 instructions)

| Counter | Value |
|---|---|
| cycle | 20 |
| instret | 26 |
| load-use | 0 |
| flush | 0 |
| fetch-empty | 5 |
| dual | 11 |
| pair-hazard | 4 |

Test done on DE1-SoC, manually recorded figures 

## Board photos
i put later

## Verification

- Lockstep against Spike (directed + 1000-seed random regression)
- SVA assertions: x0 invariant, forwarding priority, issue rules, counter sum
- Cover properties: every hazard type, every forwarding path, dual-issue
