# directed CSR test: read counter CSRs, verify forwarding and serialization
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

  # end: write 1 to tohost
  lui   x30, 0x80010
  addi  x31, x0, 1
  sw    x31, 0(x30)

.section .tohost, "aw", @progbits
.align 4
.globl tohost
tohost:   .word 0
.align 4
.globl fromhost
fromhost: .word 0
