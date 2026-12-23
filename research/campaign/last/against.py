#!/usr/bin/env python3
"""Two drivers in turn on each case (setup.sh against): the median of 7 processes' second runs, ms, and whether the answers are the same."""
import statistics, subprocess, sys
sys.path.insert(0, ".")
import compare as c

short = lambda d: c.with_analysis(d, ("tran", 10e-12, 0.1e-9))
c.CASES["op_chain_100k"] = lambda: c.chain(50000, False)
c.CASES["tran_chain_100k"] = lambda: short(c.chain(50000, True))


def behind(stages):
    """A chain whose supply comes through a resistor of 0.1 ohm: no ideal source holds the rail, so it stays in the matrix."""
    d = c.Description()
    d.vdc("vdd", "source", "0", c.SUPPLY)
    d.r("source", "vdd", .1)
    d.vpulse("vin", "in", "0", *c.PULSE)
    drive = "in"
    for stage in range(stages):
        d.inverter(drive, f"o{stage}")
        drive = f"o{stage}"
    d.watch = ["o0", f"o{stages // 2}", f"o{stages - 1}"]
    return d


for name, stages in (("rail_1k", 500), ("rail_10k", 5000), ("rail_100k", 50000)):
    c.CASES[name] = lambda stages=stages: short(behind(stages))
for name in sys.argv[3:]:
    open("/tmp/" + name, "w").write(c.CASES[name]().core_text())
    took, answers, region = [[], []], ["", ""], [[], []]
    for _ in range(7):
        for k, driver in enumerate(sys.argv[1:3]):
            done = subprocess.run(["taskset", "-c", "0", driver, "/tmp/" + name, f"/tmp/answers{k}", "workers=1", "repeats=2"], capture_output=True, text=True)
            if done.returncode: print("AGAINST", name, "failed", done.stderr[-200:]); sys.exit(1)
            text = open(f"/tmp/answers{k}").read()
            answers[k] = "\n".join(l for l in text.splitlines() if l.startswith("row"))
            for line in text.splitlines():
                f = line.split()
                if f[0] == "run_ns": took[k].append(float(f[2]) / 1e6)
                if f[0] == "region" and f[1] == "symbolic": region[k].append(float(f[4]) / 1e6)
    old, new = map(statistics.median, took)
    r = [statistics.median(v) if v else 0 for v in region]
    print(f"AGAINST {name}: run {old:.2f} -> {new:.2f} ms, {old / new:.3f}x; symbolic of the first run {r[0]:.2f} -> {r[1]:.2f} ms; answers {'the same' if answers[0] == answers[1] and answers[0] else 'DIFFER or empty'}; spread {min(took[0]):.2f}..{max(took[0]):.2f}, {min(took[1]):.2f}..{max(took[1]):.2f}", flush=True)
