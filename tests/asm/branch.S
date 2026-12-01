# directed branch and jump test
# exercises BEQ/BNE/BLT/BGE/BLTU/BGEU, JAL, JALR

.section .text
.globl _start
_start:
  addi x1, x0, 10
  addi x2, x0, 10
  addi x3, x0, 20
  addi x4, x0, -1   # x4 = 0xFFFFFFFF

  # BEQ taken
  beq x1, x2, beq_ok
  addi x5, x0, 99   # skipped
beq_ok:
  addi x5, x0, 1    # x5 = 1

  # BNE taken
  bne x1, x3, bne_ok
  addi x6, x0, 99
bne_ok:
  addi x6, x0, 2    # x6 = 2

  # BEQ not taken (fall through)
  beq x1, x3, beq_fail
  addi x7, x0, 3    # x7 = 3 (should execute)
  j past_beq_fail
beq_fail:
  addi x7, x0, 99
past_beq_fail:

  # BLT signed: -1 < 10
  blt x4, x1, blt_ok
  addi x8, x0, 99
blt_ok:
  addi x8, x0, 4    # x8 = 4

  # BGE signed: 10 >= 10
  bge x1, x2, bge_ok
  addi x9, x0, 99
bge_ok:
  addi x9, x0, 5    # x9 = 5

  # BLTU unsigned: 10 < 0xFFFFFFFF
  bltu x1, x4, bltu_ok
  addi x10, x0, 99
bltu_ok:
  addi x10, x0, 6   # x10 = 6

  # BGEU unsigned: 0xFFFFFFFF >= 10
  bgeu x4, x1, bgeu_ok
  addi x11, x0, 99
bgeu_ok:
  addi x11, x0, 7   # x11 = 7

  # JAL: jump forward, save return address in x12
  jal x12, jal_target
  addi x13, x0, 99  # skipped
jal_target:
  addi x13, x0, 8   # x13 = 8

  # JALR: indirect jump to jalr_land via x14
  jal x0, jalr_setup
jalr_land:
  addi x15, x0, 9   # x15 = 9
  j done

jalr_setup:
  la x14, jalr_land
  jalr x16, x14, 0  # x16 = pc+4, jump to jalr_land
  addi x15, x0, 99  # skipped

done:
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
