#!/usr/bin/env python3
"""run official riscv-tests (rv32ui, rv32um) against our RTL sim"""

import argparse, subprocess, sys, os, re, shutil
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed

ROOT = Path(__file__).resolve().parent.parent
TESTS_DIR = ROOT / 'tests' / 'riscv-tests'
CUSTOM_ENV = TESTS_DIR
LINK = TESTS_DIR / 'link.ld'

PREFIX = os.environ.get('PREFIX', 'riscv64-unknown-elf-')
CC = PREFIX + 'gcc'
OBJCOPY = PREFIX + 'objcopy'
SIM = '/tmp/dual-issue-build/sim_core'

# where to clone riscv-tests
RISCV_TESTS = Path('/tmp/riscv-tests')

# tests to skip
SKIP = {
    'rv32ui': {'fence_i', 'ma_data', 'fence'},
    'rv32um': set(),
}

RE_TOHOST = re.compile(r'tohost = (\d+)')


def run(cmd, **kw):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=60, **kw)
    if r.returncode != 0:
        return False, r.stderr.strip() or r.stdout.strip()
    return True, r.stdout.strip()


def ensure_riscv_tests():
    if (RISCV_TESTS / 'isa' / 'rv32ui').exists():
        return
    print(f'cloning riscv-tests to {RISCV_TESTS}...')
    ok, msg = run(f'git clone --depth 1 https://github.com/riscv-software-src/riscv-tests.git "{RISCV_TESTS}"')
    if not ok:
        print(f'clone failed: {msg}')
        sys.exit(1)
    ok, msg = run(f'cd "{RISCV_TESTS}" && git submodule update --init --depth 1 env')
    if not ok:
        print(f'submodule init failed: {msg}')
        sys.exit(1)


def list_tests(suite):
    src_dir = RISCV_TESTS / 'isa' / suite
    skip = SKIP.get(suite, set())
    tests = []
    for f in sorted(src_dir.glob('*.S')):
        name = f.stem
        if name == 'Makefrag' or name in skip:
            continue
        tests.append(name)
    return tests


def run_test(suite, name, out_dir):
    src = RISCV_TESTS / 'isa' / suite / f'{name}.S'
    elf = out_dir / f'{suite}-{name}.elf'
    hexf = out_dir / f'{suite}-{name}.hex'

    # include paths: our custom env (riscv_test.h) + upstream macros
    macro_dir = RISCV_TESTS / 'isa' / 'macros' / 'scalar'
    inc = f'-I"{CUSTOM_ENV}" -I"{macro_dir}"'

    # compile
    ok, msg = run(f'{CC} -march=rv32im_zicsr -mabi=ilp32 -nostdlib '
                  f'-T "{LINK}" {inc} -o "{elf}" "{src}"')
    if not ok:
        return name, 'FAIL', f'compile: {msg}'

    # generate hex (all sections except .tohost to avoid out-of-range addresses)
    ok, msg = run(f'{OBJCOPY} -O verilog --verilog-data-width 4 '
                  f'-R .tohost --change-addresses=-0x80000000 "{elf}" "{hexf}"')
    if not ok:
        return name, 'FAIL', f'hex: {msg}'

    # run RTL sim
    ok, msg = run(f'{SIM} +hex="{hexf}"')
    if not ok:
        return name, 'FAIL', f'sim: {msg}'

    # check tohost value from sim stdout
    m = RE_TOHOST.search(msg)
    if not m:
        return name, 'FAIL', 'no tohost write detected'

    tohost = int(m.group(1))
    if tohost == 1:
        return name, 'PASS', ''
    else:
        # decode: failed test number is (tohost >> 1)
        fail_test = tohost >> 1
        return name, 'FAIL', f'tohost={tohost} (test case {fail_test})'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--suite', nargs='+', default=['rv32ui', 'rv32um'])
    ap.add_argument('-j', '--jobs', type=int, default=4)
    ap.add_argument('--keep', action='store_true', help='keep build artifacts')
    a = ap.parse_args()

    ensure_riscv_tests()

    if not Path(SIM).exists():
        print(f'sim not found at {SIM}, run make sim-build first')
        sys.exit(1)

    out_dir = ROOT / 'tests' / 'riscv-tests' / 'build'
    out_dir.mkdir(parents=True, exist_ok=True)

    total_pass, total_fail = 0, 0
    all_fails = []

    for suite in a.suite:
        tests = list_tests(suite)
        skip = SKIP.get(suite, set())
        print(f'\n--- {suite}: {len(tests)} tests (skipping: {", ".join(sorted(skip)) or "none"}) ---')

        passed, failed = 0, 0
        fails = []

        with ThreadPoolExecutor(max_workers=a.jobs) as ex:
            futs = {ex.submit(run_test, suite, t, out_dir): t for t in tests}
            for f in as_completed(futs):
                name, status, msg = f.result()
                if status == 'PASS':
                    passed += 1
                    print(f'  {name}: PASS')
                else:
                    failed += 1
                    fails.append((name, msg))
                    print(f'  {name}: FAIL - {msg}')

        print(f'{suite}: {passed}/{len(tests)} passed, {failed} failed')
        if fails:
            for name, msg in sorted(fails):
                print(f'  FAIL: {name} - {msg}')

        total_pass += passed
        total_fail += failed
        all_fails.extend([(suite, n, m) for n, m in fails])

    print(f'\ntotal: {total_pass} passed, {total_fail} failed')

    if not a.keep:
        shutil.rmtree(out_dir, ignore_errors=True)

    sys.exit(1 if total_fail else 0)


if __name__ == '__main__':
    main()
