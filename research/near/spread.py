"""spread.py <folder> <deck>...   how nearly equal the transistors are that are drawn alike (`groups.py`), over a whole run, on real BSIM4.

Each deck is run once with every node, and every transistor's current, slopes and gate capacitance saved. For three rules of grouping, over all
transistors in groups of two and more and all points of the run:
  under    share of (transistor, point) whose three volts (gate, drain and bulk over the conducting source) all lie within 1, 10, 100 mV of the group's mean
  moving   the same among the points where the group's mean moves by over 1 mV
  shape    what a transistor's distance from its mean is made of, by least squares over the run: a constant, a delay in time (the mean's own slope), the rest
  today    evaluations if each transistor is carried along its own line until its remainder leaves today's budget (theta 0.03 of the tolerance at drain,
           source and gate), as a share of all: replay, emulated on the published points
  near     the same if one that leaves its budget may first take the line of its group's member nearest to the mean, evaluated once for the group, its own
           width and threshold in it to first order; `fewer` is today over near
It counts published points and not iterates, and takes the true remainder where the engine estimates it, so `today` is a little under the engine's."""
import os, subprocess, sys
import numpy as np
from folded import flat
from contract import number, write
from groups import Drawn

ENGINE = os.environ.get("ENGINE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/main-230f9ee8/circuit-spice")
KEPT = ("id", "gm", "gds", "gmbs", "cgg")

def run(folder, path):
    """(times, volts by node name, the five values a transistor, elements, cards)"""
    elements, cards = flat(path); name = os.path.basename(path)[:-4]
    mos = [i for i, e in enumerate(elements) if e[0][0] == "m"]
    cards = [c for c in cards if not c.startswith(".save") and c != ".end"]
    deck = os.path.join(folder, name + ".saved.cir")
    write(deck, elements, cards + [".save all " + " ".join(f"@m{i}[{k}]" for i in mos for k in KEPT)])
    out = os.path.join(folder, name + ".raw")
    done = subprocess.run([ENGINE, deck, "threads=2", "format=raw", "out=" + out], capture_output=True, text=True)
    if done.returncode: raise SystemExit(name + ": " + done.stderr[-300:])
    with open(out, "rb") as f:
        names, points = [], 0
        while (line := f.readline().decode().rstrip("\n")) != "Binary:":
            if line.startswith("No. Points:"): points = int(line.split(":")[1])
            elif line[:1] == "\t": names.append(line.split("\t")[2].lower())
        table = np.frombuffer(f.read(), np.float64)[: points * len(names)].reshape(points, len(names))
    os.remove(out); os.remove(deck)
    column = {n: i for i, n in enumerate(names)}
    volts = lambda n: np.zeros(points) if n == "0" else table[:, column.get(f"v({n})", column.get(n, 0))]
    nodes = sorted({n for i in mos for n in elements[i][1]})
    values = [np.stack([table[:, column[f"@m{i}[{k}]"]] for i in mos], 1) for k in KEPT]
    return table[:, 0].copy(), {n: volts(n) for n in nodes}, values, elements, cards

