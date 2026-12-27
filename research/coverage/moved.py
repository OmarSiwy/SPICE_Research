#!/usr/bin/env python3
"""How far apart two programs or more lie on circuits of the coverage set whose bytes moved (bytes.py names them), and which is nearer to the truth.
NG=<ngspice 47> moved.py <folder of decks> <circuit-spice> <circuit-spice>... names <name of a deck>...     needs numpy

First each program against the first one: the worst node's rms in volts on 2,001 even times, that over the circuit's largest swing, the node, and the median node's. Where two lie over a thousandth
of the swing apart, each against ngspice 47 and against a careful run of the last program (reltol 1e-5, abstol 1e-13, vntol 1e-8, trtol 1); and each against itself with reltol a thousandth less and
more: where a hair moves a circuit as far as the change did, it cannot tell two programs apart.
Not over a node's own swing: one that floats and moves by half a millivolt would show as half of it.
moved.txt holds d446a498 against 4a8c04c9 (foretold, corner-value) and 9d88913e (the islands), 26 December 2026."""
import concurrent.futures, glob, os, re, subprocess, sys, tempfile
import numpy as np
from bytes import cards

HAIRS = ("reltol=0.000999", "reltol=0.001001"); CAREFUL = "reltol=1e-5 abstol=1e-13 vntol=1e-8 trtol=1"


def run(program, folder, name, options=""):
    """names of the nodes, the times, their volts by time; None where nothing came"""
    text = cards(open(f"{folder}/{name}.cir", errors="replace").read()); end = [m.start() for m in re.finditer(r"(?im)^\s*\.end\s*$", text)][-1]
    text = text[:end] + (f".options {options}\n" if options else "") + text[end:]
    text = re.sub(r"(?im)^(\s*\.(?:inc|include|lib)\s+)([\"']?)([^/\"'\s][^\"'\s]*)", lambda m: m[1] + m[2] + folder + "/" + m[3], text)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as room:
        deck, out = room + "/deck.cir", room + "/o"; open(deck, "w").write(text)
        words = [program, "-b", "-r", out, deck] if program == os.environ.get("NG") else [program, deck, "out=" + out, "format=raw", "threads=1"]
        try: subprocess.run(words, cwd=folder, capture_output=True, timeout=900)
        except subprocess.TimeoutExpired: return None
        if not os.path.exists(out): return None
        wrote = open(out, "rb").read(); at = wrote.rindex(b"Plotname:"); start = wrote.index(b"Binary:\n", at) + 8
        names = [n.lower() for n in re.findall(r"(?m)^\s+\d+\s+(\S+)\s+\S+.*$", wrote[at:start].decode(errors="replace"))]
        rows = np.frombuffer(wrote[start:], dtype="<f8"); rows = rows[:len(rows) // len(names) * len(names)].reshape(-1, len(names)); nodes = [i for i, n in enumerate(names) if n.startswith("v(")]
        return [names[i] for i in nodes], rows[:, 0].copy(), rows[:, nodes].copy()


def far(one, other):
    """how far `one` lies from `other`, as told above"""
    if one is None or other is None: return None
    end = min(one[1][-1], other[1][-1])
    if end < .99 * max(one[1][-1], other[1][-1]): return 9., 9., "one ends early", 9.
    times = np.linspace(0, end, 2001); place = {n: i for i, n in enumerate(other[0])}; swing = 1e-3; every = []
    for i, name in enumerate(one[0]):
        if name not in place: continue
        a, b = np.interp(times, one[1], one[2][:, i]), np.interp(times, other[1], other[2][:, place[name]]); swing = max(swing, np.ptp(b)); every.append((float(np.sqrt(np.mean((a - b) ** 2))), name))
    return (*(lambda w: (w[0], w[0] / swing, w[1]))(max(every)), sorted(e for e, _ in every)[len(every) // 2]) if every else None


def say(distance): return "no answer" if distance is None else "%.1e V, %.1e at %s (median %.0e)" % distance


def main():
    at = sys.argv.index("names"); folder, programs, names = os.path.abspath(sys.argv[1]), sys.argv[2:at], [n.removesuffix(".cir") for n in sys.argv[at + 1:]]; ngspice = os.environ["NG"]
    for program in (*programs, ngspice):
        if not os.access(program, os.X_OK): sys.exit("no program: " + program)
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        for name in names:
            answers = list(pool.map(lambda p: run(p, folder, name), programs)); apart = [far(a, answers[0]) for a in answers[1:]]
            print(f"{name:32}", " | ".join(map(say, apart)), flush=True)
            if all(d is not None and d[1] <= 1e-3 for d in apart): continue
            asked = [(ngspice, ""), (programs[-1], CAREFUL)] + [(p, hair) for p in programs for hair in HAIRS]; truth, careful, *hairs = pool.map(lambda j: run(j[0], folder, name, j[1]), asked)
            print(f"{'':10}from ngspice:        ", " | ".join(say(far(a, truth)) for a in answers)); print(f"{'':10}from the careful run:", " | ".join(say(far(a, careful)) for a in answers), "; ngspice", say(far(truth, careful)))
            for k, answer in enumerate(answers): print(f"{'':10}program {k + 1} by a hair: ", " | ".join(say(far(h, answer)) for h in hairs[2 * k:2 * k + 2]), flush=True)


if __name__ == "__main__": main()
