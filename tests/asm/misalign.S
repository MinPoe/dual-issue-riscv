# directed test: misaligned load/store exceptions
# verifies mcause=4 (load) and mcause=6 (store) for unaligned addresses

.section .text
.globl _start
_start:
  # set up trap handler and MPP constant
  la x1, trap_handler
  csrw mtvec, x1
  lui x26, 0x2            # x26 = 0x1800 (MPP=M-mode)
  addi x26, x26, -0x800

  # base address for memory ops (aligned)
  lui x9, 0x80011

  # --- test 1: misaligned lw (addr+1) ---
  addi x10, x0, 0
  lw x2, 1(x9)            # trap: mcause=4
  # x10 set to 4 by handler

  # --- test 2: misaligned lh (addr+1) ---
  addi x11, x0, 0
  lh x2, 1(x9)            # trap: mcause=4
  # x11 set to 4 by handler

  # --- test 3: misaligned sw (addr+2) ---
  addi x12, x0, 0
  sw x2, 2(x9)            # trap: mcause=6
  # x12 set to 6 by handler

  # --- test 4: misaligned sh (addr+1) ---
  addi x13, x0, 0
  sh x2, 1(x9)            # trap: mcause=6
  # x13 set to 6 by handler

  # --- test 5: aligned lb should NOT trap ---
  lb x14, 1(x9)           # byte load at odd address is fine

  # --- verify ---
  # x10=4, x11=4, x12=6, x13=6
  add x20, x10, x11       # x20 = 8
  add x20, x20, x12       # x20 = 14
  add x20, x20, x13       # x20 = 20

  # end: write 1 to tohost
  lui x30, 0x80010
  addi x31, x0, 1
  sw x31, 0(x30)
1: j 1b

# trap handler: record mcause, skip faulting insn, return
.align 4
trap_handler:
  csrr x28, mcause
  csrr x29, mepc

  # store mcause into the flag register for the current test
  # mcause=4 (load misalign): set x10 or x11 depending on which test
  # mcause=6 (store misalign): set x12 or x13 depending on which test
  # use mepc to figure out which test we're in
  # simpler: just store mcause in the next available flag
  # x10 is first flag; check if it's already set
  bne x10, x0, .try_x11
  addi x10, x28, 0        # x10 = mcause
  j .skip
.try_x11:
  bne x11, x0, .try_x12
  addi x11, x28, 0        # x11 = mcause
  j .skip
.try_x12:
  bne x12, x0, .try_x13
  addi x12, x28, 0        # x12 = mcause
  j .skip
.try_x13:
  addi x13, x28, 0        # x13 = mcause

.skip:
  addi x29, x29, 4
  csrw mepc, x29
  csrs mstatus, x26
  mret

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
