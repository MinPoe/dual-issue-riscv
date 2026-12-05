OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY {
  IMEM (rx)  : ORIGIN = 0x80000000, LENGTH = 32K
  DMEM (rw)  : ORIGIN = 0x80010000, LENGTH = 32K
}

SECTIONS {
  .text : { *(.text.init) *(.text) } > IMEM

  .rodata : { *(.rodata*) } > IMEM

  /* tohost at the start of DMEM */
  .tohost 0x80010000 (NOLOAD) : {
    PROVIDE(tohost = .);
    . += 4;
    PROVIDE(fromhost = .);
    . += 4;
  } > DMEM

  /* data after tohost, aligned */
  .data 0x80010100 : {
    *(.data*)
  } > DMEM AT > IMEM

  .bss (NOLOAD) : {
    __bss_start = .;
    *(.bss*)
    *(COMMON)
    __bss_end = .;
  } > DMEM

  __stack_top = ORIGIN(DMEM) + LENGTH(DMEM);
}
