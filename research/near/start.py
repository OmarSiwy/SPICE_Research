"""start.py <driver> <folder> <deck.cir> <description.txt> [op]   an operating point begun from the solution of the circuit without its wires.

The wireless circuit (`contract.py`, wires under 1 kohm) is solved by the program as it is; its volts, spread over the nodes of each net, go into `start.bin`, from which
the driver with `start.patch` begins at rest (the whole circuit's own Newton, its own acceptance, its islands by their charge). The same driver without the file is
today's way. A line each: instructions on one core of the wireless `.op` (its whole process), of both runs; then how far the two points lie apart.
`op`: the description's transient is left out. `begun`: without today's way, and the wireless answer in the folder is used if it is there. `shuffle=<seed>`: the elements of both and the nodes'
numbers in another order, for the settling's count is a matter of luck (ISSUES.md)."""
import os, random, re, subprocess, sys
import numpy as np
from folded import flat
from contract import contract, write

PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
ENGINE = os.environ.get("ENGINE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/main-230f9ee8/circuit-spice")

def counted(command, folder):
    done = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", "count.txt"] + command, cwd=folder, capture_output=True, text=True)
    return next(float(l.split(",")[0]) for l in open(os.path.join(folder, "count.txt")) if "instructions" in l) / 1e6, done

def main():
    driver, folder, deck, description = (os.path.abspath(a) for a in sys.argv[1:5]); only_op = "op" in sys.argv[5:]
    name = os.path.basename(deck)[:-4]; folder = os.path.join(folder, name); os.makedirs(folder, exist_ok=True)
    seed = next((int(a[8:]) for a in sys.argv[5:] if a.startswith("shuffle=")), None)
    elements, cards = flat(deck)
    if seed is not None:
        name += f".{seed}"; folder += f".{seed}"; os.makedirs(folder, exist_ok=True); random.Random(seed).shuffle(elements)
    thin, of = contract(elements, 1000.0)
    kept = [c for c in cards if c.lower().startswith((".model", ".options reltol"))]
    write(os.path.join(folder, "thin.cir"), thin, kept + [".op"])
    begun = "begun" in sys.argv[5:]
    if begun and os.path.exists(os.path.join(folder, "thin.csv")): thin_count, done = float("nan"), None
    else: thin_count, done = counted([ENGINE, "thin.cir", "threads=1", "out=thin.csv"], folder)
    if done and done.returncode: raise SystemExit("the circuit without wires: " + done.stderr[-300:])
    head, row = (open(os.path.join(folder, "thin.csv")).read().split("\n")[i].split(",") for i in (0, 1))
    volts = {h.strip().lower()[2:-1]: float(v) for h, v in zip(head, row) if h.strip().lower().startswith("v(")}; volts["0"] = 0.0
    text = open(description).read()
    if only_op: text = re.sub(r"(?m)^tran .*$", "op", text)
    if seed is not None:
        # Nodes among themselves and the elements among themselves; cards and sources stay where they are.
        lines, draw = text.split("\n"), random.Random(seed)
        for kinds in (("node ",), ("r ", "c ", "x ")):
            at = [i for i, l in enumerate(lines) if l.startswith(kinds)]; mixed = [lines[i] for i in at]; draw.shuffle(mixed)
            for i, l in zip(at, mixed): lines[i] = l
        text = "\n".join(lines)
    open(os.path.join(folder, "whole.txt"), "w").write(text)
    order = [line.split()[1].lower() for line in text.split("\n") if line.startswith("node ")]
    base = {}
    base["today"] = (float("nan"), None, None, None)
    for way in ("start",) if begun else ("today", "start"):
        place = os.path.join(folder, way); os.makedirs(place, exist_ok=True)
        for old in ("start.bin", "point.bin"):
            if os.path.exists(os.path.join(place, old)): os.remove(os.path.join(place, old))
        if way == "start":
            size = len(np.fromfile(os.path.join(folder, "today", "point.bin"))) if os.path.exists(os.path.join(folder, "today", "point.bin")) else len(order) + sum(l.startswith("v") for l in text.split("\n"))
            x = np.zeros(size); x[:len(order)] = [volts[of.get(n, n)] for n in order]; x.tofile(os.path.join(place, "start.bin"))
        count, done = counted([driver, "../whole.txt", "answer.txt", "workers=1", "repeats=1"], place)
        answer = open(os.path.join(place, "answer.txt")).read() if os.path.exists(os.path.join(place, "answer.txt")) else done.stderr
        point = os.path.join(place, "point.bin")
        base[way] = (count, re.search(r"status (.*)", answer), np.fromfile(point) if os.path.exists(point) else None, re.search(r"continuation (.*)", answer))
    (a, sa, xa, ca), (b, sb, xb, cb) = base["today"], base["start"]
    line = f"{name:22} {len(order):7} nodes to {len(set(of.values())):6}; M instructions: wireless {thin_count:8.0f}, today {a:8.0f} ({sa and sa[1]}), begun {b:8.0f} ({sb and sb[1]}); {a / (b + thin_count):5.2f} times fewer"
    if xa is not None and xb is not None:
        far = np.abs(xa - xb)[:len(order)]; from_start = np.abs(xb[:len(order)] - np.fromfile(os.path.join(folder, "start", "start.bin"))[:len(order)])
        line += f"; apart {far.max():.3g} V, over 1 mV {(far > 1e-3).sum()}, over half a volt {(far > .5).sum()}; the wires' own share {from_start.max():.3g} V, median {np.median(from_start):.2g}"
    print(line, flush=True)

if __name__ == "__main__": main()
