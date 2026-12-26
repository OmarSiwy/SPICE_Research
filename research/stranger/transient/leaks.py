"""Operating points of a wire that a leak alone holds: drawn, the truth by hand.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] leaks.py [how many a leak, 300]     a minute
The circuits: 1.8 V, a leak of 1e12 to 1e17 ohm, and behind it a wire of 2 to 10 nodes on resistors of 0.5 ohm to 100 kilohm with a capacitor to ground. The truth: no current flows, so all of it
stands at 1.8 V. What a double can tell of that hangs on the leak beside the wire's own conductances, so the program must say what its level is worth: without a word it is within `reltol`,
with one within what the word says, and where nobody can tell there is no point.
26 December 2026 (DECISIONS K26), found by `sprack`: such a wire had its point by the luck of drawn signs, 149 of 200 at 1.01e13 ohm, silently off at 1e15, and for one afternoon none.
Exit 1: a level off by more than it says."""
import collections, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

LEAKS = [10 ** (exponent / 2) for exponent in range(24, 35)]


def told(program, seed, leak):
    """What became of the wire, and by how many percent its farthest node is off."""
    r = random.Random(f"leaks {seed}")
    count = r.choice((2, 3, 5, 10))
    wire = "".join(f"rw{k} w{k} w{r.randrange(k)} {r.choice((0.5, 3, 10, 33, 100, 333, 1e3, 4.7e3, 1e4, 1e5))!r}\n" for k in range(1, count))
    with tempfile.NamedTemporaryFile("w", suffix=".cir") as deck:
        deck.write(f"leak\nva a 0 1.8\nrl w{r.randrange(count)} a {leak!r}\n{wire}c1 w0 0 1p\n.op\n.end\n")
        deck.flush()
        done = subprocess.run([program, deck.name, "threads=1"], capture_output=True, text=True, timeout=60)
    said = done.stdout + done.stderr
    if "no operating point" in said or "NOT COMPLETE" in said:
        return "no point", 0
    off = max(abs(float(volts) - 1.8) for volts in re.findall(r"v\(w\d+\)\s+(\S+)", said)) / 1.8 * 100
    word = re.search(r"may be (?:off by ([0-9.]+)%|rounding)", said)
    # The word has one digit behind the point.
    if off <= (float(word[1] or "inf") + 0.05 if word else 0.1):
        return "within its word" if word else "within reltol", off
    return "BEYOND ITS WORD", off


def main():
    count, faults = int(sys.argv[1]) if len(sys.argv) > 1 else 300, 0
    for who in ("BEFORE", "OURS"):
        if who not in os.environ:
            continue
        for leak in LEAKS:
            with ThreadPoolExecutor(5) as pool:
                rows = list(pool.map(lambda seed: told(os.environ[who], seed, leak), range(count)))
            kinds = collections.Counter(kind for kind, _ in rows)
            faults += kinds["BEYOND ITS WORD"] if who == "OURS" else 0
            print(f"{who:6} {leak:.1e} ohm: " + ", ".join(f"{number} {kind} (off by {max(off for one, off in rows if one == kind):.2g}% at most)" for kind, number in kinds.most_common()))
    print(f"{faults} faults")
    return faults > 0


if __name__ == "__main__":
    sys.exit(main())
