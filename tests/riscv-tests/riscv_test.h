// simplified riscv_test.h for our M-mode-only core
// strips out PMP, SATP, RNMI, delegation, supervisor-mode init
// that the upstream env/p/riscv_test.h does

#ifndef _RISCV_TEST_H
#define _RISCV_TEST_H

#define TESTNUM gp

#define RVTEST_RV32U .macro init; .endm
#define RVTEST_RV64U .macro init; .endm

#define RVTEST_CODE_BEGIN                                               \
        .section .text.init;                                            \
        .align  6;                                                      \
        .globl _start;                                                  \
_start:                                                                 \
        j reset_vector;                                                 \
        .align 2;                                                       \
trap_vector:                                                            \
        csrr t5, mcause;                                                \
        li t6, 11;              /* CAUSE_MACHINE_ECALL */               \
        beq t5, t6, write_tohost;                                       \
        /* not an ecall - unhandled exception, signal fail */           \
        ori TESTNUM, TESTNUM, 1337;                                     \
write_tohost:                                                           \
        sw TESTNUM, tohost, t5;                                         \
        j write_tohost;                                                 \
reset_vector:                                                           \
        /* zero all registers */                                        \
        li x1, 0; li x2, 0; li x3, 0; li x4, 0;                        \
        li x5, 0; li x6, 0; li x7, 0; li x8, 0;                        \
        li x9, 0; li x10, 0; li x11, 0; li x12, 0;                     \
        li x13, 0; li x14, 0; li x15, 0; li x16, 0;                    \
        li x17, 0; li x18, 0; li x19, 0; li x20, 0;                    \
        li x21, 0; li x22, 0; li x23, 0; li x24, 0;                    \
        li x25, 0; li x26, 0; li x27, 0; li x28, 0;                    \
        li x29, 0; li x30, 0; li x31, 0;                               \
        /* install trap vector */                                       \
        la t0, trap_vector;                                             \
        csrw mtvec, t0;                                                 \
        li TESTNUM, 0;                                                  \
        /* check xlen == 32 */                                          \
        li a0, 1;                                                       \
        slli a0, a0, 31;                                                \
        bltz a0, 1f;                                                    \
        RVTEST_PASS; /* wrong xlen, bail out as pass to avoid noise */  \
1:      init;                                                           \
        j 2f;                                                           \
2:

#define RVTEST_CODE_END                                                 \
        unimp

#define RVTEST_PASS                                                     \
        li TESTNUM, 1;                                                  \
        ecall

#define RVTEST_FAIL                                                     \
1:      beqz TESTNUM, 1b;                                               \
        sll TESTNUM, TESTNUM, 1;                                        \
        or TESTNUM, TESTNUM, 1;                                         \
        ecall

#define EXTRA_DATA

#define RVTEST_DATA_BEGIN                                               \
        EXTRA_DATA                                                      \
        .pushsection .tohost,"aw",@progbits;                            \
        .align 6; .global tohost; tohost: .dword 0;                     \
        .align 6; .global fromhost; fromhost: .dword 0;                 \
        .popsection;                                                    \
        .align 4; .global begin_signature; begin_signature:

#define RVTEST_DATA_END .align 4; .global end_signature; end_signature:

#endif
