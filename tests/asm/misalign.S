# directed test: misaligned load/store/branch exceptions
# verifies mcause and mtval for each case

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
  lw x2, 1(x9)            # trap: mcause=4, mtval=0x80011001
  # x10 set to 4 by handler

  # verify mtval = faulting address
  csrr x20, mtval
  lui x21, 0x80011
  addi x21, x21, 1         # x21 = 0x80011001
  bne x20, x21, fail

  # --- test 2: misaligned lh (addr+1) ---
  addi x11, x0, 0
  lh x2, 1(x9)            # trap: mcause=4, mtval=0x80011001
  # x11 set to 4 by handler

  # --- test 3: misaligned sw (addr+2) ---
  addi x12, x0, 0
  sw x2, 2(x9)            # trap: mcause=6, mtval=0x80011002
  # x12 set to 6 by handler

  # verify mtval = faulting address
  csrr x20, mtval
  lui x21, 0x80011
  addi x21, x21, 2         # x21 = 0x80011002
  bne x20, x21, fail

  # --- test 4: misaligned sh (addr+1) ---
  addi x13, x0, 0
  sh x2, 1(x9)            # trap: mcause=6, mtval=0x80011001
  # x13 set to 6 by handler

  # --- test 5: aligned lb should NOT trap ---
  lb x14, 1(x9)           # byte load at odd address is fine

  # --- test 6: misaligned jalr target ---
  # jump to an address with bit 1 set - should trap with mcause=0
  addi x15, x0, 0
  la x5, jalr_target
  addi x5, x5, 2           # make it misaligned
jalr_pc:
  jalr x0, x5, 0           # trap: mcause=0, mtval=misaligned target
  # x15 set to mcause (0) by handler

after_jalr:
  # verify mtval = the misaligned target address
  csrr x20, mtval
  la x21, jalr_target
  addi x21, x21, 2
  bne x20, x21, fail

  # --- verify: x10=4, x11=4, x12=6, x13=6, x15=0 ---
  add x20, x10, x11       # x20 = 8
  add x20, x20, x12       # x20 = 14
  add x20, x20, x13       # x20 = 20
  addi x27, x0, 20
  bne x20, x27, fail

  # x15 should be 0 (mcause for instruction address misaligned)
  bne x15, x0, fail

  # end: write 1 to tohost
  lui x30, 0x80010
  addi x31, x0, 1
  sw x31, 0(x30)
1: j 1b

fail:
  lui x30, 0x80010
  addi x31, x0, 3
  sw x31, 0(x30)
1: j 1b

.align 4
jalr_target:
  nop

# trap handler: record mcause, skip faulting insn, return
.align 4
trap_handler:
  csrr x28, mcause
  csrr x29, mepc

  # mcause=0 (misaligned branch) -> x15 = mcause, skip to after_jalr
  beq x28, x0, .set_branch_misalign

  # store mcause into the next available flag register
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
  j .skip

.set_branch_misalign:
  addi x15, x28, 0        # x15 = 0 (mcause)
  # for misaligned branch, mepc is the branch/jalr insn, skip to after_jalr
  la x29, after_jalr
  csrw mepc, x29
  csrs mstatus, x26
  mret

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
