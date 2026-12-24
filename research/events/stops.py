#!/usr/bin/env python3
"""Does a run with events finish, tolerance by tolerance, beside ngspice (docs/DECISIONS.md SC18).

    python3 stops.py <ngspice 47> <name>=<circuit-spice>... [-- <deck>...]

Every deck of `decks/`, or those named, at `reltol` 1e-3 to 1e-6 with the default tolerances and with `vntol=1e-9 abstol=1e-13 trtol=1`:
the points of each program's run, and where it stopped if it did.
"""
import array
import concurrent.futures
import glob
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
FINE = "vntol=1e-9 abstol=1e-13 trtol=1"
SECONDS = 400


def raw(path):
    """The vectors of a binary raw file by name."""
    data = open(path, "rb").read()
    at = data.index(b"Binary:\n")
    names = re.findall(r"^\s+\d+\s+(\S+)\s+\S+\s*$", data[:at].decode(), re.M)
    values = array.array("d")
    body = data[at + 8:]
    values.frombytes(body[:len(body) // (8 * len(names)) * 8 * len(names)])
    return {name: values[k::len(names)] for k, name in enumerate(names)}


def deck_at(path, options):
    return re.sub(r"^\.tran", f".options {options}\n.tran", open(path).read(), count=1, flags=re.M)


def run(program, text, folder):
    """The vectors of one run, or None where the program wrote none in time. ngspice is the one named so."""
    deck, out = os.path.join(folder, "d.cir"), os.path.join(folder, "o.raw")
    open(deck, "w").write(text)
    command = [program, "-n", "-b", "-r", out, deck] if os.path.basename(program) == "ngspice" else [program, deck, "out=" + out, "format=raw", "threads=1"]
    try:
        subprocess.run(command, capture_output=True, timeout=SECONDS)
    except subprocess.TimeoutExpired:
        return None
    return raw(out) if os.path.exists(out) and os.path.getsize(out) else None


def one(job):
    program, path, options = job
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        got = run(program, deck_at(path, options), folder)
    if not got or not len(got["time"]):
        return "none"
    end = [seconds(w) for w in re.search(r"^\.tran\s+(.*)$", open(path).read(), re.M)[1].split()[:2]][1]
    reached = got["time"][-1]
    return f"{len(got['time'])}" + ("" if reached >= end * (1 - 1e-9) else f" STOPS at {reached / end:.2f}")


def seconds(word):
    scale = {"f": 1e-15, "p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3}
    return float(word[:-1]) * scale[word[-1]] if word[-1] in scale else float(word)


def main():
    words = sys.argv[1:]
    named = words[words.index("--") + 1:] if "--" in words else [os.path.basename(p)[:-4] for p in sorted(glob.glob(os.path.join(HERE, "decks", "*.cir")))]
    programs = [("ngspice", words[0])] + [w.split("=", 1) for w in words[1:words.index("--") if "--" in words else None]]
    cases = [(name, f"reltol={r} {more}".strip()) for name in named for r in ("1e-3", "1e-4", "1e-5", "1e-6") for more in ("", FINE)]
    jobs = [(p, os.path.join(HERE, "decks", name + ".cir"), options) for name, options in cases for _, p in programs]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        got = list(pool.map(one, jobs))
    stopped = [0] * len(programs)
    for k, (name, options) in enumerate(cases):
        row = got[k * len(programs):(k + 1) * len(programs)]
        stopped = [s + ("STOPS" in r or r == "none") for s, r in zip(stopped, row)]
        print(f"{name:8} {options.replace(FINE, 'fine'):18} " + " | ".join(f"{p[0]} {r}" for p, r in zip(programs, row)))
    print("stopped:", ", ".join(f"{p[0]} {s} of {len(cases)}" for p, s in zip(programs, stopped)))


if __name__ == "__main__":
    main()
