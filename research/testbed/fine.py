"""The truth a transient is judged by: ngspice at its most accurate, taken to a step of zero.

ngspice runs three times with its longest step at a cap, a half and a quarter of it (1/2, 1/4 and 1/8 ps; 1, 1/2 and
1/4 ps for the largest cases), Newton solved to rounding and the truncation test off, so that the cap alone sets the grid.
The trapezoid's error falls four times at each halving; two runs therefore give the answer at a step of zero
(Richardson), and the two such answers of three runs say how sure it is. The method is research/vs-ngspice/truth.py's.

Where a case has edges under a picosecond the caps are halved further until the answer is sure. One is not: `snap`, 2% of
ngspice's worst error open, on one node during its 0.2 ps edges, where the transistor's own charge has kinks; 5 uV elsewhere.

`<case>.fine` holds the last answer at the finest run's own points: every source corner exactly, every point within
3 ps behind one but its first ten caps, where the restart is backward Euler's and halving a step does not quarter the error, and one in half a picosecond elsewhere. Between its points it is read by the cubic through four neighbours
of one stretch between corners (`read` here, `against` in engine/main.cpp): along lines a 20 ps edge is 0.3 mV off even at that spacing.
"""
import os

import numpy as np

import compare

SURE = .005                         # of ngspice's own error: what the answer may leave open
KEEP, BEHIND = .5e-12, 3e-12
NEAR = 1e-17                        # seconds: the same time


def corners_of(d):
    """The times at which a source bends, from 0 to the end, both included."""
    end, found = d.analysis[2], {0.0, d.analysis[2]}
    for _, _, _, (kind, values), _ in d.sources:
        if kind == "pulse":
            _, _, delay, rise, fall, width, period = values
            n = 0
            while delay + n * period < end:
                found |= {t for t in (delay + n * period + part for part in (0, rise, rise + width, rise + width + fall)) if t < end}
                n += 1
    return np.array(sorted(found))


def read(t, x, corners, at):
    """The table (times t, a row a time) at the times `at`, by the cubic through four points of one stretch between corners."""
    k = np.clip(np.searchsorted(t, at + NEAR, side="right") - 1, 0, len(t) - 2)
    edges = np.unique(np.concatenate([[0], np.minimum(np.searchsorted(t, corners - NEAR), len(t) - 1), [len(t) - 1]]))
    piece = np.clip(np.searchsorted(edges, k, side="right") - 1, 0, len(edges) - 2)
    low, high = edges[piece], edges[piece + 1]
    count = np.minimum(high - low + 1, 4)
    first = np.clip(k - 1, low, high - count + 1)
    out = np.zeros((len(at), x.shape[1]))
    for points in (2, 3, 4):
        rows = np.nonzero(count == points)[0]
        if len(rows) == 0:
            continue
        index = first[rows][:, None] + np.arange(points)
        ts = t[index]
        for j in range(points):
            w = np.ones(len(rows))
            for m in range(points):
                if m != j:
                    w *= (at[rows] - ts[:, m]) / (ts[:, j] - ts[:, m])
            out[rows] += w[:, None] * x[index[:, j]]
    return out


def lines(t, x, at):
    k = np.clip(np.searchsorted(t, at, side="right") - 1, 0, len(t) - 2)
    u = ((at - t[k]) / (t[k + 1] - t[k]))[:, None]
    return x[k] * (1 - u) + x[k + 1] * u


def raw(path):
    """A binary raw file of ngspice's `write`: time, then the vectors, a row a point."""
    with open(path, "rb") as file:
        head = file.read(1 << 20)
    start = head.index(b"Binary:\n") + 8
    fields = {line.split(b":", 1)[0].strip(): line.split(b":", 1)[1] for line in head[:start].split(b"\n") if b":" in line}
    shape = int(fields[b"No. Points"]), int(fields[b"No. Variables"])
    return np.memmap(path, np.float64, "r", start, shape)


LADDER = ((1e-12, 1e-15), (1e-12, 1e-14), (1e-11, 1e-13), (1e-10, 1e-12))      # vntol, abstol
kept_rung = [0]                     # a finer step never finishes at a tolerance a coarser one could not reach


