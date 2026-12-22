#!/usr/bin/env python3
"""TICER on a layout's deck: wire nodes faster than a time constant leave the circuit before the run.

    python3 ticer.py <layout> <limit in ps> ...     one line of JSON a limit

A node goes when only resistors and capacitors meet at it, its C over G is under the limit, and it has at most `MOST`
resistive neighbours. Its conductance is passed on exactly (star to mesh), each of its capacitors is shared among its
neighbours by their conductance: exact at DC, right to first order in time, every element stays positive (Sheehan, ICCAD
1999, "TICER: realizable reduction of extracted RC circuits"). Both decks run from the same voltages with exact solves and ce-publish; the nodes that stay
are compared, in volts, on the unreduced run's grid.

kill (committed before the first run): on digital_pll and on caravel_clocking no limit keeps every remaining node within
the accuracy limit of CAMPAIGN.md (the larger of ngspice's own added error and 1% of its total error, worst and rms) with
1.5 times fewer unknowns and 1.5 times less linear work (sweeps x (entries of the thinned L x 2 + entries of A)).
"""
import json
import os
import sys

import judge
import numpy as np

MOST = 6
STOP = ["share=1e-5", "relative=1"]


def reduce(lines, limit):
    r, c, held = {}, {}, {"0", "vdd"}
    def add(table, a, b, v):
        if a != b:
            for x, y in ((a, b), (b, a)):
                row = table.setdefault(x, {})
                row[y] = row.get(y, 0.0) + v
    rest, nodes = [], []
    for line in lines:
        w = line.split()
        if w[0] == "r":
            add(r, w[1], w[2], 1 / float(w[3]))
        elif w[0] == "c":
            add(c, w[1], w[2], float(w[3]))
        elif w[0] == "node":
            nodes.append(w[1])
        else:
            rest.append(line)
            if w[0] == "m":
                held.update(w[2:6])
            elif w[0] in ("vdc", "vpulse"):
                held.add(w[1])
    waiting, gone = [n for n in nodes if n not in held], set()
    while waiting:
        again = set()
        for k in waiting:
            if k in gone:
                continue
            g, own = r.get(k, {}), c.get(k, {})
            total = sum(g.values())
            if not g or len(g) > MOST or sum(own.values()) >= limit * total:
                continue
            share = [(i, v / total) for i, v in g.items()]
            for i in g:
                del r[i][k]
            for j in own:
                del c[j][k]
            for x, (i, si) in enumerate(share):
                for j, _ in share[x + 1:]:
                    add(r, i, j, g[i] * g[j] / total)
                for j, farads in own.items():
                    add(c, i, j, si * farads)
                again.add(i)
            r.pop(k, None), c.pop(k, None), gone.add(k)
        waiting = sorted(n for n in again if n not in gone and n not in held)
    text = [f"node {n}\n" for n in nodes if n not in gone]
    for kind, table, value in (("r", r, lambda v: 1 / v), ("c", c, lambda v: v)):
        order = {n: i for i, n in enumerate(["0"] + nodes)}
        text += [f"{kind} {a} {b} {value(v)!r}\n" for a, row in table.items() for b, v in row.items() if order[a] < order[b]]
    return text[: len(nodes) - len(gone)] + [x for x in rest if not x.startswith("tran")] + text[len(nodes) - len(gone):] + [x for x in rest if x.startswith("tran")], [n for n in nodes if n not in gone], nodes


def main():
    name = judge.ready(sys.argv[1])
    folder = os.path.join(judge.DATA, "cases")
    lines = open(os.path.join(folder, name + ".txt")).readlines()
    wave, other = (os.path.join(judge.DATA, f"ticer.{os.getpid()}.{k}") for k in "ab")
    whole = judge.simulate(name, "fronts,ce-publish", [], wave)
    held = judge.simulate(name, "mx-incomplete,ce-publish", ["incomplete=1e-3", *STOP], other)
    ngspice = judge.simulate(name, "fronts", [], other)
    a = judge.waveform(wave)
    work = lambda d: d["counts"]["solves"] * (2 * d["notes"]["left"] + d["size"]["entries"])
    b = judge.waveform(other)
    own = [float(np.abs(a[:, 1:] - b[:, 1:]).max()), float(np.sqrt(((a[:, 1:] - b[:, 1:]) ** 2).mean()))] if a.shape == b.shape else None
    print(json.dumps({"case": name, "limit_ps": 0, "unknowns": whole["size"]["unknowns"], "resistors": whole["size"]["resistors"], "capacitors": whole["size"]["capacitors"], "iterations": whole["counts"]["iterations"],
                      "work": work(held), "left": held["notes"]["left"], "sweeps": held["counts"]["solves"], "ngspice_added": own, "ngspice_total": ngspice.get("error")}), flush=True)
    with open(os.path.join(folder, name + ".ngspice"), "rb") as file:
        _, columns = np.fromfile(file, np.int64, 2)
        start = np.fromfile(file, np.float64, columns + 1)
    for limit in sys.argv[2:]:
        text, kept, nodes = reduce(lines, float(limit) * 1e-12)
        small = f"{name}~{limit}"
        place = {n: i for i, n in enumerate(nodes)}
        index = np.array([1 + place[n] for n in kept])
        open(os.path.join(folder, small + ".txt"), "w").writelines(text)
        judge.cases.write_table(os.path.join(folder, small + ".ngspice"), np.concatenate([[0.0], start[index]])[None, :])
        d = judge.simulate(small, "fronts,ce-publish", [], other)
        if "refused" in d:
            print(json.dumps({"case": small, "refused": d["refused"]}), flush=True)
            continue
        h = judge.simulate(small, "mx-incomplete,ce-publish", ["incomplete=1e-3", *STOP], other + "h")
        b = judge.waveform(other)
        same = a.shape[0] == b.shape[0] and np.abs(a[:, 0] - b[:, 0]).max() < 1e-20
        worst, square, count = 0.0, 0.0, 0
        for k in range(len(b)):                 # on the reduced run's times, along the lines of the whole run
            if same:
                row = a[k, index]
            else:
                j = min(max(int(np.searchsorted(a[:, 0], b[k, 0])), 1), len(a) - 1)
                u = (b[k, 0] - a[j - 1, 0]) / (a[j, 0] - a[j - 1, 0])
                row = a[j - 1, index] + u * (a[j, index] - a[j - 1, index])
            e = np.abs(row - b[k, 1:])
            worst, square, count = max(worst, float(e.max())), square + float((e ** 2).sum()), count + e.size
        print(json.dumps({"case": small, "limit_ps": float(limit), "unknowns": d["size"]["unknowns"], "resistors": d["size"]["resistors"], "capacitors": d["size"]["capacitors"], "iterations": d["counts"]["iterations"],
                          "work": work(h) if "refused" not in h else None, "left": h.get("notes", {}).get("left"), "sweeps": h.get("counts", {}).get("solves"), "same_grid": bool(same), "apart": [worst, (square / count) ** 0.5]}), flush=True)
    for path in (wave, other, other + "h"):
        if os.path.exists(path):
            os.remove(path)


if __name__ == "__main__":
    os.makedirs(os.path.join(judge.DATA, "cases"), exist_ok=True)
    judge.subprocess.run(["make", "-s", "-C", judge.TESTBED, f"BUILD={os.path.dirname(judge.BINARY)}"], check=True)
    if not os.path.exists(os.path.join(judge.DATA, "model")):
        os.symlink("/home/claude/work/testbed-data/model", os.path.join(judge.DATA, "model"))
    main()
