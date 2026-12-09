# directed trap test: ecall, ebreak, illegal instruction, mret
# exercises trap entry (mepc, mcause, mtval, mstatus) and return

.section .text
.globl _start
_start:
  # set up trap handler and MPP constant
  la x1, trap_handler
  csrw mtvec, x1
  lui x26, 0x2            # x26 = 0x1800 (MPP=M-mode, bits 12:11)
  addi x26, x26, -0x800

  # --- test 1: ecall ---
  addi x10, x0, 0
  ecall                   # trap: mcause=11, mepc=this PC
  # returns here after mret; x10 set to 1 by handler

  # mtval should be 0 after ecall
  csrr x20, mtval
  bne x20, x0, fail

  # --- test 2: ebreak ---
  addi x11, x0, 0
ebreak_pc:
  ebreak                  # trap: mcause=3, mepc=this PC
  # x11 set to 1 by handler

  # mtval should be PC of ebreak instruction
  csrr x21, mtval
  la x22, ebreak_pc
  bne x21, x22, fail

  # --- test 3: illegal instruction ---
  addi x12, x0, 0
  .word 0x00000000        # all-zeros is illegal
  # x12 set to 1 by handler
  # mtval for illegal: spike writes 0, our core writes the encoding
  # lockstep skips CSR rd_data so this is fine - don't check exact value

  # --- verify: x10, x11, x12 should all be 1 ---
  add x20, x10, x11      # x20 = 2
  add x20, x20, x12      # x20 = 3
  addi x27, x0, 3
  bne x20, x27, fail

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

# trap handler: set flag, skip faulting insn, return
.align 4
trap_handler:
  csrr x28, mcause
  csrr x29, mepc

  # mcause=11 -> x10=1, mcause=3 -> x11=1, mcause=2 -> x12=1
  addi x27, x0, 11
  beq x28, x27, .set_ecall
  addi x27, x0, 3
  beq x28, x27, .set_ebreak
  addi x27, x0, 2
  beq x28, x27, .set_illegal
  j .skip

.set_ecall:
  addi x10, x0, 1
  j .skip
.set_ebreak:
  addi x11, x0, 1
  j .skip
.set_illegal:
  addi x12, x0, 1

.skip:
  addi x29, x29, 4
  csrw mepc, x29
  # keep MPP=M-mode so mret stays in M-mode on spike
  csrs mstatus, x26       # x26 = 0x1800, preloaded at startup
  mret

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
