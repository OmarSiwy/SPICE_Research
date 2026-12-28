"""folded.py <program> <folder> [apart] [merge] [tight] [careful] [bare] <deck>...   each deck and the same circuit with one element a class, side by side.

A deck as typed (`typed.py`'s flat ones, or a sized `.sp` of the suite) in. Written into the folder: `<name>.fold.cir`, one element for each class
that `quotient.refine` leaves, between one node a class, with `m=` the class's size (a source stands once). Both run on one core; a line a deck:
elements, elements left, points, instructions (perf), and the furthest any saved node lies apart. `merge` folds only what stands side by side at the
same nodes. `apart` first parts equal nodes that one element joins (the two halves of a latch), so that no half is made to follow the other.
`tight` runs both at tolerances a thousand times smaller, where what is left between them is no longer Newton's stop. `careful` runs the whole circuit
a third time, so and at a twentieth of the print step, and says how far each of the two lies from that: the most, and the root mean square. `bare`
takes `chgtol` and `abstol` out of the step's bound: what is left of it does not change when a charge and its current are scaled together."""
import os, re, subprocess, sys
import numpy as np
from quotient import refine, suite

PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
PINS = {"m": 4, "r": 2, "c": 2, "l": 2, "v": 2, "d": 2, "q": 3, "j": 3}

def flat(path):
    """(elements, cards) of a deck: elements as [letter, nodes, the rest of the line]."""
    if path.endswith(".sp"):
        elements, _ = suite(path)
        cards = []; inside = False
        for line in open(path):
            if line.startswith(".subckt"): inside = True
            elif line.startswith(".ends"): inside = False
            elif not inside and line[0] == ".": cards.append(line.rstrip())
        sources = iter([line.split()[0] for line in open(path) if line[0] == "v"])
        return [[k if k != "v" else next(sources), list(n), v] for k, n, v in elements], cards
    elements, cards = [], []
    for line in open(path):
        line = line.rstrip()
        if not line or line[0] == "*": continue
        if line[0] == ".": cards.append(line); continue
        k = line[0].lower(); f = line.split(None, 1 + PINS[k])
        elements.append([k if k != "v" else f[0], [n.lower() for n in f[1:1 + PINS[k]]], f[1 + PINS[k]] if len(f) > 1 + PINS[k] else ""])
    return elements, cards

def fold(elements, cards, apart, merge):
    start = {}
    for card in cards:
        if card.lower().startswith((".ic", ".nodeset")):
            for node, volts in re.findall(r"v\((\S+?)\)\s*=\s*(\S+)", card.lower()): start[node] = start.get(node, "") + card[:3] + volts
    names, number = ["0"], {"0": 0}
    for _, nodes, _ in elements:
        for n in nodes:
            if n not in number: number[n] = len(names); names.append(n)
    if merge: colour = np.arange(len(names))
    else:
        while True:
            _, colour, _, rounds, _, _ = refine([(k[0], n, v) for k, n, v in elements], start, False)
            if not apart: break
            # Of two equal nodes at one element the one that comes first in the deck gets a mark of its own.
            marks = {}
            for k, nodes, _ in elements:
                for i, a in enumerate(nodes):
                    for b in nodes[i + 1:]:
                        if a != b and a != "0" and b != "0" and colour[number[a]] == colour[number[b]]:
                            first = min(number[a], number[b]); marks[names[first]] = 1
            if not marks: break
            for n in marks: start[n] = start.get(n, "") + " first"
    stands = {}
    for i, c in enumerate(colour): stands.setdefault(int(c), names[i])
    of = {n: stands[int(colour[number[n]])] for n in names}
    classes = {}
    for k, nodes, value in elements:
        to = [of[n] for n in nodes]
        key = (k[0], value, tuple(sorted(to)) if k in "rc" else tuple(to))
        classes.setdefault(key, [k, to, value, 0])[3] += 1
    out = []
    for i, (k, nodes, value, many) in enumerate(classes.values()):
        if k in "rcl" and nodes[0] == nodes[1]: continue
        if k[0] == "v": out.append(f"{k} {nodes[0]} {nodes[1]} {value}"); continue
        already = re.search(r"\bm=(\S+)", value)
        if already: value = value.replace(already[0], ""); many *= float(already[1])
        out.append(f"{k}{i} {' '.join(nodes)} {value}" + (f" m={many}" if many != 1 else ""))
    told, seen = [], set()
    for card in cards:
        if card.lower().startswith((".ic", ".nodeset", ".save")):
            card = re.sub(r"v\((\S+?)\)", lambda m: f"v({of.get(m[1].lower(), m[1])})", card)
            if not card.startswith(".save") and card in seen: continue
            seen.add(card)
        told.append(card)
    return out, told, of

def run(program, deck, folder):
    out = os.path.join(folder, "o.csv")
    counted = os.path.join(folder, "i.txt")
    done = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", counted, program, deck, "threads=1", "out=" + out], capture_output=True, text=True)
    count = next(float(l.split(",")[0]) for l in open(counted) if "instructions" in l)
    if done.returncode: return None, count, done.stderr.strip()[-160:]
    with open(out) as f: head = [h.strip().lower() for h in f.readline().split(",")]
    return (head, np.loadtxt(out, delimiter=",", skiprows=1, ndmin=2)), count, ""

