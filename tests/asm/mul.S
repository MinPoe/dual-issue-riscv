# directed multiply test: MUL, MULH, MULHSU, MULHU
# each result checked implicitly by lockstep comparison

.section .text
.globl _start
_start:
  # setup operands
  addi  x1, x0, 7           # x1 = 7
  addi  x2, x0, 6           # x2 = 6
  addi  x3, x0, -1          # x3 = 0xFFFFFFFF (-1)
  addi  x4, x0, -2          # x4 = 0xFFFFFFFE (-2)
  lui   x5, 0x80000          # x5 = 0x80000000 (INT_MIN)
  addi  x6, x0, 1           # x6 = 1

  # MUL: lower 32 bits
  mul   x7, x1, x2          # x7 = 7 * 6 = 42
  mul   x8, x3, x2          # x8 = (-1) * 6 = -6 = 0xFFFFFFFA
  mul   x9, x3, x3          # x9 = (-1) * (-1) = 1
  mul   x10, x5, x2         # x10 = 0x80000000 * 6, low32 = 0x00000000 (wraps)

  # MULH: upper 32 of signed * signed
  mulh  x11, x1, x2         # x11 = 0 (small positive * positive)
  mulh  x12, x3, x2         # x12 = -1 ((-1)*6 = -6, upper = 0xFFFFFFFF)
  mulh  x13, x3, x3         # x13 = 0 ((-1)*(-1) = 1, upper = 0)
  mulh  x14, x5, x2         # x14 = upper of INT_MIN * 6

  # MULHSU: upper 32 of signed * unsigned
  mulhsu x15, x3, x2        # x15 = upper of (-1) * 6u
  mulhsu x16, x1, x3        # x16 = upper of 7 * 0xFFFFFFFF(u)

  # MULHU: upper 32 of unsigned * unsigned
  mulhu x17, x3, x2         # x17 = upper of 0xFFFFFFFF * 6
  mulhu x18, x3, x3         # x18 = upper of 0xFFFFFFFF * 0xFFFFFFFF

  # edge: multiply by zero
  mul   x19, x1, x0         # x19 = 0
  mulh  x20, x3, x0         # x20 = 0

  # edge: multiply by 1
  mul   x21, x5, x6         # x21 = 0x80000000

  # forwarding: mul result used immediately
  mul   x22, x1, x2         # x22 = 42
  add   x23, x22, x1        # x23 = 42 + 7 = 49 (forward from MUL)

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
