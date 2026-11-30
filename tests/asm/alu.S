# directed ALU test: exercises R-type and I-type ops
# no branches or loads, just ALU + final SW to tohost
# each result is checked implicitly by lockstep comparison

.section .text
.globl _start
_start:
  # I-type immediates
  addi  x1, x0, 10         # x1 = 10
  addi  x2, x0, 20         # x2 = 20
  addi  x3, x0, -1         # x3 = 0xFFFFFFFF
  slti  x4, x3, 0          # x4 = 1 (signed: -1 < 0)
  sltiu x5, x3, 1          # x5 = 0 (unsigned: 0xFFFFFFFF > 1)
  andi  x6, x3, 0xFF       # x6 = 0xFF
  ori   x7, x1, 0xF0       # x7 = 0xFA
  xori  x8, x1, 0xFF       # x8 = 0xF5
  slli  x9, x1, 4          # x9 = 160
  srli  x10, x3, 28        # x10 = 0xF
  srai  x11, x3, 28        # x11 = 0xFFFFFFFF (-1 >> 28 = -1)

  # R-type register ops
  add   x12, x1, x2        # x12 = 30
  sub   x13, x2, x1        # x13 = 10
  and   x14, x6, x7        # x14 = 0xFA & 0xFF = 0xFA
  or    x15, x1, x2        # x15 = 30
  xor   x16, x12, x1       # x16 = 30 ^ 10 = 20
  slt   x17, x3, x1        # x17 = 1 (signed: -1 < 10)
  sltu  x18, x1, x3        # x18 = 1 (unsigned: 10 < 0xFFFFFFFF)
  sll   x19, x1, x2        # x19 = 10 << 20 = 10485760
  srl   x20, x3, x1        # x20 = 0xFFFFFFFF >> 10 = 0x003FFFFF
  sra   x21, x3, x1        # x21 = 0xFFFFFFFF (-1 >> 10 = -1)

  # LUI and AUIPC
  lui   x22, 0xDEADB       # x22 = 0xDEADB000
  auipc x23, 0             # x23 = pc of this insn

  # write 1 to tohost
  lui   x24, 0x80010       # x24 = 0x80010000 = tohost addr
  addi  x25, x0, 1         # x25 = 1
  sw    x25, 0(x24)        # trigger halt

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
