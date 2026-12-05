#!/usr/bin/env python3
"""random RV32IM instruction generator for lockstep regression"""

import argparse, random, sys
from pathlib import Path

# x1-x8: small pool to force hazards; x9: load/store base
POOL = list(range(1, 9))
BASE = 9
SCRATCH = 0x80010100

def rx():
    return f'x{random.choice(POOL)}'

def imm12():
    return random.randint(-64, 63)

def shamt():
    return random.randint(0, 31)

# aligned offsets for loads (0-15) and stores (16-31), separate areas
def load_off(width):
    if width == 4: return random.choice(range(0, 16, 4))
    if width == 2: return random.choice(range(0, 16, 2))
    return random.randint(0, 15)

def store_off(width):
    if width == 4: return random.choice(range(16, 32, 4))
    if width == 2: return random.choice(range(16, 32, 2))
    return random.randint(16, 31)


def gen_alu_r():
    op = random.choice(['add', 'sub', 'and', 'or', 'xor',
                         'slt', 'sltu', 'sll', 'srl', 'sra'])
    return f'  {op} {rx()}, {rx()}, {rx()}'

def gen_alu_i():
    op = random.choice(['addi', 'andi', 'ori', 'xori', 'slti', 'sltiu'])
    return f'  {op} {rx()}, {rx()}, {imm12()}'

def gen_shift_i():
    op = random.choice(['slli', 'srli', 'srai'])
    return f'  {op} {rx()}, {rx()}, {shamt()}'

def gen_lui():
    return f'  lui {rx()}, {random.randint(0, 15)}'

def gen_load():
    op = random.choice(['lw', 'lh', 'lb', 'lhu', 'lbu'])
    w = {'lw': 4, 'lh': 2, 'lhu': 2, 'lb': 1, 'lbu': 1}[op]
    return f'  {op} {rx()}, {load_off(w)}(x{BASE})'

def gen_store():
    op = random.choice(['sw', 'sh', 'sb'])
    w = {'sw': 4, 'sh': 2, 'sb': 1}[op]
    return f'  {op} {rx()}, {store_off(w)}(x{BASE})'

def gen_mul():
    op = random.choice(['mul', 'mulh', 'mulhsu', 'mulhu'])
    return f'  {op} {rx()}, {rx()}, {rx()}'

def gen_div():
    # rs2 may be zero - that is a valid edge case (result defined by spec)
    op = random.choice(['div', 'divu', 'rem', 'remu'])
    return f'  {op} {rx()}, {rx()}, {rx()}'


WEIGHTS = {
    'balanced': {'alu_r': 20, 'alu_i': 15, 'shift': 8, 'lui': 5,
                 'load': 12, 'store': 8, 'branch': 12, 'mul': 10, 'div': 10},
    'alu':      {'alu_r': 30, 'alu_i': 25, 'shift': 15, 'lui': 10,
                 'load': 3, 'store': 2, 'branch': 5, 'mul': 5, 'div': 5},
    'load':     {'alu_r': 10, 'alu_i': 10, 'shift': 5, 'lui': 2,
                 'load': 30, 'store': 20, 'branch': 10, 'mul': 7, 'div': 6},
    'branch':   {'alu_r': 12, 'alu_i': 8, 'shift': 5, 'lui': 2,
                 'load': 5, 'store': 3, 'branch': 50, 'mul': 8, 'div': 7},
    'muldiv':   {'alu_r': 10, 'alu_i': 10, 'shift': 5, 'lui': 2,
                 'load': 5, 'store': 3, 'branch': 5, 'mul': 30, 'div': 30},
}

GENERATORS = {
    'alu_r': gen_alu_r,
    'alu_i': gen_alu_i,
    'shift': gen_shift_i,
    'lui': gen_lui,
    'load': gen_load,
    'store': gen_store,
    'mul': gen_mul,
    'div': gen_div,
}


def generate(n, seed, mix):
    random.seed(seed)
    w = WEIGHTS[mix]
    cats = list(w.keys())
    probs = list(w.values())

    lines = ['.globl _start', '_start:']

    # init base register and seed pool with nonzero values
    lines.append(f'  li x{BASE}, {SCRATCH:#x}')
    for r in POOL:
        lines.append(f'  addi x{r}, x0, {random.randint(-32, 31)}')

    lbl = 0
    i = 0
    while i < n:
        cat = random.choices(cats, probs)[0]

        if cat == 'branch':
            room = n - i - 1
            if room < 1:
                lines.append(gen_alu_r())
            else:
                skip = random.randint(1, min(3, room))
                lbl += 1
                op = random.choice(['beq', 'bne', 'blt', 'bge', 'bltu', 'bgeu'])
                lines.append(f'  {op} {rx()}, {rx()}, L{lbl}')
                for _ in range(skip):
                    lines.append(gen_alu_r())
                    i += 1
                lines.append(f'L{lbl}:')
        else:
            lines.append(GENERATORS[cat]())

        i += 1

    # write nonzero to tohost to end
    lines.append('')
    lines.append('  lui x10, 0x80010')
    lines.append('  addi x11, x0, 1')
    lines.append('  sw x11, 0(x10)')
    lines.append('')
    lines.append('.section .tohost, "aw", @progbits')
    lines.append('.globl tohost')
    lines.append('tohost:   .word 0')
    lines.append('.globl fromhost')
    lines.append('fromhost: .word 0')

    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--seed', type=int, required=True)
    ap.add_argument('--count', type=int, default=50)
    ap.add_argument('--mix', choices=list(WEIGHTS), default='balanced')
    ap.add_argument('-o', '--output', default='-')
    a = ap.parse_args()

    code = generate(a.count, a.seed, a.mix)
    if a.output == '-':
        sys.stdout.write(code)
    else:
        Path(a.output).write_text(code)


if __name__ == '__main__':
    main()
