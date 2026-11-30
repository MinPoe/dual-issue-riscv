# directed load/store test
# exercises SW/SH/SB, LW/LH/LB/LHU/LBU, and load-use stall
# data scratch area at 0x80010100 (past tohost/fromhost)

.section .text
.globl _start
_start:
  lui x1, 0x80010  # x1 = 0x80010000
  addi x1, x1, 0x100  # x1 = 0x80010100 (scratch)

  # store a known pattern
  li x2, 0x12345678
  sw x2, 0(x1)       # mem[0] = 0x12345678

  # load word
  lw x3, 0(x1)       # x3 = 0x12345678

  # load byte (signed)
  lb x4, 0(x1)       # x4 = sign-ext 0x78 = 0x00000078
  lb x5, 1(x1)       # x5 = sign-ext 0x56 = 0x00000056
  lb x6, 2(x1)       # x6 = sign-ext 0x34 = 0x00000034
  lb x7, 3(x1)       # x7 = sign-ext 0x12 = 0x00000012

  # load byte unsigned
  li x2, 0xDEADBEEF
  sw x2, 4(x1)       # mem[4] = 0xDEADBEEF
  lbu x8, 4(x1)      # x8 = zero-ext 0xEF = 0x000000EF
  lbu x9, 5(x1)      # x9 = zero-ext 0xBE = 0x000000BE
  lb x10, 5(x1)      # x10 = sign-ext 0xBE = 0xFFFFFFBE

  # load halfword
  lh x11, 0(x1)      # x11 = sign-ext 0x5678 = 0x00005678
  lh x12, 4(x1)      # x12 = sign-ext 0xBEEF = 0xFFFFBEEF
  lhu x13, 4(x1)     # x13 = zero-ext 0xBEEF = 0x0000BEEF
  lhu x14, 6(x1)     # x14 = zero-ext 0xDEAD = 0x0000DEAD

  # store byte and halfword
  li x2, 0xAA
  sb x2, 8(x1)       # byte 0 = 0xAA
  li x2, 0xBB
  sb x2, 9(x1)       # byte 1 = 0xBB
  lw x15, 8(x1)      # x15 = 0x0000BBAA

  li x2, 0xCCDD
  sh x2, 10(x1)      # bytes 2-3 = 0xCCDD
  lw x16, 8(x1)      # x16 = 0xCCDDBBAA

  # load-use: back-to-back load then use (triggers stall)
  lw x17, 0(x1)      # x17 = 0x12345678
  addi x18, x17, 1   # x18 = 0x12345679

  # write 1 to tohost
  lui x19, 0x80010
  li x20, 1
  sw x20, 0(x19)

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
