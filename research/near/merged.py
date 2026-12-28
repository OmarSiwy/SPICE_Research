"""merged.py <folder> <deck>...   does a layout fold again once its small wires are gone, and what does that cost in volts.

For each limit in ohm: nodes that wires under it join are one (`contract.py`); the classes that `quotient.refine` then leaves with every value counted, and with
widths, areas and farads rounded to 5%; and how far the saved nodes of the run lie from those of the whole deck, both at the deck's own tolerances."""
import os, re, subprocess, sys
import numpy as np
from folded import flat
from quotient import refine
from contract import contract, number, write
ENGINE = os.environ.get("ENGINE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/main-230f9ee8/circuit-spice")

def coarse(value):
    def near(m): return f"{m[1]}{round(np.log(max(number(m[2]), 1e-30)) / 0.05)}"
    return re.sub(r"(^|\b(?:w|ad|as|pd|ps)=)([-+0-9.e]+[a-z]*)", near, value) if value[:1].isdigit() or "=" in value else value

def solve(folder, name, elements, cards, of=None):
    path = os.path.join(folder, name + ".cir"); write(path, elements, cards, of)
    done = subprocess.run([ENGINE, path, "threads=2", "out=" + path + ".csv"], capture_output=True, text=True)
    if done.returncode: return None
    head = open(path + ".csv").readline().lower().strip().split(","); return [h.strip() for h in head], np.loadtxt(path + ".csv", delimiter=",", skiprows=1)

def main():
    folder = sys.argv[1]; os.makedirs(folder, exist_ok=True)
    print(f"{'deck':22} {'wires under':>11} {'nodes':>7} {'elements':>8} {'classes':>8} {'fewer':>6} {'rounded':>8} {'fewer':>6}   furthest from the whole deck, rms")
    for deck in sys.argv[2:]:
        elements, cards = flat(deck); name = os.path.basename(deck)[:-4]; whole = solve(folder, "whole", elements, cards)
        saved = re.findall(r"v\((\S+?)\)", next(c for c in cards if c.startswith(".save")))
        for ohms in (0, 1, 5, 20, 1000):
            less, of = contract(elements, ohms)
            count = lambda given: len(np.unique(refine([(k[0], n, v) for k, n, v in given], {}, False)[2]))
            exact, rounded = count(less), count([(k, n, v if k[0] == "v" else coarse(v)) for k, n, v in less])
            run = solve(folder, "less", less, cards, of) if ohms else whole; said = "no answer"
            if run and whole:
                off = np.array([np.interp(whole[1][:, 0], run[1][:, 0], run[1][:, run[0].index(f"v({of.get(n.lower(), n.lower())})")]) - whole[1][:, whole[0].index(f"v({n.lower()})")] for n in saved])
                said = f"{np.abs(off).max() * 1e3:9.3f} mV, {np.sqrt((off ** 2).mean(1)).max() * 1e3:8.4f}"
            print(f"{name:22} {ohms:8} ohm {len(set(of.values())):7} {len(less):8} {exact:8} {len(less) / exact:6.2f} {rounded:8} {len(less) / rounded:6.2f}   {said}", flush=True)

if __name__ == "__main__": main()
