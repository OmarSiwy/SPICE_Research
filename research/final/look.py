"""look.py run <row>... | draw <row>...   both programs' waveforms of a headline over each other, for the eye: a fast wrong answer is worth nothing.

`run`: one run of ours (four threads) and one of ngspice as it comes (KLU, one core), the decks of final.py with every node saved, on cores 8 to 12, beside other work, no time taken; the answers stay in $FINAL_OUT/look/<row>.{ours,ngspice}.raw.
`draw` (matplotlib): $FINAL_OUT/look/<row>.png, fifteen nodes, ngspice wide and grey, ours thin and red, the careful run dotted; and in words, over every node and not the saved ones alone: who switches, how far apart, how much later.
An operating point has no picture: its volts are laid side by side. ngspice's of layout_rw is its whole run, $FINAL_OUT/night/n1/n.raw, which kept 37 nodes."""
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import final
from final import OUT, ROWS

LOOK = os.path.join(OUT, "look")


def run(row):
    os.makedirs(LOOK, exist_ok=True)
    path = ROWS[row][1]
    for way, name, cores in (("t4", "ours", "8-11"), ("n1", "ngspice", "12")):
        if row == "layout_rw" and way == "n1":
            shutil.copy(f"{OUT}/night/n1/n.raw", f"{LOOK}/{row}.ngspice.raw")
            continue
        words, _, start = final.call(row, way)
        if row.endswith(final.RIGHT):
            own = final.kept("settings")[row.removesuffix(final.RIGHT)]["ngspice" if way == "n1" else "ours"]
            text = final.finer(path, way, own["options"], own["part"])
        else:
            text = final.deck_of(path if way == "n1" else final.beside(path), final.SETTINGS["n1"][1] if way == "n1" else "")
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="look.") as folder:
            open(folder + "/deck.cir", "w").write(text if row == "layout_rw" else re.sub(r"(?m)^\.save .*$", ".save all", text))
            open(folder + "/.spiceinit", "w").write(start)
            done = subprocess.run(["taskset", "-c", cores, final.NG if way == "n1" else final.FINAL + "/bin/circuit-spice", *words[1:]], cwd=folder, capture_output=True, text=True, errors="replace",
                                  env={"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"})
            if done.returncode:
                sys.exit(f"{row} {name}: exit {done.returncode}: {(done.stdout + done.stderr)[-400:]}")
            shutil.move(f"{folder}/{'n.raw' if way == 'n1' else 'o.raw'}", f"{LOOK}/{row}.{name}.raw")
        print(row, name, flush=True)


def columns(row, name):
    """The time and every node's volts of a raw file, read without a copy."""
    import numpy
    data = open(f"{LOOK}/{row}.{name}.raw", "rb").read()
    at = data.index(b"Binary:\n")
    names = [line.split()[1].lower() for line in data[:at].decode().split("Variables:\n")[1].split("\n") if line.strip()]
    table = numpy.frombuffer(data, dtype="<f8", offset=at + 8).reshape(-1, len(names))
    return {n: table[:, k] for k, n in enumerate(names) if n == "time" or n.startswith("v(")}


