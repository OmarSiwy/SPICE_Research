"""torn.py <vs-driver> <what>...   rule 9 of README.md for the torn solver N2: circuits drawn inside its condition, small and large, three ways: as the planner has it, without it (`linear=sparse_lu`, which also takes the fixed nodes out, as a program without N2 would), and pinned to it.
Its condition (`run/admission.zig`, `plan/registered.zig`): a session without a transient, a device, a net of resistors on a supply with 64 unknowns or more, and an exact factor of more than 6 multiply-adds an
entry, then of more than 2 g + 4 where one trial solve took g steps. <what> is shape:side:cell:analysis: a flat pair of meshes, a cube or a strip; its side; a cell of mos1 or bsim4;
op, or dc<points> of the supply. For each: how often the planner took N2; the instructions and cycles of a whole run over those
without N2, geometric means over what was drawn, and an iteration's; Newton's iterations, and how far the volts are from a careful run, each in the order planned, without, pinned."""
import os, re, resource, shutil, statistics, subprocess, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "audit", "ledger"))
from decks import supply_mesh as deck  # noqa: E402
PERF = shutil.which("perf"); TURNS = int(os.environ.get("TURNS", 5))
def bound(): resource.setrlimit(resource.RLIMIT_CPU, (900, 900)); resource.setrlimit(resource.RLIMIT_DATA, (12 << 30, 12 << 30))
def run(program, folder, *words, repeats=1):
    q = subprocess.run([PERF, "stat", "-x,", "-o", folder + "/s", "-e", "instructions:u,cycles:u", program, "a.txt", "o", "workers=1", f"repeats={repeats}", *words], cwd=folder, capture_output=True, preexec_fn=bound)
    text = open(folder + "/o").read() if os.path.exists(folder + "/o") else ""; os.path.exists(folder + "/o") and os.remove(folder + "/o")
    s = open(folder + "/s").read(); count = [int(m) for m in re.findall(r"(?m)^(\d+),,", s)]
    return count, text, q.returncode, q.stderr.decode()[-200:]
def volts(text): return [[float(v) for v in l.split()[1:]] for l in text.split("\n") if l.startswith("row")]
def far(a, b): return max((abs(x - y) for p, q in zip(a, b) for x, y in zip(p, q)), default=float("nan"))
def told(text):
    g = lambda what: (re.findall(rf"(?m)^{what} (.*)$", text) or ["?"])[0]; k = re.search(r"solves=(\d+) iterations=(\d+) fallbacks=(\d+)", text); l = re.search(r"(?m)^linear +(\w+)", text)
    return g("status"), int(g("unknowns")) if g("unknowns").isdigit() else 0, int(g("iterations")) if g("iterations").isdigit() else 0, l and l[1], [int(x) for x in k.groups()] if k else [0, 0, 0]
def mean(v): return statistics.geometric_mean(v) if v else float("nan")
if __name__ == "__main__":
    program = os.path.abspath(sys.argv[1]); seeds = int(os.environ.get("SEEDS", 1)); WAYS = {"planned": (), "without": ("linear=sparse_lu",), "pinned": ("linear=torn_krylov",)}
    for what in sys.argv[2:]:
        shape, side, cell, analysis, *rest = what.split(":"); whole, each, clock, off, steps, ends, took, unknowns = ({w: [] for w in WAYS} for _ in range(5)), None, None, None, None, [], 0, 0
        whole, each, clock, off, steps = whole; copy = []; count = 0
        for seed in range(seeds):
            with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
                open(d + "/a.txt", "w").write(deck(shape, int(side), cell, analysis, int(rest[0]) if rest else 1, seed))
                got = {w: run(program, d, *pins) for w, pins in WAYS.items()}; said = {w: told(g[1]) for w, g in got.items()}; unknowns = said["planned"][1]
                bad = [f"{w} {t[0]}{got[w][3][-40:] if t[0] == '?' else ''}" for w, t in said.items() if t[0] != "complete"]
                if bad: ends.append(", ".join(bad)); continue
                count += 1; took += said["planned"][3] == "torn_krylov"
                careful = run(program, d, "linear=sparse_lu", "accuracy.reltol=1e-9", "accuracy.vntol=1e-12", "accuracy.abstol=1e-15"); good = volts(careful[1]) if told(careful[1])[0] == "complete" else None
                for w in WAYS:
                    whole[w].append(got[w][0][0] / got["without"][0][0]); steps[w].append(said[w][2]); each[w].append(got[w][0][0] / said[w][2] / (got["without"][0][0] / said["without"][2]))
                    if good: off[w].append(far(volts(got[w][1]), good))
                for _ in range(TURNS):
                    c = {w: run(program, d, *pins)[0][1] for w, pins in WAYS.items()}; again = run(program, d, "linear=sparse_lu")[0][1]; copy.append(again / c["without"])
                    for w in WAYS: clock[w].append(c[w] / c["without"])
        line = f"{what:20} {unknowns:>6} unknowns, {count} of {seeds} answered by all, taken in {took}"
        if count:
            for w in ("planned", "pinned"): line += f" | {w} {mean(whole[w]):.3f} ({min(whole[w]):.2f} to {max(whole[w]):.2f}), an iteration {mean(each[w]):.3f}, cycles {mean(clock[w]):.3f}"
            line += f" | copy {mean(copy):.3f} | iterations " + ", ".join(f"{statistics.mean(steps[w]):.0f}" for w in WAYS) + " | off " + ", ".join(f"{max(off[w], default=float('nan')):.0e}" for w in WAYS)
        print(line + ("" if not ends else " | NO ANSWER: " + "; ".join(f"{ends.count(e)} {e}" for e in sorted(set(ends)))), flush=True)
