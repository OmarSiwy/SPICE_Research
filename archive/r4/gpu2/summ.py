#!/usr/bin/env python3
"""Tables from the raw logs of lane gpu2 (run: python3 -I summ.py raw/a100_1.log ...)."""
import json, sys, statistics as st

def rows(path):
    for l in open(path):
        if l.startswith("{"):
            yield json.loads(l)

for path in sys.argv[1:]:
    print("=====", path)
    for d in rows(path):
        if "env" in d:
            e = d["env"]; print("ENV", e["gpu"], "| nproc", e["nproc"], "| mem", e["mem_gb"], "|", e["cpu"][:80])
        elif "calibrate" in d:
            print("CAL rep", d["calibrate"], "rc", d["rc"], "wall", d["wall"])
            for x in d["log"]:
                if "skipped" in x or "warning" in x or "error: m0" in x: continue
                print("   ", x[:300])
        elif "file" in d:
            print("FILE", d["file"]); print("\n".join("    " + t for t in d["text"]))
        elif "lu_bench" in d:
            for x in d["lines"]:
                if "bench" in x: print("LU", d["deck"], x[len("gpu-lu-bench: "):][:330])
        elif "deck" in d and "wall" in d and "stats" not in d:
            w = d["wall"]; f = lambda v: "%.3f [%.3f-%.3f] n=%d" % (st.median(v), min(v), max(v), len(v)) if v else "-"
            c = d.get("cuda_vs_cpu", {})
            cm = c.get("cmp", "")
            if cm == "differ": cm = "differ max %.1e (grid) %.1e (interp), %s points" % (c["max_abs_same_grid"], c["max_abs_interp"], c["points"])
            print("DECK %-24s cuda %-32s cpu %-32s x%s | %s | cuda-cuda %s cpu-cpu %s %s" % (d["deck"], f(w.get("cuda", [])), f(w.get("cpu", [])), d.get("cpu_over_cuda"), cm, d.get("cuda_vs_cuda"), d.get("cpu_vs_cpu"), d.get("fail") or ""))
        elif "stats" in d:
            for x in d["lines"]:
                if x.startswith("gpu-") or "newton:" in x or x.startswith("note"): print("   [%s %s] %s" % (d["stats"], d["wall"], x[:300]))
        elif "phases" in d:
            for x in d["lines"]:
                if ("rounds" in x and " 1 rounds" not in x) or ("direct tick" in x) or "off (" in x or "waves" in x or "setup" in x or "materialize" in x:
                    print("   [phases %s %s] %s" % (d["deck"], d["phases"], x[:260]))
        elif "end" in d or "skipped" in d or "cal_note" in d or "cal_note2" in d:
            print(d)
