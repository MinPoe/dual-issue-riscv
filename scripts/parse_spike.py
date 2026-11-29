#!/usr/bin/env python3
"""Parse Spike commit log into retire trace records."""

import re, sys

# commit lines look like:
#   core   0: 3 0x80000000 (0x00a00093) x1  0x0000000a
#   core   0: 3 0x8000001c (0x0062a023) mem 0x80010000 0x00000001
#   core   0: 3 0x80000020 (0x0000006f)
RE_COMMIT = re.compile(
    r'^core\s+\d+: 3 0x([0-9a-f]+) \(0x([0-9a-f]+)\)'
    r'(?: x(\d+)\s+0x([0-9a-f]+))?'
    r'(?: mem 0x([0-9a-f]+) 0x([0-9a-f]+))?'
)

RESET_PC = 0x80000000
TOHOST   = 0x80010000


def parse(lines):
    """Return list of (pc, insn, rd, rd_data, mem_addr, mem_data) tuples."""
    trace = []
    for line in lines:
        m = RE_COMMIT.match(line)
        if not m:
            continue

        pc = int(m.group(1), 16)
        if pc < RESET_PC:
            continue

        insn     = int(m.group(2), 16)
        rd       = int(m.group(3)) if m.group(3) else 0
        rd_data  = int(m.group(4), 16) if m.group(4) else 0
        mem_addr = int(m.group(5), 16) if m.group(5) else 0
        mem_data = int(m.group(6), 16) if m.group(6) else 0

        trace.append((pc, insn, rd, rd_data, mem_addr, mem_data))

        # stop after tohost write
        if mem_addr == TOHOST:
            break

    return trace


if __name__ == '__main__':
    if len(sys.argv) != 2:
        print(f'usage: {sys.argv[0]} <spike.log>', file=sys.stderr)
        sys.exit(1)

    with open(sys.argv[1]) as f:
        trace = parse(f)

    for pc, insn, rd, rd_data, mem_addr, mem_data in trace:
        print(f'{pc:08x} {insn:08x} {rd:02d} {rd_data:08x} {mem_addr:08x} {mem_data:08x}')
