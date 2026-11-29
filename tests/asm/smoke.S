# smoke test: basic ALU ops, write tohost to halt

.section .text
.globl _start
_start:
  li   x1, 10
  li   x2, 20
  add  x3, x1, x2       # x3 = 30
  sub  x4, x3, x1       # x4 = 20
  and  x5, x3, x2       # x5 = 20 & 30 = 20
  or   x6, x1, x2       # x6 = 10 | 20 = 30
  xor  x7, x3, x4       # x7 = 30 ^ 20 = 10

  # pass: write 1 to tohost
  la   x8, tohost
  li   x9, 1
  sw   x9, 0(x8)
1:
  j    1b

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
