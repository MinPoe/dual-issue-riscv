# directed dual-issue test
# exercises ALU pair issue and cross-lane forwarding paths
# pairs are written so that adjacent instructions have no RAW/WAW
# and lane 1 candidate is ALU-only

.section .text
.globl _start
_start:

  # --- independent pairs: should dual-issue ---
  # pair 1: different rd, no dependency
  addi  x1, x0, 100       # lane 0
  addi  x2, x0, 200       # lane 1 (independent)

  # pair 2: LUI + ADDI to different regs
  lui   x3, 0x12345        # lane 0
  addi  x4, x0, 42         # lane 1

  # pair 3: R-type + I-type, no overlap
  add   x5, x1, x2        # lane 0: x5 = 300
  xori  x6, x0, 0xFF      # lane 1: x6 = 0xFF

  # pair 4: AUIPC + ALU
  auipc x7, 0              # lane 0: x7 = pc
  addi  x8, x0, 7          # lane 1: x8 = 7

  # --- cross-lane forwarding: lane 1 result used by next lane 0 ---
  # x2 set by lane 1 above, now used by lane 0 (EX1->ID0 or MEM1->ID0)
  addi  x9, x2, 1          # lane 0: x9 = 201 (needs x2 from prior lane 1)
  addi  x10, x0, 10        # lane 1

  # chain: lane 1 writes x11, next lane 0 reads x11
  addi  x11, x0, 50        # lane 1 candidate
  add   x12, x11, x1       # lane 0: x12 = 50 + 100 = 150

  # lane 0 writes x13, lane 1 reads x1 (no hazard, different regs)
  addi  x13, x0, 77        # lane 0
  add   x14, x1, x2        # lane 1: x14 = 300

  # --- forwarding priority: EX1 > EX0 ---
  # x15 written by lane 0, x16 written by lane 1 (same cycle)
  # next cycle lane 0 reads x16 - should get lane 1's value
  addi  x15, x0, 1         # lane 0
  addi  x16, x0, 99        # lane 1
  add   x17, x16, x0       # lane 0: x17 = 99 (forwarded from lane 1)
  addi  x18, x0, 18        # lane 1

  # --- RAW prevents dual-issue (single-issue fallback) ---
  addi  x19, x0, 5         # lane 0
  add   x20, x19, x19      # can't dual-issue: reads x19 from lane 0
  # x20 = 10

  # --- WAW prevents dual-issue ---
  addi  x21, x0, 33        # lane 0: writes x21
  addi  x21, x0, 44        # can't dual-issue: same rd as lane 0
  # x21 = 44 (second write wins, issued next cycle)

  # --- structural: branch blocks dual-issue ---
  addi  x22, x0, 1
  beq   x0, x0, skip       # lane 0 branch, lane 1 must not issue
  addi  x23, x0, 999       # should be flushed
skip:

  # --- deeper forwarding chain across lanes ---
  addi  x24, x0, 3         # lane 0
  addi  x25, x0, 4         # lane 1
  add   x26, x24, x25      # lane 0: x26 = 7 (both from prior pair)
  addi  x27, x0, 5         # lane 1

  add   x28, x26, x27      # lane 0: x28 = 12 (x26 from EX, x27 from lane 1)
  addi  x29, x0, 0         # lane 1 (nop-like)

  # write 1 to tohost
  lui   x30, 0x80010        # tohost addr
  addi  x31, x0, 1
  sw    x31, 0(x30)

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
