#!/usr/bin/env python3
"""Compare RTL retire trace against Spike commit log."""

import sys
from parse_spike import parse as parse_spike

FIELDS = ('pc', 'insn', 'rd', 'rd_data', 'mem_addr', 'mem_data')


def parse_rtl(lines):
    """Parse RTL trace file: one line per retired insn, same tuple format as Spike."""
    trace = []
    for line in lines:
        line = line.strip()
        if not line:
            continue
        parts = line.split()
        pc       = int(parts[0], 16)
        insn     = int(parts[1], 16)
        rd       = int(parts[2])
        rd_data  = int(parts[3], 16)
        mem_addr = int(parts[4], 16)
        mem_data = int(parts[5], 16)
        trace.append((pc, insn, rd, rd_data, mem_addr, mem_data))
    return trace


def is_csr(insn):
    """CSR instructions: opcode=1110011, funct3!=0."""
    return (insn & 0x7F) == 0x73 and ((insn >> 12) & 0x7) != 0


def compare(rtl_trace, spike_trace):
    """Compare traces entry by entry. Return (pass, fail_index, detail)."""
    n = min(len(rtl_trace), len(spike_trace))
    for i in range(n):
        r, s = rtl_trace[i], spike_trace[i]
        for j, name in enumerate(FIELDS):
            # counter CSR reads differ by design - skip rd_data comparison
            if name == 'rd_data' and is_csr(r[1]):
                continue
            if r[j] != s[j]:
                return False, i, name
    if len(rtl_trace) != len(spike_trace):
        return False, n, 'trace length'
    return True, n, None


def fmt(entry):
    pc, insn, rd, rd_data, mem_addr, mem_data = entry
    return f'pc={pc:08x} insn={insn:08x} x{rd}={rd_data:08x} mem={mem_addr:08x}:{mem_data:08x}'


def main():
    if len(sys.argv) != 3:
        print(f'usage: {sys.argv[0]} <rtl.trace> <spike.log>', file=sys.stderr)
        sys.exit(1)

    with open(sys.argv[1]) as f:
        rtl_trace = parse_rtl(f)
    with open(sys.argv[2]) as f:
        spike_trace = parse_spike(f)

    ok, idx, detail = compare(rtl_trace, spike_trace)

    if ok:
        print(f'PASS: {idx} instructions matched')
        sys.exit(0)

    print(f'FAIL at instruction {idx}: mismatch on {detail}')
    if detail != 'trace length':
        print(f'  rtl:   {fmt(rtl_trace[idx])}')
        print(f'  spike: {fmt(spike_trace[idx])}')

    # print last 20 retired instructions for context
    start = max(0, idx - 19)
    print(f'\nlast {idx - start + 1} instructions (rtl):')
    for k in range(start, min(idx + 1, len(rtl_trace))):
        marker = ' >>>' if k == idx else ''
        print(f'  [{k:4d}] {fmt(rtl_trace[k])}{marker}')

    sys.exit(1)


if __name__ == '__main__':
    main()
