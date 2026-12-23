"""Amdahl estimates for the 3x plan: the measured 1-worker region split of
each vs-ngspice case (research/vs-ngspice/logs/<case>.json, `profile`),
scaled to the case's median 1-worker time, times per-fix factors, over a
16-core AVX-512 host. Factors are stated per fix with their basis in FIDELITY.md."""
import json, sys
LOGS = "/home/claude/work/circuit-core/research/vs-ngspice/logs/"
CASES = ["op_chain_100", "op_chain_1k", "op_chain_10k", "tran_chain_100", "tran_chain_1k",
         "tran_chain_10k", "tran_post_200", "tran_post_2k", "dc_sweep_64", "dc_sweep_1024",
         "ac_cs_1001", "ac_amp_100", "op_mesh_1k"]

def load(case):
    d = json.load(open(LOGS + case + ".json"))
    p = d["profile"]
    regions = {k: v[2] / 1e6 for k, v in p["regions"].items()}
    run_ms = p["run_s"] * 1e3
    regions["other"] = max(0.0, run_ms - sum(regions.values()))
    scale = d["core_1"]["run_s"]["median"] * 1e3 / run_ms
    return {k: v * scale for k, v in regions.items()}, d["ngspice"]["analysis_s"]["median"] * 1e3, d["core_1"]["run_s"]["median"] * 1e3

def transistors(case):
    return {"100": 100, "1k": 1000, "10k": 10000, "200": 200, "2k": 2000, "64": 100, "1024": 100, "1001": 1}[case.split("_")[-1]]

def plan(case, r, vera):
    n = transistors(case)
    f = {k: 1.0 for k in r}   # work factor (fewer operations)
    s = {k: 1.0 for k in r}   # parallel speed-up on 16 cores
    eval_par = 10.0 if n <= 200 else 14.0
    # Fixes of the parity builder (W0): one evaluation fewer per accepted step,
    # warm sweeps, Newton parity on the mesh, the symbolic step.
    if case.startswith("tran_chain"):
        f["evaluate"] = (589 + 9) / 831; f["assemble"] = 0.85
    if case.startswith("tran_post"):
        f["evaluate"] = (476 + 9) / 718; f["assemble"] = 0.85
    if case == "dc_sweep_64":
        w = (9.0 + 3 * 3.9) / 4 / 9.0   # 16 segments of 4 points, the first cold
        for k in ("evaluate", "assemble", "solve", "converge"): f[k] = w
    if case == "dc_sweep_1024":
        for k in ("evaluate", "assemble", "solve", "converge"): f[k] = 2.3 / 9.1 + 1 / 64
    if case == "op_mesh_1k":
        for k in ("evaluate", "assemble", "factor", "solve", "converge"): f[k] = 26 / 50
    f["symbolic"] = 0.33
    # W1 VerA (owner): batched sorted evaluation and one divide per div.
    if vera: f["evaluate"] *= 0.45
    # W2 pool and chunks: evaluate across 16 cores; P4's wave pass is sequential.
    if case.startswith("op_chain"):
        f["evaluate"] *= 951 / 1546   # W7: a wave's instances in one call (the ladder's rate)
        s["evaluate"] = 9 / (5 + 4 / eval_par)
    elif case.startswith("ac_"):
        s["evaluate"] = 1.0
    elif case.startswith("dc_"):
        s["evaluate"] = 14.0   # points in 16 warm segments
        s["other"] = 4.0
    else:
        s["evaluate"] = eval_par
    # Assembly fused per worker / slot pass across cores (memory bound).
    s["assemble"] = 3.0 if n <= 200 and not case.startswith("dc") else 8.0
    if case.startswith("ac_"): s["assemble"] = 4.0
    # W5 converge: the limit kernel reports moved lanes; no per-entry walk.
    f["converge"] *= 0.1
    # W6 per-step vector passes on the pool where unknowns are many.
    for k in ("step_control", "commit_snapshot", "output"):
        s[k] = 4.0 if n >= 1000 else 1.0
    # W3/W4 the factor: supernodal BLAS-3 + METIS-quality ND + tree parallel (thick),
    # flat tape + subtree parallel (thin), lanes across cores (sweeps, AC).
    if case == "op_mesh_1k":
        f["factor"] *= 0.7 * 0.2 / 1.16; s["factor"] = 3.0; s["solve"] = 2.0
    elif case.startswith(("dc_", "ac_")):
        s["factor"] = 8.0; s["solve"] = 8.0
        if case == "ac_amp_100": f["factor"] = 1 / 2.9; f["solve"] = 0.5   # the complex kernel at KLU's rate
    else:
        f["factor"] *= 0.5; f["solve"] *= 0.7
        s["factor"] = s["solve"] = 2.0 if n >= 2000 else 1.0
    if case.startswith("dc_"): s["schedule"] = 8.0
    if case == "ac_cs_1001":
        for k in ("schedule", "symbolic", "output", "evaluate", "assemble"): f[k] *= 0.5
    return sum(r[k] * f[k] / s[k] for k in r)

print("| Case | ngspice ms | core 1w ms | ratio now | 16 cores, core fixes | ratio | + VerA | ratio |")
print("|---|---|---|---|---|---|---|---|")
for c in CASES:
    r, ng, core = load(c)
    a = plan(c, r, False); b = plan(c, r, True)
    print(f"| `{c}` | {ng:,.1f} | {core:,.1f} | {ng/core:.2f} | {a:,.2f} | {ng/a:.1f} | {b:,.2f} | {ng/b:.1f} |")
if "-v" in sys.argv:
    for c in CASES:
        r, ng, core = load(c)
        print(c, {k: round(v, 2) for k, v in sorted(r.items(), key=lambda x: -x[1]) if v > 0.005 * core})
