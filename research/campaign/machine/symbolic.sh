#!/bin/bash
# Where the symbolic step's time goes, and every region's share, with the driver split.patch makes:
#   symbolic.sh <case>...       SYMBOLIC lines: ms of the circuit's pattern and pull maps; matching; ordering; the factor's
#                               structure; and what comes after (nested dissection's trial and the rest)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd); cd "$root/research/vs-ngspice"
python3 - "$@" <<'P'
import subprocess, sys; sys.path.insert(0, "."); import compare as c
c.CASES["tran_chain_100k"] = lambda: c.with_analysis(c.chain(50000, True), ("tran", 10e-12, 0.1e-9))
for name in sys.argv[1:]:
    open("/tmp/" + name, "w").write(c.CASES[name]().core_text())
    done = subprocess.run(["taskset", "-c", "0", "out/bin/vs-driver", "/tmp/" + name, "/tmp/a", "workers=1", "repeats=2", "lane_width=w8"], capture_output=True, text=True)
    if done.returncode: print("SYMBOLIC", name, "failed", done.stderr[-300:]); continue
    line = [l for l in done.stderr.splitlines() if l.startswith("split")][-1].replace("{", "").replace("}", "").replace(",", "").split()
    whole, v = float(line[1]), [float(x) for x in line[2:]]
    out, regions = {}, {}
    for l in open("/tmp/a"):
        f = l.split()
        if f[0] == "row": break
        if f[0] == "run_ns": out["run"] = float(f[2]) / 1e6
        if f[0] == "region": regions[f[1]] = float(f[4]) / 1e6
    ms = out["run"] / whole
    print(f"SYMBOLIC {name}: run {out['run']:.0f} ms; pattern and maps {(v[11] - v[12] - v[13] - v[14]) * ms:.1f}, matching {v[12] * ms:.1f}, ordering {v[13] * ms:.1f}, structure {v[14] * ms:.1f}, after {(v[15] - v[11]) * ms:.1f}")
    total = sum(regions.values()); print("  shares, first run:", " ".join(f"{k} {t / total:.1%}" for k, t in sorted(regions.items(), key=lambda q: -q[1]) if t > .003 * total))
P