def main():
    program, folder = sys.argv[1:3]; words = sys.argv[3:]
    os.makedirs(folder, exist_ok=True)
    print(f"{'deck':24} {'elements':>8} {'left':>7} {'fewer':>7} {'points':>13} {'instructions, M':>19} {'fewer':>6}  furthest apart")
    for path in [w for w in words if w not in ("apart", "merge", "tight", "careful", "bare")]:
        name = os.path.basename(path).rsplit(".", 1)[0]
        elements, cards = flat(path)
        models = [c for c in cards if c.lower().startswith(".model")]
        less, told, of = fold(elements, cards, "apart" in words, "merge" in words)
        whole, folded = os.path.join(folder, name + ".whole.cir"), os.path.join(folder, name + ".fold.cir")
        cards = [c for c in cards if c not in models and c != ".end"]; told = [c for c in told if c not in models and c != ".end"]
        saved = next((c for c in cards if c.startswith(".save")), ".save"); nodes = re.findall(r"v\((\S+?)\)", saved)
        if "bare" in words:
            for held in (cards, told): held.append(".options chgtol=1e-40 abstol=1e-40")
        if "tight" in words:
            for held in (cards, told): held[:] = [c for c in held if not c.startswith(".options")] + [".options reltol=1e-6 vntol=1e-9 abstol=1e-15"]
        cards = [c if not c.startswith(".save") else ".save " + " ".join(f"v({n})" for n in nodes) for c in cards]
        told = [c if not c.startswith(".save") else ".save " + " ".join(f"v({n})" for n in dict.fromkeys(of[n.lower()] for n in nodes)) for c in told]
        for where, body, rest in ((whole, [f"{k if k[0] == 'v' else k + str(i)} {' '.join(n)} {v}" for i, (k, n, v) in enumerate(elements)], cards), (folded, less, told)):
            open(where, "w").write("\n".join(["* " + name] + models + body + rest + [".end"]) + "\n")
        (a, ia, sa), (b, ib, sb) = run(program, whole, folder), run(program, folded, folder)
        line = f"{name:24} {len(elements):8} {len(less):7} {len(elements) / len(less):7.2f}"
        if a is None or b is None: print(line, "no answer:", sa, "|", sb, flush=True); continue
        apart = []
        for n in nodes:
            # Of a complex answer the real part and the other are two columns whose heads both name the node.
            ia_, ib_ = ([i for i, h in enumerate(side[0]) if f"v({m})" in h] for side, m in ((a, n.lower()), (b, of[n.lower()])))
            if not ia_ or len(ia_) != len(ib_): continue
            wa, wb = a[1][:, ia_].T, b[1][:, ib_].T
            same = a[1].shape[0] == b[1].shape[0] and np.allclose(a[1][:, 0], b[1][:, 0], rtol=1e-6, atol=0)
            apart.append((float(np.abs(wa - (wb if same else np.stack([np.interp(a[1][:, 0], b[1][:, 0], w) for w in wb]))).max()), n))
        most = max(apart) if apart else (float("nan"), "none")
        beside = ""
        if "careful" in words:
            asked = next(c for c in cards if c.startswith(".tran")).split(); step = float(re.sub("p$", "e-12", re.sub("n$", "e-9", asked[1]))) / 20
            slow = [c for c in cards if not c.startswith((".options", ".tran"))] + [".options reltol=1e-6 vntol=1e-9 abstol=1e-15", " ".join((asked[:3] + ["0", format(step, "g")]) + ["uic"] * ("uic" in asked))]
            where = os.path.join(folder, name + ".careful.cir")
            open(where, "w").write(open(whole).read().split("\n.")[0] + "\n" + "\n".join(models + [l for l in open(whole).read().split("\n")[1:] if l and l[0] not in ".*+"] + slow + [".end"]) + "\n")
            c, _, sc = run(program, where, folder)
            if c is None: beside = "  careful: " + sc
            else:
                far = []
                for side, to in ((a, lambda n: n), (b, lambda n: of[n])):
                    off = []
                    for n in nodes:
                        h = f"v({n.lower()})"
                        if h in c[0]:
                            t = c[1][:, 0]; off.append(np.interp(t, side[1][:, 0], side[1][:, side[0].index(f"v({to(n.lower())})")]) - c[1][:, c[0].index(h)])
                    off = np.array(off); far.append((np.abs(off).max(), np.sqrt((off ** 2).mean(axis=1)).max()))
                beside = f"  from the careful run: whole {far[0][0] * 1e3:.3f} mV, rms {far[0][1] * 1e3:.4f}; folded {far[1][0] * 1e3:.3f}, {far[1][1] * 1e3:.4f}"
        print(f"{line} {a[1].shape[0]:6}/{b[1].shape[0]:6} {ia / 1e6:9.0f} {ib / 1e6:9.0f} {ia / ib:6.2f}  {most[0]:.3g} V at {most[1]}{beside}", flush=True)

if __name__ == "__main__": main()
