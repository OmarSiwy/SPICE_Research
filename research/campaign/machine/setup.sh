#!/bin/bash
# What a run spends before its first step and what its pages cost: parse, build, then every region of the first run of a
# process (cold) and of its third (memory kept by the allocator), with the system's huge pages off and on where we may set
# them (a runner; never our own machine).
#   setup.sh [case...]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd); cd "$root/research/vs-ngspice"
D=${DRIVER:-out/bin/vs-driver}; F=/sys/kernel/mm/transparent_hugepage/enabled
[ $# -gt 0 ] || set -- op_chain_10k tran_chain_10k logic_1k logic_10k tran_post_2k op_chain_100k tran_chain_100k logic_100k
python3 - "$@" <<'P'
import sys; sys.path.insert(0, "."); import compare as c
c.CASES["op_chain_100k"] = lambda: c.chain(50000, False)
c.CASES["tran_chain_100k"] = lambda: c.with_analysis(c.chain(50000, True), ("tran", 10e-12, 0.1e-9))
c.CASES["logic_100k"] = lambda: c.with_analysis(c.logic(24, 1250), ("tran", 10e-12, 0.05e-9))
for name in sys.argv[1:]: open("/tmp/" + name, "w").write(c.CASES[name]().core_text())
P
modes=as_found; [ -n "${CI:-}" ] && modes="never always"
for r in 1 2 3; do for c in "$@"; do for m in $modes; do
  [ $m = as_found ] || echo $m | sudo tee $F > /dev/null
  python3 - "$D" "$c" "$m" "$r" <<'P'
import resource, subprocess, sys
driver, case, mode, turn = sys.argv[1:]
out = f"/tmp/set.{case}.{mode}"
done = subprocess.run(["taskset", "-c", "0", driver, "/tmp/" + case, out, "workers=1", "repeats=3"], capture_output=True, text=True)
use = resource.getrusage(resource.RUSAGE_CHILDREN)
if done.returncode: print("SETUP", case, mode, "failed", done.returncode, done.stderr[-300:]); sys.exit()
got = {}
for line in open(out):
    f = line.split()
    if f[0] in ("parse_ns", "build_ns", "run_ns", "steps", "status", "unknowns"): got[f[0]] = f[1:]
    if f[0] == "region" and int(f[4]) > 0: got.setdefault("regions", []).append(f"{f[1]}={int(f[4]) / 1e6:.2f}")
    if f[0] == "row": break
print("SETUP", turn, case, mode, "unknowns", got["unknowns"][0], got["status"][0], "parse", f"{int(got['parse_ns'][0]) / 1e6:.2f}", "build", f"{int(got['build_ns'][0]) / 1e6:.2f}",
      "runs", *[f"{int(v) / 1e6:.2f}" for v in got["run_ns"]], "| first run by region, ms:", *got.get("regions", []), "| steps", *got["steps"], "| minor faults", use.ru_minflt, "peak MB", use.ru_maxrss // 1024)
P
done; done; done
