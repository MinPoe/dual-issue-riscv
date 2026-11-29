# Tools (WSL)
#   riscv64-unknown-elf-gcc 13.2.0
#   spike 1.1.1-dev
#   verilator 5.054
#   quartus prime 18.1 (windows)

PREFIX  = riscv64-unknown-elf-
CC      = $(PREFIX)gcc
OBJDUMP = $(PREFIX)objdump
OBJCOPY = $(PREFIX)objcopy

ARCH    = -march=rv32i -mabi=ilp32
LDFLAGS = -nostdlib -T tests/link.ld

SPIKE   = spike --isa=rv32i -m0x80000000:0x20000

ASM_SRCS = $(wildcard tests/asm/*.S)
ASM_ELFS = $(ASM_SRCS:.S=.elf)

.PHONY: all clean

all: $(ASM_ELFS)

tests/asm/%.elf: tests/asm/%.S tests/link.ld
	$(CC) $(ARCH) $(LDFLAGS) -o $@ $<

# run a single test on spike: make run-smoke
run-%: tests/asm/%.elf
	$(SPIKE) -l --log-commits $< 2>&1 | grep '^core' > tests/asm/$*.spike.log
	@echo "wrote tests/asm/$*.spike.log"

clean:
	rm -f tests/asm/*.elf tests/asm/*.log
