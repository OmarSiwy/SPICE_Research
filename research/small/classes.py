"""Where the instructions of a small run go, an iteration: the models, the assembly, factor and solve, the time loop, set-up; from samples of the driver over many repeats.

    python3 -B classes.py <out.tsv> [name]...    (perf on the path; DRIVER, OURS; EVENT, by itself instructions:u)"""
import collections, os, re, subprocess, sys, tempfile
sys.argv, asked = sys.argv[:1], sys.argv[1:]
import race  # noqa: E402
from race import final

EVENT = os.environ.get("EVENT", "instructions:u")
DRIVER = os.environ.get("DRIVER", final.FINAL + "/bin/vs-driver")
known = race.record()
names = asked[1:] or sorted((n for n in known if known[n][1] / known[n][0] < 3 or known[n][1] < race.SMALL), key=lambda n: known[n][1])


def sort_of(symbol, source):
    if re.match(r"vera_|diode\.|vdmos\.|contract\.gm|arm_|kernel_|.*\.Kernel\(.*\.(transient|limit|static)", symbol) or source in ("arm_exp.zig", "arm_log.zig", "arm_pow.zig", "log1p.zig", "atan.zig", "straight.zig", "vdmos.zig", "diode.zig"):
        return "model"
    if source in ("replay.zig", "dense_lu.zig", "exact.zig", "direct.zig") or symbol.startswith("linear.") and "symbolic" not in symbol and "minimum" not in symbol:
        return "factor"
    if re.match(r"pull\.|gather\.|library\.|root\.linearize|root\.limited|step_charges|charge_flux_mna|staged|mna\.|kernel\.Kernel|moved", symbol) or source in ("pull.zig", "library.zig", "moved.zig", "step_charges.zig", "reduce.zig", "element.zig", "elements.zig", "stage.zig", "gather.zig"):
        return "assembly"
    if re.match(r"tran\.|integrate\.|nonlinear\.|dc\.|ac\.|noise\.|waveform|run\.copy|root\.Batch|breakpoints|foretold|pool\.", symbol):
        return "loop"
    return "other"


with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="small.") as folder, open(asked[0], "w") as out:
    print("name", "unknowns", "iterations", "steps", "instructions, command", "a repeat of the driver", "model", "assembly", "factor", "loop", "other", sep="\t", file=out)
    for name in names:
        deck = final.deck_path(name).removesuffix(".cir") + ".txt"
        if not os.path.exists(deck):
            continue
        open(folder + "/o.cir", "w").write(final.deck_of(final.deck_path(name)))
        def count(*words):
            said = subprocess.run(["perf", "stat", "-x,", "-e", EVENT, *words], cwd=folder, capture_output=True, text=True, env=os.environ | {"XDG_DATA_HOME": folder}).stderr
            found = re.search(r"(?m)^(\d+),,\w+", said)
            return int(found[1]) if found else 0
        whole = count(race.OURS, "o.cir", "out=o.raw", "format=raw", "threads=1")
        words = [DRIVER, deck, "o.txt", "workers=1"]
        one = count(*words, "repeats=1")
        if not one:
            print(name, "no driver", file=out); continue
        repeats = max(2, min(64, int(1.5e9 / one)))
        many = count(*words, f"repeats={repeats}")
        each = (many - one) / (repeats - 1)
        subprocess.run(["perf", "record", "-q", "-e", EVENT, "-c", str(max(100_003, int(many / 5000) | 1)), "-o", "p.data", *words, f"repeats={repeats}"], cwd=folder, capture_output=True)
        shown = subprocess.run(["perf", "report", "-i", "p.data", "--stdio", "--no-children", "-F", "sample,symbol,srcfile", "-g", "none"], cwd=folder, capture_output=True, text=True).stdout
        sums = collections.Counter()
        for line in shown.split("\n"):
            m = re.match(r"\s*(\d+)\s+\[.\] (.*?)\s{2,}(\S+)?", line + "  ")
            if m:
                sums[sort_of(m[2], m[3] or "")] += int(m[1])
        total = sum(sums.values()) or 1
        text = open(folder + "/o.txt").read()
        get = lambda pattern: int((re.search(pattern, text) or [0, 0])[1])
        print(name, get(r"(?m)^unknowns (\d+)"), get(r"iterations (\d+)"), get(r"steps accepted (\d+)"), whole, f"{each:.0f}", *(f"{each * sums[k] / total:.0f}" for k in ("model", "assembly", "factor", "loop", "other")), sep="\t", file=out, flush=True)
