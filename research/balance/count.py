#!/usr/bin/env python3
"""What each periodic deck costs and of what: python3 -I count.py <circuit-spice built with counts.patch> [part of a name]
A line a deck: unknowns, samples, Newton rounds, Krylov steps, the evaluations of each device in the balance and in the run that checks it, the
instructions in millions without the reading, and the share the two transforms have by their loops (20.8 instructions an inner turn, measured)."""
import glob
import os
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import decks  # noqa: E402

PERF = max(glob.glob("/nix/store/*perf-linux*/bin/perf"), key=os.path.getmtime)
TURN = 20.8


def counted(program, deck, card):
    with tempfile.TemporaryDirectory() as folder:
        open(f"{folder}/d.cir", "w").write(f"trial\n{deck}{card}\n.end\n")
        told = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=900)
        return int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0]), told.stdout + told.stderr


def main():
    print(f"{'deck':44}{'kind':11}{'n':>6}{'S':>5}{'rounds':>7}{'krylov':>7}{'evals':>7}{'check':>7}{'Minstr':>9}{'transf.':>8}  said")
    for name, kind, deck, tone, harmonics in decks.every():
        if len(sys.argv) > 2 and sys.argv[2] not in name:
            continue
        empty = counted(sys.argv[1], deck, ".op")[0]
        count, text = counted(sys.argv[1], deck, f".hb {tone} {harmonics}")
        rounds = [tuple(map(int, found)) for found in re.findall(r"HB n=(\d+) S=(\d+) round=\d+ rhs=\S+ krylov=(\d+)", text)]
        if not rounds:
            print(f"{name:44}{kind:11} {text[-150:]!r}")
            continue
        n, samples, krylov = rounds[0][0], rounds[0][1], sum(found[2] for found in rounds)
        check = sum(map(int, re.findall(r"AGAIN steps=\d+ newton=(\d+)", text)))
        turns = krylov * n * (samples * (samples + 1) // 2 + samples * (samples - 1) // 2)
        said = "NOT COMPLETE" if "NOT COMPLETE" in text else " ".join(re.findall(r"not kept: .*?%", text))[:60]
        print(f"{name:44}{kind:11}{n:6}{samples:5}{len(rounds):7}{krylov:7}{len(rounds) * samples:7}{check:7}{(count - empty) / 1e6:9.1f}{TURN * turns / (count - empty):8.2f}  {said}", flush=True)


if __name__ == "__main__":
    main()