def study(folder, path, say):
    time, volts, (current, gm, gds, gmbs, cgg), elements, cards = run(folder, path)
    drawn = Drawn(elements, cards=cards); points, count = current.shape
    pole = np.array([1.0 if "nmos" in next(c for c in cards if c.lower().startswith(".model " + elements[i][2].split()[0].lower())).lower() else -1.0 for i in drawn.which])
    d, g, s, b = (np.stack([volts[elements[i][1][k]] for i in drawn.which], 1) * pole for k in range(4))
    low, high = np.minimum(d, s), np.maximum(d, s)
    state = np.stack([g - low, high - low, b - low])                              # 3 x points x transistors
    slope = np.stack([gm, gds, gmbs]); size = drawn.w / drawn.l
    shift = np.array([next((number(w[7:]) for w in elements[i][2].lower().split() if w.startswith("delvto=")), 0.0) for i in drawn.which])
    unlike = len(np.unique(drawn.w)) > count / 2 or shift.any()
    top = max(np.abs(v).max() for v in volts.values())
    # Today's budget as a current at the drain and at the source, as a charge at the gate.
    share = 0.03; tolerance = lambda v: 1e-3 * np.abs(v) + 1e-6
    leak = cgg / (time[-1] - time[0])
    room = share * np.minimum(tolerance(high) * (gds + leak), tolerance(low) * (gm + gds + gmbs + leak))
    room_gate = share * tolerance(g) * cgg
    def leaves(t, k, at_state, at_current, at_slope, at_cgg):
        move = state[:, t, k] - at_state
        off = np.abs(current[t, k] - at_current - (at_slope * move).sum(0))
        return (off > room[t, k]) | (0.5 * np.abs(cgg[t, k] - at_cgg) * np.abs(move[0]) > room_gate[t, k])
    # Every transistor along its own line.
    def carried(group):
        everyone = np.arange(count); at = [state[:, 0].copy(), current[0].copy(), slope[:, 0].copy(), cgg[0].copy()]
        own = shared = 0
        for t in range(1, points):
            awake = everyone[leaves(t, everyone, *at)]
            if group is not None and len(awake):
                # The awake of a group nearest to their mean stands for the others.
                order = awake[np.argsort(group[awake], kind="stable")]; first = np.flatnonzero(np.r_[True, np.diff(group[order]) != 0]); many = np.diff(np.r_[first, len(order)])
                mean = np.add.reduceat(state[:, t][:, order], first, axis=1) / many
                far = np.abs(state[:, t][:, order] - np.repeat(mean, many, 1)).max(0)
                lead = order[[f + int(np.argmin(far[f:f + m])) for f, m in zip(first, many)]]; lead = np.repeat(lead, many)
                scale = size[order] / size[lead]
                line = [state[:, t][:, lead], current[t, lead] * scale, slope[:, t][:, lead] * scale, cgg[t, lead] * drawn.w[order] * drawn.l[order] / (drawn.w[lead] * drawn.l[lead])]
                if unlike:
                    # What width and threshold do to first order, from the group itself by least squares: no model says it, and this flatters the idea a little.
                    for f, m in zip(first, many):
                        if m < 8: continue
                        at_, to = order[f:f + m], slice(f, f + m); own_size = np.stack([np.log(size[at_] / size[lead[f]]), shift[at_] - shift[lead[f]]], 1)
                        for value, base in ((current[t, at_] - (line[2][:, to] * (state[:, t][:, at_] - line[0][:, to])).sum(0), line[1]), (cgg[t, at_], line[3])):
                            wrong = value - base[to]; base[to] += own_size @ np.linalg.lstsq(own_size, wrong, rcond=None)[0]
                near = ~leaves(t, order, *line) & (order != lead)
                took = order[near]; shared += len(took)
                at[0][:, took], at[1][took], at[2][:, took], at[3][took] = line[0][:, near], line[1][near], line[2][:, near], line[3][near]
                awake = order[~near]
            own += len(awake)
            at[0][:, awake], at[1][awake], at[2][:, awake], at[3][awake] = state[:, t][:, awake], current[t, awake], slope[:, t][:, awake], cgg[t, awake]
        return own / (count * (points - 1)), shared / (count * (points - 1))
    today, _ = carried(None)
    for rule, group in (("cell", drawn.cell()), ("around 2", drawn.around(2)), ("all around", drawn.around(10 ** 6))):
        size_of = np.bincount(group); many = size_of[group]; inside = many > 1
        sums = np.zeros((3, points, len(size_of)))
        for axis in range(3): np.add.at(sums[axis].T, group, state[axis].T)
        mean = sums / size_of
        off = state - mean[:, :, group]; far = np.abs(off).max(0)[:, inside]
        moves = np.abs(np.gradient(mean, axis=1)).max(0)[:, group][:, inside] > 1e-3
        under = [float((far < e).mean()) if inside.any() else 0 for e in (1e-3, 1e-2, 1e-1)]
        moving = [float((far[moves] < e).mean()) if moves.any() else 0 for e in (1e-3, 1e-2, 1e-1)]
        # Distance as a constant and a delay, over all three volts at once, points weighed by the time they stand for.
        weight = np.gradient(time); slew = np.gradient(mean, time, axis=1)[:, :, group]
        total = (off ** 2 * weight[None, :, None]).sum((0, 1))
        flatly = (off * weight[None, :, None]).sum(1, keepdims=True) / weight.sum(); rest = off - flatly
        lean = slew - (slew * weight[None, :, None]).sum(1, keepdims=True) / weight.sum()
        late = (rest * lean * weight[None, :, None]).sum((0, 1)) / np.maximum((lean ** 2 * weight[None, :, None]).sum((0, 1)), 1e-300)
        left = ((rest - late * lean) ** 2 * weight[None, :, None]).sum((0, 1)); still = (rest ** 2 * weight[None, :, None]).sum((0, 1))
        whole = total[inside].sum() or 1.0
        shape = (1 - still[inside].sum() / whole, (still - left)[inside].sum() / whole, left[inside].sum() / whole)
        near, _ = carried(group)
        pct = lambda many: " ".join(f"{x:5.0%}" for x in many)
        say(f"{os.path.basename(path)[:-4] if rule == 'cell' else '':28} {count if rule == 'cell' else '':>6} {rule:11} {len(size_of):6} {pct(under)}   {pct(moving)}   {pct(shape)}   {np.median(np.abs(late[inside])) * 1e12 if inside.any() else 0:7.2f}   {today:6.1%} {near:6.1%} {today / max(near, 1e-9):6.2f}")

if __name__ == "__main__":
    os.makedirs(sys.argv[1], exist_ok=True)
    print(f"{'deck':28} {'mos':>6} {'rule':11} {'groups':>6} {'under 1, 10, 100 mV':>17}   {'moving: the same':>17}   {'const delay rest':>17}   {'ps':>7}   {'today':>6} {'near':>6} {'fewer':>6}", flush=True)
    for path in sys.argv[2:]: study(sys.argv[1], path, lambda line: print(line, flush=True))
