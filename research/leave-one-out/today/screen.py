"""Which counts tell where the budget pays: every circuit that replays by default, one LEAVE against another, on one worker.

    python3 -I screen.py <folder of the program> <LEAVE> <LEAVE>   the driver has to say `evaluated <count>`
"""
import concurrent.futures, glob, os, re, subprocess, sys, tempfile
P = "/home/omare/Documents/Projects/Ongoing/spice-work"
T, ONE, OTHER = sys.argv[1] + "/bin/vs-driver", sys.argv[2], sys.argv[3]
PERF = "/nix/store/vc6vmrbd28j9hwq4gqr6f9dbz9nyv0w5-perf-linux-7.3.9/bin/perf"
root = P + "/claude/work/cc-trial-budget-guess"
held = {r.split("\t")[0] for r in open(root + "/research/coverage/circuits.tsv") if r.split("\t")[2] == "holdout"}
decks = [d for d in sorted(glob.glob(P + "/coverage/decks/*.tran.txt")) + sorted(glob.glob(P + "/claude/work/decks/*.txt")) + sorted(glob.glob(P + "/unlike/*.txt")) if os.path.basename(d).split(".")[0] not in held and "layout" not in d]

def one(deck, leave):
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="tbg.") as f:
        try:
            subprocess.run([PERF, "stat", "-x,", "-o", f + "/s", "-e", "instructions:u", T, deck, f + "/o", "workers=1", "repeats=1"], env={"LEAVE": leave, "HOME": f, "PATH": "/usr/bin"}, capture_output=True, timeout=200)
        except subprocess.TimeoutExpired:
            return None
        if not os.path.exists(f + "/o"):
            return None
        t = open(f + "/o").read()
        if "status complete" not in t or not re.search(r"(?m)^bypass +budget", t):
            return None
        return int(next(l for l in open(f + "/s") if "instructions" in l).split(",")[0]), int(re.search(r"evaluated (\d+)", t)[1]), *map(int, re.search(r"steps accepted (\d+) rejected (\d+) iterations (\d+)", t).groups())

def both(deck):
    a = one(deck, ONE)
    return deck, a, a and one(deck, OTHER)

with concurrent.futures.ThreadPoolExecutor(6) as pool:
    rows = [(b[0] / a[0], os.path.basename(d)[:-4], a, b) for d, a, b in pool.map(both, decks) if a and b]
print(len(decks), "decks,", len(rows), "replay")
for r, n, a, b in sorted(rows):
    print(f"{r:.4f} {n:28} {a[0]/1e9:8.2f} G  iterations a step {a[4]/(a[2]+a[3]):.2f}  evaluated {a[1]/a[4]:9.0f} an iteration, {b[1]/b[4]:9.0f} other")
