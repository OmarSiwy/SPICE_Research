"""counts.py <program> <label> [<program before>]: ten circuits with edges at 16 counts of steps, each period against its settled, careful transient.
The 68 are those that the program before period-faults (batch-161) had no period of."""
import collections
from judge import *
names = ["buck, BSIM4 switch", "buck, synchronous BSIM4", "boost, VDMOS", "boost, VDMOS, BSIM-like diode snubbed", "flyback, coupled coils", "charge pump, diodes", "class E", "sampling switch, 20 fF", "switched-capacitor resistor", "sample and hold, sine in"]
counts = (100, 128, 200, 250, 256, 300, 400, 500, 512, 600, 800, 1000, 1024, 1500, 2000, 2048)
program, label = sys.argv[1], sys.argv[2]
def one(job):
    n, s, p, l = job
    plots, said, code = run(p, C[n][0] + f".pss {C[n][1]} {s}", f"{l}/{re.sub(r'[^a-zA-Z0-9]+', '_', n)}_{s}")
    q = [q for q in plots if "Steady" in q[0]]
    if not q or "NOT COMPLETE" in said: return None
    return off(wave(q[0]), truth(n)[0])[0], ("t" if "steps half as long" in said or "not kept" in said else "?" if "could not be compared" in said else "")
lost = f"{M}/truth/lost.pickle"
if not os.path.exists(lost):
    jobs = [(n, s, os.environ["W"] + "/bin/batch-161/bin/circuit-spice", "b161") for n in names for s in counts]
    pickle.dump({(j[0], j[1]) for j, g in zip(jobs, many(jobs, one)) if g is None}, open(lost, "wb"))
lost = pickle.load(open(lost, "rb")); print("without a period before:", len(lost))
jobs = [(n, s, program, label) for n in names for s in counts]; got = dict(zip(jobs, many(jobs, one)))
total = collections.Counter()
for n in names:
    line, c = [], collections.Counter()
    for s in counts:
        g = got[n, s, program, label]; was = (n, s) in lost
        if g is None: line.append("-"); total["new" if was else "had", "none"] += 1; continue
        e, told = g; line.append(f"{e:.0e}{told}")
        for w in ("new" if was else "had",): total[w, "under 1%" if e < 1e-2 else "1 to 2%" if e < 2e-2 else "2 to 10%" if e < .1 else "over 10%", "told" if told else "silent"] += 1
    print(f"{n[:30]:30}", " ".join(line), flush=True)
for k in sorted(total, key=str): print(k, total[k])
