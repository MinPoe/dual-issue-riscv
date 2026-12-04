# directed divide test: DIV, DIVU, REM, REMU with edge cases

.section .text
.globl _start
_start:
  # setup operands
  addi  x1, x0, 42          # x1 = 42
  addi  x2, x0, 5           # x2 = 5
  addi  x3, x0, -7          # x3 = -7
  addi  x4, x0, 3           # x4 = 3

  # basic signed division
  div   x5, x1, x2          # x5 = 42 / 5 = 8
  rem   x6, x1, x2          # x6 = 42 % 5 = 2

  # negative dividend
  div   x7, x3, x4          # x7 = -7 / 3 = -2
  rem   x8, x3, x4          # x8 = -7 % 3 = -1

  # unsigned division
  divu  x9, x1, x2          # x9 = 42 / 5 = 8
  remu  x10, x1, x2         # x10 = 42 % 5 = 2

  # divide by zero (RISC-V spec: quot=-1, rem=dividend)
  div   x11, x1, x0         # x11 = 0xFFFFFFFF
  rem   x12, x1, x0         # x12 = 42
  divu  x13, x1, x0         # x13 = 0xFFFFFFFF
  remu  x14, x1, x0         # x14 = 42

  # signed overflow: INT_MIN / -1
  lui   x15, 0x80000         # x15 = 0x80000000 (INT_MIN)
  addi  x16, x0, -1         # x16 = -1
  div   x17, x15, x16       # x17 = 0x80000000 (INT_MIN, overflow)
  rem   x18, x15, x16       # x18 = 0

  # large unsigned
  divu  x19, x16, x2        # x19 = 0xFFFFFFFF / 5 = 0x33333333
  remu  x20, x16, x2        # x20 = 0xFFFFFFFF % 5 = 0

  # write 1 to tohost
  lui   x24, 0x80010
  addi  x25, x0, 1
  sw    x25, 0(x24)

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