def draw(row, most=12):
    import numpy
    ours, theirs = columns(row, "ours"), columns(row, "ngspice")
    names = [n for n in ours if n != "time" and n in theirs]
    if "time" not in ours:
        apart = sorted(((abs(ours[n][0] - theirs[n][0]), n) for n in names), reverse=True)
        print(f"{row}: {len(names)} nodes at rest, the most apart {apart[0][0]:.3g} V at {apart[0][1]}; ours from {min(ours[n][0] for n in names):.6g} to {max(ours[n][0] for n in names):.6g} V")
        return
    end = min(ours["time"][-1], theirs["time"][-1])
    even = numpy.linspace(0, end, 4001)
    supply = {"asap7": 0.7, "drawn": 1.8}.get(row[:5], 1.2)
    both = {n: [numpy.interp(even, side["time"], side[n]) for side in (ours, theirs)] for n in names}
    off = {n: numpy.abs(a - b) for n, (a, b) in both.items()}
    swing, mine = ({n: float(numpy.ptp(side[n])) for n in names} for side in (theirs, ours))
    moved, alone = [n for n in names if swing[n] > supply / 2], [n for n in names if mine[n] > supply / 2 >= swing[n]]

    def first(values):
        over = values > supply / 2
        k = int(numpy.argmax(over != over[0]))
        return None if over[k] == over[0] else even[k - 1] + (supply / 2 - values[k - 1]) / (values[k] - values[k - 1]) * even[1]
    crossed = {n: (first(both[n][0]), first(both[n][1])) for n in moved}
    late = {n: abs(a - b) for n, (a, b) in crossed.items() if a is not None and b is not None}
    lone = [n for n, (a, b) in crossed.items() if (a is None) != (b is None)]
    print(f"{row}: ours {len(ours['time'])} points, ngspice {len(theirs['time'])}, to {end:.4g} s; {len(names)} nodes in both, {len(moved)} swing by over half of {supply} V in ngspice, {len(alone)} in ours alone {alone[:5]}")
    print(f"  of all nodes {sum(v.max() > 0.01 for v in off.values())} are over 10 mV apart somewhere, {sum(v.max() > 0.1 * supply for v in off.values())} over a tenth of the supply; the median of the most {1e3 * numpy.median([v.max() for v in off.values()]):.4f} mV")
    print(f"  first crossing of half the supply: {len(late)} nodes, the most {1e12 * max(late.values(), default=0):.3f} ps apart, the median {1e12 * numpy.median(list(late.values()) or [0]):.4f} ps; {len(lone)} cross in one alone {lone[:5]}")
    worst = sorted(names, key=lambda n: -off[n].max())
    for n in worst[:8]:
        print(f"  {n:18} swing {swing[n]:.4f} V, ours {mine[n]:.4f}; apart {1e3 * off[n].max():9.3f} mV at {1e9 * even[off[n].argmax()]:.4f} ns, rms {1e3 * (off[n] ** 2).mean() ** 0.5:8.3f} mV")
    import matplotlib
    matplotlib.use("Agg")
    from matplotlib import pyplot
    truth, fine = final.kept("careful/" + row.removesuffix(final.RIGHT)), {}
    if truth.get("rows") and truth.get("agree") is not None:
        kept = list(zip(*truth["rows"]))
        fine = dict(zip(re.search(r"(?m)^ *wrdata \S+ (.*)$", open(ROWS[row][1]).read())[1].lower().split(), kept[1:])) | {"time": kept[0]}
    order = sorted(late, key=lambda n: crossed[n][1]) or sorted(names, key=lambda n: -swing[n])
    shown = list(dict.fromkeys(worst[:3] + [n for n in fine if n in late][:3] + [order[k * (len(order) - 1) // (most - 1)] for k in range(most)]))[:15]
    figure, axes = pyplot.subplots(-(-len(shown) // 3), 3, figsize=(19, 3.1 * -(-len(shown) // 3)), sharex=True, squeeze=False)
    for axis, n in zip(axes.flat, shown):
        axis.plot(1e9 * theirs["time"], theirs[n], color="0.6", lw=4, label="ngspice")
        axis.plot(1e9 * ours["time"], ours[n], color="red", lw=1.1, label="ours")
        if n in fine:
            axis.plot([1e9 * t for t in fine["time"]], fine[n], color="blue", lw=0.9, ls=":", label="careful")
        axis.set_title(f"{n}, at most {1e3 * off[n].max():.2f} mV apart", fontsize=9)
        axis.grid(alpha=0.3)
    axes.flat[0].legend(fontsize=8)
    figure.suptitle(f"{row}: volts over nanoseconds; first the three furthest apart, then nodes that switch, by the time they do")
    figure.tight_layout()
    figure.savefig(f"{LOOK}/{row}.png", dpi=62)


if __name__ == "__main__":
    for one in sys.argv[2:]:
        {"run": run, "draw": draw}[sys.argv[1]](one)
