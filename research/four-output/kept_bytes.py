#!/usr/bin/env python3
"""Line A's bytes: every deck with a transient under the folders given, run by a program of `trial.patch` with and without `FOUR_KEPT=save`, text and raw file held together; where that keeps all, with and without `FOUR_KEPT=cards` and no file, the text.
Usage: python3 -I kept_bytes.py <circuit-spice> <folder>...    Ends with how many were the same, differ, and gave no answer from either; and how many kept fewer columns at all."""
import concurrent.futures
import glob
import os
import re
import subprocess
import sys
import tempfile


def run(deck, knobs, writes=True):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        try:
            done = subprocess.run([sys.argv[1], deck, *([f"out={folder}/o.raw", "format=raw"] if writes else []), "threads=1"], capture_output=True, timeout=20, env={**os.environ, "FOUR_COUNTS": "1", **knobs})
        except subprocess.TimeoutExpired:
            return None
        said = re.sub(rb"(COUNTS|WHY).*\n", b"", done.stderr)
        kept = [int(one) for one in re.findall(rb"kept=(\d+)", done.stderr)]
        return done.returncode, done.stdout, said, open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b"", kept


def judge(deck):
    whole = run(deck, {})
    if whole is None or whole[0] != 0 or not whole[3]:
        return "no answer", deck
    named = run(deck, {"FOUR_KEPT": "save"})
    # What a card is told of twice is the trial's, which reads the cards once more.
    same = named is not None and whole[:2] == named[:2] and whole[3] == named[3]
    if named and any(named[4]):
        return ("same" if same else "DIFFERS") + ", fewer columns", deck
    # Without a file, what the text shows is all there is.
    whole, named = run(deck, {}, False), run(deck, {"FOUR_KEPT": "cards"}, False)
    text = whole is not None and named is not None and whole[:2] == named[:2]
    return ("same" if same and text else "DIFFERS") + (", fewer columns without a file" if named and any(named[4]) else ", all columns"), deck


# The suite's decks of 10,000 devices and more are held by hand: four runs of each are minutes.
decks = [path for folder in sys.argv[2:] for path in sorted(glob.glob(f"{folder}/**/*", recursive=True)) if path.endswith((".sp", ".cir", ".net")) and not re.search(r"0000\.sp$", path) and re.search(rb"(?im)^\s*\.tran\b", open(path, "rb").read())]
with concurrent.futures.ThreadPoolExecutor(6) as pool:
    found = list(pool.map(judge, decks))
for what in sorted({one for one, _ in found}):
    print(what, sum(one == what for one, _ in found))
for what, deck in found:
    if what.startswith("DIFFERS"):
        print(deck)
