"""What a step of a small circuit pays for what: samples of the driver, each unrolled to the inlined functions it stands in, sorted by purpose, one or two builds side by side.

    python3 -B passes.py <driver> [other driver] [name]...    (perf and llvm-symbolizer on the path; the names from logs/classes.tsv, transients up to 31 unknowns)

classes.py sorts by the function a sample lies in; there a pass that the compiler put into another counts as the other's. Four periods, for a run of one length a step beats with a single one."""
import collections, json, os, re, statistics, subprocess, sys, tempfile
builds = [os.path.abspath(w) for w in sys.argv[1:] if os.path.isfile(w)]
asked = [w for w in sys.argv[1:] if not os.path.isfile(w)]
sys.argv = sys.argv[:1]
from race import final  # noqa: E402

KINDS = [(k, re.compile(r)) for k, r in (
    ("models", r"^vera_|^diode\.|^mos2\.|^vdmos\.|^jfet\.|^gummel|contract\.|^kernel\.Kernel|^library\.|^evaluate\."),
    ("gather, shares", r"^gather\.|root\.linearize|^run\.(linearize|shareOf|copy|accept)|limitedLanes|root\.accept|moved\."),
    ("pull", r"^pull\.|charge_flux_mna\.(pull|assemble)|grouping"), ("factor, solve", r"^linear\."),
    ("sources", r"stampSources|waveform\.|stampCompanion|^sin$|rem_pio2|breakpoints|lines\."), ("devices' charges", r"step_charges|moved_charges"),
    ("history and rates", r"companion\.|past\.Past\.rate"), ("bounds of a step", r"policy\."), ("Newton's test", r"newton\."), ("prediction, past", r"past\.Past|published"),
    ("clock", r"clock\."), ("point kept", r"record|Waveform"), ("rest of attempt", r"tran\.Batch"), ("copies, clears", r"^mem(cpy|set|move)$|^mem\.|compiler_rt"), ("pool", r"pool\."), ("set-up, writing", r""))]
PASSES = [k for k, _ in KINDS[4:15]]
BODY = {"alone", "sideBySide", "eight", "settle", "take", "put", "signed", "plusZero", "listedAt"}  # of the pull: what the circuit has, not the call


def chains(driver, addresses):
    said = subprocess.run(["llvm-symbolizer", "--obj=" + driver, "--inlines", "--output-style=JSON"], input="\n".join("0x" + a for a in addresses) + "\n", capture_output=True, text=True).stdout
    found = {}
    for line in said.splitlines():
        for one in (lambda j: j if isinstance(j, list) else [j])(json.loads(line)):
            found[int(one["Address"], 16)] = [re.sub(r"__(func|struct|anon|enum)_\d+", "", s["FunctionName"]) for s in one.get("Symbol", [])]
    return found


def measured(driver, name):
    """Instructions an iteration by purpose, those of the pull's bodies, iterations a step."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        words = [driver, final.deck_path(name).removesuffix(".cir") + ".txt", folder + "/o", "workers=1"]
        count = lambda r: int(re.search(r"(?m)^(\d+),,instr", subprocess.run(["perf", "stat", "-x,", "-e", "instructions:u", *words, f"repeats={r}"], capture_output=True, text=True).stderr)[1])
        one = count(1); repeats = max(3, min(64, int(1.5e9 / one))); each = (count(repeats) - one) / (repeats - 1)
        text = open(folder + "/o").read(); iterations, steps = (int(re.search(p, text)[1]) for p in (r"iterations (\d+)", r"steps accepted (\d+)"))
        samples = collections.Counter()
        for period in (40009, 50021, 61027, 70001):
            subprocess.run(["perf", "record", "-q", "-e", "instructions:u", "-c", str(period), "-o", folder + "/p", *words, f"repeats={repeats}"], capture_output=True)
            samples.update(subprocess.run(["perf", "script", "-i", folder + "/p", "-F", "ip"], capture_output=True, text=True).stdout.split())
    frames, total, sums, body = chains(driver, samples), sum(samples.values()), collections.Counter(), 0
    for address, times in samples.items():
        chain = frames.get(int(address, 16)) or ["?"]
        kind = next(k for k, r in KINDS if any(r.search(f) for f in chain))
        sums[kind] += times * each / total / iterations
        body += times * each / total / iterations * (kind == "pull" and any(f.split(".")[-1] in BODY for f in chain))
    return sums, body, iterations / max(steps, 1)


names = asked or [f[0] for f in (line.split("\t") for line in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "logs/classes.tsv"))) if f[0].endswith((".tran", ".down")) and int(f[1]) <= 31]
kept = []
for name in names:
    kept.append([measured(b, name) for b in builds])
    print(name.ljust(26), *(f"passes {sum(s[k] for k in PASSES):6.0f}  whole {sum(s.values()):7.0f}  pull {s['pull']:6.0f}, a call's own {(s['pull'] - body) * per / (per + 1):5.0f}  " for s, body, per in kept[-1]), flush=True)
print("medians an iteration:")
for k, _ in KINDS:
    print(k.ljust(26), *(f"{statistics.median(row[b][0][k] for row in kept):7.0f}" for b in range(len(builds))))
print("a step's passes".ljust(26), *(f"{statistics.median(sum(row[b][0][k] for k in PASSES) for row in kept):7.0f}" for b in range(len(builds))))
