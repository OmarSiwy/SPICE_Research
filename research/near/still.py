"""still.py <deck.cir> <point.bin> <description.txt> <folder>   whether a point is a state of rest: every source held at the value it has at time 0, a run of 1 ns from the
point (`uic` with every node given), and how far each node moves from where it began. One that stands between two states of a memory falls out of it."""
import os, re, subprocess, sys
import numpy as np
from folded import flat
from contract import number, write
ENGINE = os.environ.get("ENGINE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/main-230f9ee8/circuit-spice")

def main():
    deck, point, description, folder = sys.argv[1:5]; os.makedirs(folder, exist_ok=True)
    order = [l.split()[1].lower() for l in open(description) if l.startswith("node ")]; x = np.fromfile(point)[:len(order)]
    elements, cards = flat(deck)
    for e in elements:
        if e[0][0] == "v":
            pulse = re.search(r"pulse\((\S+)", e[2]); e[2] = "dc " + (pulse[1] if pulse else e[2].split()[-1])
    kept = [c for c in cards if c.lower().startswith(".model")]
    nodes = [f".ic v({n})={v:.17g}" for n, v in zip(order, x)]
    path = os.path.join(folder, "still.cir"); write(path, elements, kept + nodes + [".save all", ".tran 1e-11 1e-9 uic"])
    done = subprocess.run([ENGINE, "still.cir", "threads=4", "format=raw", "out=still.raw"], cwd=folder, capture_output=True, text=True)
    if done.returncode: raise SystemExit(done.stderr[-400:])
    with open(os.path.join(folder, "still.raw"), "rb") as f:
        names, points = [], 0
        while (line := f.readline().decode().rstrip("\n")) != "Binary:":
            if line.startswith("No. Points:"): points = int(line.split(":")[1])
            elif line[:1] == "\t": names.append(line.split("\t")[2].lower())
        table = np.frombuffer(f.read(), np.float64)[: points * len(names)].reshape(points, len(names))
    column = {n: i for i, n in enumerate(names)}
    wave = table[:, [column.get(f"v({n})", column.get(n)) for n in order]]
    far = np.abs(wave - x).max(0)
    print(f"{os.path.basename(deck)[:-4]}: {len(order)} nodes over 1 ns with every source still, {points} points: the furthest moves {far.max() * 1e3:.3g} mV ({order[int(far.argmax())]}), {(far > 1e-3).sum()} by over 1 mV", flush=True)

if __name__ == "__main__": main()
