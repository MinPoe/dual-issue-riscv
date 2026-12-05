# crt0 - C runtime startup
# sets up stack, zeros bss, calls main, writes tohost

.section .text.init
.globl _start
_start:
  # set stack pointer to top of DMEM
  la sp, __stack_top

  # zero .bss
  la t0, __bss_start
  la t1, __bss_end
  bge t0, t1, 2f
1:
  sw zero, 0(t0)
  addi t0, t0, 4
  blt t0, t1, 1b
2:

  # call main
  call main

  # write (return value + 1) to tohost
  # tohost == 1 means pass (main returned 0)
  addi a0, a0, 1
  la t0, tohost
  sw a0, 0(t0)

  # spin
3:
  j 3b
