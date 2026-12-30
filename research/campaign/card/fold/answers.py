#!/usr/bin/env python3
"""Lines 1 and 2 of KILL.md: a card's answers against the host's window of the same steps and against a careful run.

    python3 -I answers.py <decks> <folder> <deck,...> <name>=<vs-driver> [<name>=<vs-driver>...]

The first driver makes the host's two runs, which stay in <folder>; every driver makes the card's. The careful run is the host's loop at reltol 1e-6 and a
tenth of the longest step, read at the card's times by a cubic through the four points about each."""
import bisect, os, re, subprocess, sys

RELTOL, VNTOL = 1e-3, 1e-6
CARD = ["linear=held_factor", "window=12", "evaluate=cuda"]
WINDOW = ["linear=held_factor", "window=12", "bypass=none"]
LOOP = ["window=1", "bypass=none", "linear=sparse_lu", "published=updated"]
CAREFUL = LOOP + ["accuracy.reltol=1e-6", "accuracy.vntol=1e-9", "accuracy.abstol=1e-15"]


def ran(driver, deck, out, pins, again=True):
    if again or not os.path.exists(out):
        subprocess.run(["taskset", "-c", os.environ.get("CPUS", "0-15"), driver, deck, out, "workers=4", "repeats=1", *pins], check=True, capture_output=True)
    text = open(out).read()
    if "status complete" not in text:
        sys.exit(f"{out}: " + text[:200])
    steps = re.search(r"^steps accepted (\d+) rejected (\d+).* rounds (\d+)", text, re.M)
    return [int(n) for n in steps.groups()], [[float(v) for v in line.split()[1:]] for line in text.splitlines() if line.startswith("row ")]


def at(times, rows, t):
    """The careful run's row at `t`: Lagrange's cubic."""
    i = min(max(bisect.bisect_right(times, t) - 2, 0), len(times) - 4)
    near = times[i:i + 4]
    if min(b - a for a, b in zip(near, near[1:])) <= 0:
        return rows[bisect.bisect_left(times, t)][1:]
    share = [1.0] * 4
    for j in range(4):
        for k in range(4):
            if j != k:
                share[j] *= (t - near[k]) / (near[j] - near[k])
    return [sum(s * v for s, v in zip(share, column)) for column in zip(*(row[1:] for row in rows[i:i + 4]))]


def apart(rows, other):
    errors = [abs(a - b) for row, like in zip(rows, other) for a, b in zip(row, like)]
    return (sum(e * e for e in errors) / len(errors)) ** 0.5, max(errors)


def main():
    decks, folder, names, *drivers = sys.argv[1:]
    drivers = [word.split("=", 1) for word in drivers]
    os.makedirs(folder, exist_ok=True)
    for name in names.split(","):
        deck, first = os.path.join(decks, name + ".txt"), drivers[0][1]
        text = open(deck).read()
        step, end = (float(v) for v in re.search(r"^tran (\S+) (\S+)", text, re.M).groups())
        fine = os.path.join(folder, name + "-fine.txt")
        open(fine, "w").write(re.sub(r"^tran .*$", f"tran {step} {end} {min(step, end / 50) / 10}", text, count=1, flags=re.M))
        careful = ran(first, fine, os.path.join(folder, name + "-careful"), CAREFUL, again=False)[1]
        times = [row[0] for row in careful]
        steps, window = ran(first, deck, os.path.join(folder, name + "-window"), WINDOW, again=False)
        sides = [("the host's window", steps, window), ("the host's loop", *ran(first, deck, os.path.join(folder, name + "-loop"), LOOP, again=False))]
        for label, driver in drivers:
            sides.append((label + ", card", *ran(driver, deck, os.path.join(folder, f"{name}-{label}"), CARD)))
        for label, steps, rows in sides:
            told = f"{name:>21} {label:>18}: {steps[0]}+{steps[1]} steps {steps[2]} rounds, from the careful run rms {1e3 * (e := apart([r[1:] for r in rows], [at(times, careful, r[0]) for r in rows]))[0]:.4f} worst {1e3 * e[1]:.4f} mV"
            if label != "the host's loop" and len(rows) == len(window):
                worst = max(((abs(a - b) / (RELTOL * max(abs(a), abs(b)) + VNTOL), abs(a - b)) for r, w in zip(rows, window) for a, b in zip(r[1:], w[1:])), default=(0, 0))
                told += f"; from the window {worst[0]:.3f} of Newton's tolerance, {max(abs(a - b) for r, w in zip(rows, window) for a, b in zip(r[1:], w[1:])):.1e} V"
            print(told, flush=True)


main()
