"""This topic's survivors pushed through FIDELITY's own region model (fidelity/amdahl.py), core fixes + W11, moved onto stock
ngspice at 16 threads with multicore/REPORT.md section 8's speedups. python3 -I effect.py"""
import contextlib, io, sys
src = open("/home/claude/work/fidelity/amdahl.py").read().replace("return sum(r[k] * f[k] / s[k] for k in r)", "return {k: r[k] * f[k] / s[k] for k in r}")
src = src.split('print("| Case')[0]
m = {}; exec(src, m)
OMP = dict(zip(m["CASES"], [1.19, 2.10, 2.84, 1.83, 2.29, 3.57, 1.53, 2.08, 1.71, 1.71, 0.75, 0.98, 1.06]))
# measured here, one core: us an iteration, factor + solve (logs_thin.txt), and iterations of the transient
THIN = {"tran_chain_100": (0.56, 589), "tran_chain_1k": (3.33, 589), "tran_chain_10k": (35.9, 589), "tran_post_200": (5.96, 476), "tran_post_2k": (87.0, 476)}
HELD = {"tran_chain_100": (.886, .711), "tran_chain_1k": (.886, .711), "tran_chain_10k": (.886, .711), "tran_post_200": (.848, .620), "tran_post_2k": (.861, .632), "dc_sweep_64": (.903, .724), "dc_sweep_1024": (.811, .522)}
def show(par, mesh_iter, mesh_par):
    print(f"thin kernel on {par}x at >= 5,000 unknowns; mesh {mesh_iter} iterations, tree {mesh_par}x")
    print("| case | plan + W11: ms; ratio vs OMP 16t | + thin lanes, AC lanes, mesh as measured | + fast symbolic | + held confirm (evaluate) |"); print("|---|---|---|---|---|")
    for c in m["CASES"]:
        r, ng, _ = m["load"](c); t = m["plan"](c, r, True); n = m["transistors"](c); o = ng / OMP[c]
        out = [sum(t.values())]
        if c in THIN:
            us, it = THIN[c]; t["factor"] = 0.0; t["solve"] = us * it / 1e3 / (par if n >= 2000 else 1)
            if c == "tran_chain_10k": t["solve"] += 5.0   # P4's wave solves of the operating point, op_chain_10k's own
        if c == "ac_amp_100": t["factor"], t["solve"], t["assemble"] = 0.83 / 8, 0.0, 0.0
        if c == "ac_cs_1001": t["factor"], t["solve"] = 0.009, 0.0
        if c == "op_mesh_1k":
            k = mesh_iter / 26
            for q in ("evaluate", "assemble", "converge", "solve"): t[q] *= k
            t["factor"] = 1.72 * mesh_iter / mesh_par
        out.append(sum(t.values()))
        t["symbolic"] *= 0.1 / 0.33; out.append(sum(t.values()))
        if c in HELD:
            e, f = HELD[c]; t["evaluate"] *= e; t["factor"] *= f
            if c in THIN: t["solve"] *= .25 + .75 * f
        out.append(sum(t.values()))
        print(f"| {c} | " + " | ".join(f"{x:.2f}; {o / x:.1f}" for x in out) + " |")
        if "-v" in sys.argv: print("   ", {k: round(v, 3) for k, v in sorted(t.items(), key=lambda z: -z[1]) if v > .01 * out[-1]})
show(5, 26, 6); show(1, 44, 3)
