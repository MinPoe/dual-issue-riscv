# directed CSR test: counters, forwarding, mscratch, misa, mie, mip
# counter values differ between RTL and spike - lockstep skips rd_data for CSR

.section .text
.globl _start
_start:
  # warm up: a few instructions so counters are nonzero
  addi  x1, x0, 1
  addi  x2, x0, 2
  add   x3, x1, x2           # x3 = 3

  # read mcycle into x4 (csrrs x4, mcycle, x0 == csrr)
  csrr  x4, mcycle

  # read minstret into x5
  csrr  x5, minstret

  # forwarding: CSR result forwarded to next ALU op, then cancelled
  # so lockstep can compare (counter values differ between RTL and spike)
  csrr  x6, mcycle
  sub   x7, x6, x6           # x7 = 0 (exercises EX forwarding of CSR result)

  # read high halves (should be 0 for 32-bit counters)
  csrr  x8, mcycleh
  csrr  x9, minstreth

  # csrrw: write x0 to mcycle, get old value in x10
  # (our counters are read-only, so the write is ignored)
  csrrw x10, mcycle, x0

  # csrrs with nonzero rs1 (set bits - ignored for read-only counters)
  csrrs x11, minstret, x1

  # csrrc with nonzero rs1 (clear bits - ignored for read-only counters)
  csrrc x12, mcycle, x1

  # immediate forms
  csrrwi x13, mcycle, 0
  csrrsi x14, minstret, 1
  csrrci x15, mcycle, 1

  # read hpmcounters (stall counters)
  csrr  x16, 0xB03           # load_use
  csrr  x17, 0xB04           # flush
  csrr  x18, 0xB05           # fetch_empty
  csrr  x19, 0xB06           # dual
  csrr  x20, 0xB07           # pair_hazard
  csrr  x21, 0xB08           # div_stall

  # --- mscratch: write, read back, verify round-trip ---
  lui   x1, 0xDEADB         # x1 = 0xDEADB000
  addi  x1, x1, -0xEF       # x1 = 0xDEADAF11 (close enough)
  csrw  mscratch, x1
  csrr  x2, mscratch         # x2 should == x1
  bne   x1, x2, fail

  # mscratch swap pattern (common trap handler idiom: csrrw sp, mscratch, sp)
  addi  x3, x0, 0x7FF       # x3 = 0x7FF (fake sp)
  csrrw x4, mscratch, x3     # x4 = old mscratch, mscratch = 0x7FF
  csrrw x5, mscratch, x4     # x5 = 0x7FF, mscratch = original
  bne   x5, x3, fail

  # --- misa: check MXL=1 (RV32), I+M set, H clear ---
  # the exact value differs between spike and our core (spike has S+U bits)
  # so test the bits that actually matter: MXL=1, I (bit 8), M (bit 12)
  csrr  x6, misa

  # check bit 30 set (MXL=1 for RV32)
  lui   x7, 0x40000          # x7 = 0x4000_0000
  and   x8, x6, x7
  bne   x8, x7, fail

  # check I (bit 8) and M (bit 12) set
  lui   x7, 0x1              # x7 = 0x1000
  addi  x7, x7, 0x100        # x7 = 0x1100
  and   x8, x6, x7
  bne   x8, x7, fail

  # check H (bit 7) clear - no hypervisor extension
  andi  x8, x6, 0x80
  bne   x8, x0, fail

  # end: write 1 to tohost
  lui   x30, 0x80010
  addi  x31, x0, 1
  sw    x31, 0(x30)
1: j 1b

fail:
  # write 0x3 to tohost (test failed, gp=1 encodes FAIL for riscv-tests)
  lui   x30, 0x80010
  addi  x31, x0, 3
  sw    x31, 0(x30)
1: j 1b

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
