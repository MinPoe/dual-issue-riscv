#!/usr/bin/env python3
"""Split a flat hex file into even/odd word banks for dual-fetch."""

import argparse, sys
from pathlib import Path

def main():
    p = argparse.ArgumentParser()
    p.add_argument("input", help="flat hex file (space-separated words)")
    p.add_argument("-o", "--outdir", default=".", help="output directory")
    a = p.parse_args()

    words = []
    for line in Path(a.input).read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("@"):
            continue
        words.extend(line.split())

    outdir = Path(a.outdir)
    even = outdir / "program_even.hex"
    odd = outdir / "program_odd.hex"

    with open(even, "w") as fe, open(odd, "w") as fo:
        for i in range(0, len(words), 2):
            fe.write(words[i] + "\n")
            fo.write((words[i + 1] if i + 1 < len(words) else "00000000") + "\n")

    print(f"wrote {even} ({(len(words)+1)//2} words)")
    print(f"wrote {odd} ({(len(words)+1)//2} words)")

if __name__ == "__main__":
    main()