def names(d, cap, work, part):
    return [os.path.join(work, f"fine{cap:g}.{k}") for k in range((len(d.nodes) + part - 1) // part)]


def run(d, cap, work, part, first=None):
    """ngspice on `d` with steps of at most `cap`: a raw file for every `part` nodes, and the tolerances it finished with. A run
    whose files and `.done` note already lie in `work` is taken as it is (`cases.py piece`)."""
    files = names(d, cap, work, part)
    note = os.path.join(work, f"fine{cap:g}.done")
    if os.path.exists(note):
        return files, *(float(v) for v in open(note).read().split())
    writes = ["set filetype=binary"] + [f"write {file} " + " ".join(f"v({n})" for n in d.nodes[k * part:(k + 1) * part]) for k, file in enumerate(files)]
    plain = f"tran {d.analysis[1]!r} {d.analysis[2]!r}"
    for rung in range(kept_rung[0] if first is None else first, len(LADDER)):
        volts, amperes = LADDER[rung]
        deck = d.ngspice_deck(os.path.join(work, "unused")).split("\n")
        assert plain in deck
        text = []
        for line in deck:
            if line.startswith(".options klu"):
                line += f" reltol=1e-9 vntol={volts} abstol={amperes} chgtol=1e-20 trtol=1e9 itl4=200"
            text += writes if line.startswith("wrdata ") else [line + f" 0 {cap!r}" if line == plain else line]
        compare.run_ngspice(compare.NGSPICE, "\n".join(text), work, f"fine{cap:g}")
        if os.path.exists(files[0]) and raw(files[0])[-1, 0] > .999 * d.analysis[2]:
            kept_rung[0] = rung
            open(note, "w").write(f"{volts} {amperes}")
            return files, volts, amperes
    return None


def make(d, stock, path, work, part=500):
    """Writes the fine table of `d` to `path`; `stock` is ngspice's own run at its defaults. Returns the record of how sure
    it is. The caps are halved while the answer leaves more open than SURE and the runs stay small."""
    kept_rung[0] = 0
    size = d.analysis[2] * len(d.nodes)
    shortest = min([1e-9] + [edge for _, _, _, (kind, v), _ in d.sources if kind == "pulse" for edge in (v[3], v[4])])
    caps = [1e-12, .5e-12, .25e-12] if size / .125e-12 > 2e7 else [.5e-12, .25e-12, .125e-12]
    while caps[2] > shortest / 16:                  # at least sixteen steps on the shortest edge
        caps = [cap / 2 for cap in caps]
    while True:
        runs = [run(d, cap, work, part) for cap in caps]
        if all(runs) or caps[0] > 2e-12:
            break
        caps = [2 * cap for cap in caps]            # the rounding of C / h stops Newton: `crowd` at 1/8 ps
    if not all(runs):
        raise SystemExit("ngspice finishes at no tolerance")
    while True:
        record = extrapolate(d, stock, path, caps, runs, part)
        if record["sure"] or caps[2] < min(.05e-12, shortest / 60) or size / caps[2] > 6e6:
            break
        finer = run(d, caps[2] / 2, work, part)
        if finer is None:
            break
        for file in runs[0][0]:
            os.remove(file)
        caps = [caps[1], caps[2], caps[2] / 2]
        runs = [runs[1], runs[2], finer]
    for files, _, _ in runs:
        for file in files:
            os.remove(file)
    return record


def extrapolate(d, stock, path, caps, runs, part):
    corners = corners_of(d)
    t = [np.array(raw(files[0])[:, 0]) for files, _, _ in runs]
    since = t[2] - corners[np.searchsorted(corners, t[2] + NEAR, side="right") - 1]
    kept, last = [], -1.0
    for k in range(len(t[2])):
        if NEAR < since[k] < 10 * caps[2]:
            continue                                # the first steps behind a corner are backward Euler's: not of second order
        if t[2][k] - last >= .999 * KEEP or since[k] < BEHIND or k + 1 == len(t[2]) or since[k + 1] < NEAR:
            kept.append(k)
            last = t[2][k]
    kept = np.array(kept)
    times = t[2][kept]
    own = stock[1:, 0]
    worst, square, weight = np.zeros(3), np.zeros(3), [np.gradient(times), np.gradient(own), np.gradient(times)]
    temporary = path + ".making"
    with open(temporary, "wb") as file:
        np.array([len(times), len(d.nodes)], np.int64).tofile(file)
    table = np.memmap(temporary, np.float64, "r+", 16, (len(times), len(d.nodes) + 1))
    table[:, 0] = times
    for k in range(len(runs[0][0])):                # some nodes at a time: the runs of a large case do not fit together
        x = [np.array(raw(files[k])[:, 1:]) for files, _, _ in runs]
        fine = x[2] + (x[2] - read(t[1], x[1], corners, t[2])) / 3
        before = x[1] + (x[1] - read(t[0], x[0], corners, t[1])) / 3
        columns = slice(1 + k * part, 1 + k * part + fine.shape[1])
        table[:, columns] = fine[kept]
        theirs = stock[:, columns]
        for m, wrong in enumerate((read(t[1], before, corners, times) - fine[kept], read(t[2], fine, corners, own) - theirs[1:], lines(stock[:, 0], theirs, times) - fine[kept])):
            worst[m] = max(worst[m], np.abs(wrong).max())
            square[m] += (weight[m] * (wrong ** 2).sum(1)).sum() / weight[m].sum() / len(d.nodes)
    table.flush()
    del table
    os.replace(temporary, path)                     # never through a link into another folder
    rms = np.sqrt(square)
    share = float(max(worst[0] / min(worst[1:]), rms[0] / min(rms[1:])))
    return {"cap_ps": caps[2] * 1e12, "vntol": runs[2][1], "abstol": runs[2][2], "points": len(times), "open_uV": [round(1e6 * float(v), 4) for v in (worst[0], rms[0])],
            "ngspice_mV": {"at its points": [round(1e3 * float(v), 5) for v in (worst[1], rms[1])], "along lines": [round(1e3 * float(v), 5) for v in (worst[2], rms[2])]},
            "share_open": float(f"{share:.3g}"), "sure": share <= SURE}
