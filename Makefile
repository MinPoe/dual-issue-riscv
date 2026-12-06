# Tools (WSL)
#   riscv64-unknown-elf-gcc 13.2.0
#   spike 1.1.1-dev
#   verilator 5.054
#   quartus prime 18.1 (windows)

PREFIX = riscv64-unknown-elf-
CC = $(PREFIX)gcc
OBJDUMP = $(PREFIX)objdump
OBJCOPY = $(PREFIX)objcopy

ARCH = -march=rv32im_zicsr -mabi=ilp32
LDFLAGS = -nostdlib -T tests/link.ld

SPIKE = spike --isa=rv32im_zicsr -m0x80000000:0x20000

# verilator
VFLAGS = --binary --timing --assert -Irtl --Mdir /tmp/dual-issue-build
SIM = /tmp/dual-issue-build/sim_core

ASM_SRCS = $(wildcard tests/asm/*.S)
ASM_ELFS = $(ASM_SRCS:.S=.elf)
TESTS = alu loadstore branch dual mul div csr trap misalign

.PHONY: all clean sim-build lint check-all regress riscv-tests

all: $(ASM_ELFS)

# run all lockstep checks
check-all:
	@for t in $(TESTS); do \
	  $(MAKE) tests/asm/$$t.hex spike-$$t rtl-$$t || exit 1; \
	  python3 scripts/lockstep.py tests/asm/$$t.rtl.trace tests/asm/$$t.spike.log || exit 1; \
	done
	@echo "all tests passed"

lint:
	verilator --lint-only --assert --top-module core -Irtl rtl/core.sv rtl/regfile.sv rtl/uart_tx.sv tb/sva_core.sv

tests/asm/%.elf: tests/asm/%.S tests/link.ld
	$(CC) $(ARCH) $(LDFLAGS) -o $@ $<

# verilog hex from elf (instruction section only, rebased to 0)
tests/asm/%.hex: tests/asm/%.elf
	$(OBJCOPY) -O verilog --verilog-data-width 4 -j .text \
	  --change-addresses=-0x80000000 $< $@

# build verilator sim
sim-build:
	verilator $(VFLAGS) tb/tb_core.sv tb/sva_core.sv rtl/core.sv rtl/regfile.sv rtl/uart_tx.sv -o sim_core

# run a single test on spike: make spike-alu
spike-%: tests/asm/%.elf
	$(SPIKE) -l --log-commits $< 2>&1 | grep '^core' > tests/asm/$*.spike.log
	@echo "wrote tests/asm/$*.spike.log"

# run a single test on rtl sim: make rtl-alu
rtl-%: tests/asm/%.hex sim-build
	$(SIM) +hex=$< +trace=tests/asm/$*.rtl.trace
	@echo "wrote tests/asm/$*.rtl.trace"

# lockstep compare: make check-alu
check-%: tests/asm/%.rtl.trace tests/asm/%.spike.log
	python3 scripts/lockstep.py $^

# official riscv-tests (rv32ui + rv32um)
riscv-tests: sim-build
	python3 scripts/run_riscv_tests.py -j 4

# 100-seed random regression
regress: sim-build
	python3 scripts/regress.py -n 100 -j 4

clean:
	rm -f tests/asm/*.elf tests/asm/*.log tests/asm/*.hex tests/asm/*.trace
	rm -rf /tmp/dual-issue-build
