#!/usr/bin/env python3
"""inject each BUG_* define, run tests, report which checker catches it"""

import argparse, subprocess, sys, re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

BUGS = [
    'BUG_FWD_PRI',
    'BUG_NO_PAIR_RAW',
    'BUG_NO_PAIR_WAW',
    'BUG_FLUSH_LANE1',
    'BUG_LOAD_SIGN',
    'BUG_BRANCH_BEQ',
    'BUG_LINK_PC',
    'BUG_STALL_BUBBLE',
    'BUG_X0_WRITE',
    'BUG_CROSS_FWD',
]

VFLAGS = '--binary --timing --assert -Irtl --Mdir /tmp/dual-issue-fi'
SIM = '/tmp/dual-issue-fi/sim_core'
RE_SVA = re.compile(r'SVA: (.+)')
RE_LOCKSTEP = re.compile(r'(MISMATCH|mismatch|expected|got)', re.I)


def run(cmd, timeout=60):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout + r.stderr


def build(bug):
    """build sim with one bug defined"""
    rtl = 'rtl/core.sv rtl/regfile.sv'
    tb = 'tb/tb_core.sv tb/sva_core.sv'
    dflag = f'-CFLAGS -D{bug} -D{bug}' if bug else ''
    cmd = f'verilator {VFLAGS} {dflag} {tb} {rtl} -o sim_core 2>&1'
    rc, out = run(cmd, timeout=120)
    if rc != 0:
        return False, f'build failed: {out[-200:]}'
    return True, ''


def run_tests(bug):
    """run directed tests, return (caught, checker_desc)"""
    tests = ['alu', 'loadstore', 'branch', 'dual']
    for t in tests:
        hexf = ROOT / 'tests' / 'asm' / f'{t}.hex'
        trace = f'/tmp/dual-issue-fi/{t}.rtl.trace'
        spike_log = ROOT / 'tests' / 'asm' / f'{t}.spike.log'

        # rtl sim
        rc, out = run(f'{SIM} +hex="{hexf}" +trace="{trace}"')
        if rc != 0:
            # sva assertion fires cause nonzero exit
            m = RE_SVA.search(out)
            if m:
                return True, f'SVA ({t}): {m.group(1)}'
            return True, f'sim crash ({t}): {out[-150:]}'

        # lockstep
        rc, out = run(f'python3 "{ROOT}/scripts/lockstep.py" "{trace}" "{spike_log}"')
        if rc != 0:
            return True, f'lockstep ({t}): mismatch'

    # also run 20 random seeds
    for seed in range(20):
        rc, out = run(
            f'python3 "{ROOT}/scripts/regress.py" -n 1 -j 1 --count 50 --mix balanced',
            timeout=30
        )
        # regress.py uses SIM from /tmp/dual-issue-build, need to override
        # just run inline instead
        pass

    return False, 'NOT CAUGHT'


def run_random(bug, n_seeds=20):
    """run random seeds with the buggy sim"""
    for seed in range(n_seeds):
        s_dir = Path(f'/tmp/dual-issue-fi/rand')
        s_dir.mkdir(parents=True, exist_ok=True)
        sf = s_dir / f's{seed}.S'
        elf = s_dir / f's{seed}.elf'
        hexf = s_dir / f's{seed}.hex'
        spike_log = s_dir / f's{seed}.spike.log'
        trace = s_dir / f's{seed}.rtl.trace'

        rc, _ = run(f'python3 "{ROOT}/scripts/randgen.py" --seed {seed} --count 50 -o "{sf}"')
        if rc != 0:
            continue

        rc, _ = run(f'riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -nostdlib '
                     f'-T "{ROOT}/tests/link.ld" -o "{elf}" "{sf}"')
        if rc != 0:
            continue

        rc, _ = run(f'riscv64-unknown-elf-objcopy -O verilog --verilog-data-width 4 '
                     f'-j .text --change-addresses=-0x80000000 "{elf}" "{hexf}"')
        if rc != 0:
            continue

        rc, out = run(f'spike --isa=rv32i -m0x80000000:0x20000 -l --log-commits '
                       f'"{elf}" 2>&1 | grep "^core" > "{spike_log}"')

        rc, out = run(f'{SIM} +hex="{hexf}" +trace="{trace}"')
        if rc != 0:
            m = RE_SVA.search(out)
            if m:
                return True, f'SVA (rand seed {seed}): {m.group(1)}'
            return True, f'sim crash (rand seed {seed})'

        rc, out = run(f'python3 "{ROOT}/scripts/lockstep.py" "{trace}" "{spike_log}"')
        if rc != 0:
            return True, f'lockstep (rand seed {seed}): mismatch'

    return False, ''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--random-seeds', type=int, default=20)
    a = ap.parse_args()

    # make sure spike logs exist for directed tests
    print('building spike references...')
    for t in ['alu', 'loadstore', 'branch', 'dual']:
        hexf = ROOT / 'tests' / 'asm' / f'{t}.hex'
        elf = ROOT / 'tests' / 'asm' / f'{t}.elf'
        spike_log = ROOT / 'tests' / 'asm' / f'{t}.spike.log'
        if not spike_log.exists():
            run(f'spike --isa=rv32i -m0x80000000:0x20000 -l --log-commits '
                f'"{elf}" 2>&1 | grep "^core" > "{spike_log}"')

    results = []
    caught = 0

    for bug in BUGS:
        print(f'\n--- {bug} ---')
        ok, msg = build(bug)
        if not ok:
            print(f'  build error: {msg}')
            results.append((bug, 'BUILD FAIL', msg))
            continue

        found, checker = run_tests(bug)
        if not found:
            # try random seeds
            found, rand_checker = run_random(bug, a.random_seeds)
            if found:
                checker = rand_checker

        if found:
            caught += 1
            print(f'  CAUGHT: {checker}')
        else:
            print(f'  NOT CAUGHT')

        results.append((bug, 'CAUGHT' if found else 'MISSED', checker))

    print(f'\n{"="*60}')
    print(f'fault injection results: {caught}/{len(BUGS)} bugs caught\n')
    print(f'{"bug":<22} {"result":<10} {"checker"}')
    print(f'{"-"*22} {"-"*10} {"-"*40}')
    for bug, result, checker in results:
        print(f'{bug:<22} {result:<10} {checker}')

    sys.exit(0 if caught == len(BUGS) else 1)


if __name__ == '__main__':
    main()
