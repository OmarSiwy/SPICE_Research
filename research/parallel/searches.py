"""Two builds of the optimizer on the sizing problems of `problems.py`, and on problems drawn beside them.

    python3 searches.py <circuit-spice of before> <circuit-spice> [drawn problems (200)] [threads (1)]

Each problem is one deck with `sweep optimize=`: a two-stage op-amp with 5 and with 12 sizes and a folded cascode with 22, their goals and guesses as in
`problems.py` or drawn: goals by up to a factor of two, guesses anywhere in the ranges; four of ten have 12 sizes and one has 22, for those with 5 end where they end by any way. Printed per named
problem: the score at its end, the runs' user seconds and the wall. Of the drawn ones: how often the second ends lower, the same to a millionth, or higher,
by how much, and the seconds of all: where slopes differ in their last digits a hard problem ends elsewhere, so it is the many that tell, not one. The score is the program's own, of a whole run at the values found.
WORK names the folder for the decks; SIDE how many problems go at once (the times are then rough).
"""
import concurrent.futures, os, pathlib, random, re, resource, subprocess, sys, tempfile, time
from problems import ALL, CARDS

BEFORE, NOW = sys.argv[1:3]
DRAWN, THREADS = (int(sys.argv[k]) if len(sys.argv) > k else d for k, d in ((3, 200), (4, 1)))
WORK = pathlib.Path(os.environ.get("WORK") or tempfile.mkdtemp(prefix="searches-"))
WORK.mkdir(parents=True, exist_ok=True)
SIDE = int(os.environ.get("SIDE", "6"))
MEASURE = {"gain": ".meas ac gain find vdb(out) at=10", "fu": ".meas ac fu when vdb(out)=0 fall=1", "pm": ".meas ac pm find vp(out) when vdb(out)=0 fall=1",
           "nin": ".meas noise nin find inoise_spectrum at=10k", "isup": ".meas dc isup max par('-i(vdd)')"}


def deck(problem, seed):
    r = random.Random(seed)
    lines = [f"{problem.name} {seed}", ".param dn=0 dp=0 kn=1 kp=1 vsup=1.8"]
    for name, (guess, least, most) in problem.sizes.items():
        at = guess if seed is None else least * (most / least) ** r.random()
        lines.append(f".param {name}=opt1({at:.6g}, {least:.6g}, {most:.6g})")
    goals = []
    for name, side, goal, weight in problem.goals:
        goal = 1.064651 if name == "pm" else goal  # radians
        if seed is not None and name != "pm":
            goal *= 1 + 0.1 * r.uniform(-1, 1) if name == "gain" else 2 ** r.uniform(-1, 1)
        goals.append(f"{MEASURE[name]} goal {side} {goal:.6g} weight={weight}")
    return "\n".join(lines) + "\n" + CARDS + problem.body + "\n".join([
        ".model how opt itropt=100 relin=1e-5 relout=1e-6", ".ac dec 20 10 1g sweep optimize=opt1 results=gain,fu,pm,nin,isup model=how",
        ".noise v(out) vin lin 1 10k 10k", ".dc vdd 1.8 1.8 1", *goals, ".end", ""])


def run(program, path):
    with tempfile.TemporaryDirectory(dir=WORK) as folder:
        before, start = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime, time.perf_counter()
        done = subprocess.run([program, path, f"threads={THREADS}", "out=o"], cwd=folder, capture_output=True, text=True, timeout=600)
        wall = time.perf_counter() - start
    found = re.search(r"(?m)^score +=\s+(\S+)", done.stdout)
    return float(found[1]) if found else float("nan"), resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - before, wall


def both(name, seed):
    path = WORK / f"{name}_{seed}.cir"
    path.write_text(deck(ALL[name], seed))
    return name, seed, run(BEFORE, path), run(NOW, path)


print(f"{'problem':10} {'score before':>13} {'now':>13} {'user s':>8} {'now':>7} {'ratio':>6} {'wall s':>7} {'now':>7} {'ratio':>6}", flush=True)
for name in ("miller5", "miller12", "folded22"):
    path = WORK / f"{name}_None.cir"
    path.write_text(deck(ALL[name], None))
    a, b = ([run(p, path) for _ in range(3)] for p in (BEFORE, NOW))
    au, bu, aw, bw = (min(x[i] for x in rows) for i in (1, 2) for rows in (a, b))
    print(f"{name:10} {a[0][0]:13.7g} {b[0][0]:13.7g} {au:8.3f} {bu:7.3f} {bu / au:6.3f} {aw:7.3f} {bw:7.3f} {bw / aw:6.3f}", flush=True)
drawn = [("folded22" if k % 10 == 9 else "miller12" if k % 2 == 1 else "miller5", k) for k in range(DRAWN)]
start = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
ends, lost, seconds = {name: [] for name in ALL}, 0, [0.0, 0.0]
with concurrent.futures.ThreadPoolExecutor(SIDE) as pool:
    for name, seed, (x, a, _), (y, b, _) in pool.map(lambda one: both(*one), drawn):
        if x != x or y != y:
            lost += (x == x) != (y == y)
            if (x == x) != (y == y): print("only one has an answer:", name, seed, x, y)
            continue
        ends[name].append((x, y))
for name, pairs in ends.items():
    if not pairs: continue
    moved = sorted((y - x) / max(x, 1e-3) for x, y in pairs if abs(y - x) > 1e-6 * max(1, x))
    say = f"; of the others in the middle {moved[len(moved) // 2]:+.1%}, from {moved[0]:+.1%} to {moved[-1]:+.1%}; {[f'{y / max(x, 1e-9):.3f}' for x, y in pairs if abs(y - x) > 1e-6 * max(1, x)]}" if moved else ""
    print(f"{name}: {len(pairs)} drawn, {len(pairs) - len(moved)} end the same, {sum(m < 0 for m in moved)} lower, {sum(m > 0 for m in moved)} higher; the mean score {sum(x for x, _ in pairs) / len(pairs):.6g} and {sum(y for _, y in pairs) / len(pairs):.6g}{say}")
print(f"{lost} with an answer in one alone")
