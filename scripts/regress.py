#!/usr/bin/env python3
"""run N random seeds through lockstep regression"""

import argparse, subprocess, sys, os, shutil
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed

ROOT = Path(__file__).resolve().parent.parent
RANDGEN = ROOT / 'scripts' / 'randgen.py'
LOCKSTEP = ROOT / 'scripts' / 'lockstep.py'
LINK = ROOT / 'tests' / 'link.ld'

PREFIX = os.environ.get('PREFIX', 'riscv64-unknown-elf-')
CC = PREFIX + 'gcc'
OBJCOPY = PREFIX + 'objcopy'
SPIKE = 'spike --isa=rv32im_zicsr -m0x80000000:0x20000'
SIM = '/tmp/dual-issue-build/sim_core'


def run(cmd, **kw):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=30, **kw)
    if r.returncode != 0:
        return False, r.stderr.strip() or r.stdout.strip()
    return True, r.stdout.strip()


def run_seed(seed, count, mix, out_dir):
    s = out_dir / f'seed_{seed}.S'
    elf = out_dir / f'seed_{seed}.elf'
    hexf = out_dir / f'seed_{seed}.hex'
    spike_log = out_dir / f'seed_{seed}.spike.log'
    rtl_trace = out_dir / f'seed_{seed}.rtl.trace'

    # generate
    ok, msg = run(f'python3 "{RANDGEN}" --seed {seed} --count {count} --mix {mix} -o "{s}"')
    if not ok: return seed, False, f'gen: {msg}'

    # assemble
    ok, msg = run(f'{CC} -march=rv32im_zicsr -mabi=ilp32 -nostdlib -T "{LINK}" -o "{elf}" "{s}"')
    if not ok: return seed, False, f'asm: {msg}'

    # hex
    ok, msg = run(f'{OBJCOPY} -O verilog --verilog-data-width 4 -j .text '
                  f'--change-addresses=-0x80000000 "{elf}" "{hexf}"')
    if not ok: return seed, False, f'hex: {msg}'

    # spike
    ok, msg = run(f"{SPIKE} -l --log-commits \"{elf}\" 2>&1 | grep '^core' > \"{spike_log}\"")
    if not ok: return seed, False, f'spike: {msg}'

    # rtl sim
    ok, msg = run(f'{SIM} +hex="{hexf}" +trace="{rtl_trace}"')
    if not ok: return seed, False, f'rtl: {msg}'

    # lockstep
    ok, msg = run(f'python3 "{LOCKSTEP}" "{rtl_trace}" "{spike_log}"')
    if not ok: return seed, False, f'lockstep: {msg}'

    return seed, True, msg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-n', '--seeds', type=int, default=100)
    ap.add_argument('-j', '--jobs', type=int, default=4)
    ap.add_argument('--count', type=int, default=50, help='instructions per test')
    ap.add_argument('--mix', default='balanced')
    ap.add_argument('--keep', action='store_true', help='keep generated files on pass')
    a = ap.parse_args()

    out_dir = ROOT / 'tests' / 'rand'
    out_dir.mkdir(parents=True, exist_ok=True)

    # check sim is built
    if not Path(SIM).exists():
        print(f'sim not found at {SIM}, run make sim-build first')
        sys.exit(1)

    passed, failed = 0, 0
    fails = []

    with ThreadPoolExecutor(max_workers=a.jobs) as ex:
        futs = {ex.submit(run_seed, s, a.count, a.mix, out_dir): s
                for s in range(a.seeds)}
        for f in as_completed(futs):
            seed, ok, msg = f.result()
            if ok:
                passed += 1
                print(f'  seed {seed:3d}: PASS')
            else:
                failed += 1
                fails.append((seed, msg))
                print(f'  seed {seed:3d}: FAIL - {msg}')

    print(f'\n{passed}/{a.seeds} passed, {failed} failed')
    if fails:
        print('failed seeds:')
        for seed, msg in sorted(fails):
            print(f'  {seed}: {msg}')
        sys.exit(1)

    if not a.keep:
        shutil.rmtree(out_dir, ignore_errors=True)

    sys.exit(0)


if __name__ == '__main__':
    main()
