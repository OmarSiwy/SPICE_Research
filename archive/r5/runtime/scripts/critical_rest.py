"""The other eight cases, and the simple 'phased' SPMD design for the transients (three barriers an iteration, the
factor and solve on one worker). Prints the owner's table. Run critical_path.py first."""
import sys, os, json; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from critical_path import *
ceil = lambda a, b: -(-a // b)
def line(c, plan, how, ser, T, target): 
    print(f"| `{c}` | {plan} | {how} | {ser/1e3:,.2f} | " + " | ".join(f"{T[s]/1e3:,.2f} ({target/T[s]:.1f})" for s in SYNC) + " |", flush=True)
    return {"case": c, "plan": plan, "how": how, "serial_ms": ser/1e3, "ms": {s: T[s]/1e3 for s in SYNC}, "ratio": {s: target/T[s] for s in SYNC}, "ng16_ms": target/1e3}
rows = []
print("| Case | plan | how | 1 core ms | s=0: ms (ratio to ngspice at 16 threads) | 0.5 | 1 | 2 | 5 |\n|---|---|---|---|---|---|---|---|---|")
# operating points of chains: P4's waves are serial; the rest splits
for c, n in (("op_chain_100", 100), ("op_chain_1k", 1000), ("op_chain_10k", 10000)):
    r = reg(c); d = rec(c)["probe"]["1"]; un = d["run_s"]*1e6 - sum(v[2] for v in r.values())
    fixed = r["symbolic"][2]*.33 + r["schedule"][2] + r["plan"][2] + un; par = r["output"][2] + r["assemble"][2] + r["stamp_linear"][2] + r["factor"][2] + 0.1*r["converge"][2]
    for vera in (False, True):
        ev = 1.56*.62*(.45 if vera else 1); T = {}
        ser = fixed + par + r["solve"][2] + 9*n*ev
        for s in SYNC: a, b = op_part(n, s, vera); T[s] = fixed + min(par, par/P + 2*s) + a + b
        rows.append(line(c, "core+W11" if vera else "core", "waves in series, 2 devices a wave", ser, T, ng(c)))
        # carry-select: k segments, each solved for both rail values of its input, then picked; final Newton unchanged
        for k in (8,):
            T = {}
            for s in SYNC: a, b = op_part(n, s, vera); T[s] = fixed + min(par, par/P + 2*s) + 5*(n/2)/k*(2*ev + .35) + 2*s + b
            rows.append(line(c, "core+W11" if vera else "core", "8 segments, both input rails tried (idea R7)", ser, T, ng(c)))
# sweeps: segments as cc-parity's driver solves them, measured alone (sweepsegs.py; this host runs these cases at r2's speed)
SEG = {"dc_sweep_64": [2.27, 2.62, 2.3, 2.25, 2.11, 2.14, 2.16, 12.83, 2.47, 2.22, 2.16, 2.16, 2.26, 2.07, 2.07, 2.11], "dc_sweep_1024": [8.0]*15 + [20.0] + [8.1]*16}
TWO = [19.02, 8.8]
def pack(L):
    w = [0.0]*P
    for x in sorted(L, reverse=True): w[w.index(min(w))] += x
    return max(w)*1e3
for c in SEG:
    r = reg(c); fixed = r["symbolic"][2]*.33 + r["plan"][2] + r["output"][2] + 60
    typical = sorted(SEG[c])[-2]
    for vera in (False, True):
        f = .15 + .85*.45 if vera else 1
        for how, L in (("as cc-parity cuts it", TWO if c == "dc_sweep_64" else SEG[c]),) + ((("16 segments of 4", SEG[c]),) if c == "dc_sweep_64" else ()) + ((f"{len(SEG[c])} segments, a failed warm point falls to P4", [min(x, typical) for x in SEG[c]]),):
            rows.append(line(c, "core+W11" if vera else "core", how, fixed + sum(L)*1e3*f, {s: fixed + pack(L)*f + 2*s for s in SYNC}, ng(c)))
# AC
r = reg("ac_cs_1001"); par = sum(r[k][2] for k in ("assemble", "factor", "solve", "output")); tot = rec("ac_cs_1001")["probe"]["1"]["run_s"]*1e6
rows.append(line("ac_cs_1001", "core", "frequencies split", tot, {s: tot - par + par/P + 2*s for s in SYNC}, ng("ac_cs_1001")))
pr = json.load(open("/home/claude/work/r5/runtime/out/parity.ac_amp_100.1.json")); R = {k: v[2]/1e3 for k, v in pr["regions"].items()}; tot = pr["run_ns"][0]/1e3
par = R["assemble"] + R["factor"] + R["solve"] + R["output"]
rows.append(line("ac_amp_100", "core", "frequencies split (cc-parity's regions, this host)", tot, {s: tot - par + par/P + 8*s for s in SYNC}, ng("ac_amp_100")))
# the mesh
r = reg("op_mesh_1k"); it = 50; e = r["evaluate"][2]/r["evaluate"][1]; asm = r["assemble"][2]/it; conv = .1*r["converge"][2]/it
fixed = r["symbolic"][2]*.33 + r["plan"][2] + r["schedule"][2] + r["output"][2] + r["stamp_linear"][2]
for caps, its in ((True, 44), (False, 60)):
    for c2, lab in ((.00085, "today's kernel"), (.00025, "tiles")):
        for o in ("MD", "ND"):
            fm = lambda k: .5*(.014 + .004*k) + (.002 if k < 16 else c2)*k*k
            D, marks, info = build("op_mesh_1k", o, e, asm, fm, solve_model(.7), conv, 0.0, [1]*4, 1, caps=caps, fine=4)
            T1, inf, sch = period(D, marks)
            rows.append(line("op_mesh_1k", "core", f"{'capacitors in' if caps else 'DC'} pattern, {o}, {lab}: {info['pairs']/1e6:.1f} M pairs, {its} iterations, iteration {T1:,.0f} us, path {inf:,.0f} us", fixed + its*T1, {s: fixed + its*sch[s][0] for s in SYNC}, ng("op_mesh_1k")))
# phased SPMD for the transients
tr = json.load(open("/home/claude/work/r5/runtime/out/critical_tran.json"))
for name, (nd, its) in TRAN.items():
    r = reg(name); itn = r["factor"][0]
    for vera in (False, True):
        a = tr[f"{name}/{'W11' if vera else 'core'}/MD"]; g = 8 if vera else 1; e = a["e"]*(.45 if vera else 1)
        asm = r["assemble"][2]/itn; conv = .1*r["converge"][2]/itn; fs = a["info"]["factor_us"] + a["info"]["solve_us"]
        st = (r["step_control"][2] + r["commit_snapshot"][2] + r["output"][2] + r["stamp_linear"][2])/231
        T = {s: a["fixed"] + sum(a["op"][str(s)]) + its*(ceil(nd, P*g)*g*e + asm/P + fs + conv/P + 3*s) + 231*(st/P + s) for s in SYNC}
        rows.append(line(name, "core+W11" if vera else "core", "phased SPMD: 3 barriers an iteration, serial factor and solve", a["serial"], T, a["ng16"]))
        b = [tr[f"{name}/{'W11' if vera else 'core'}/{o}"]["total"] for o in ("MD", "ND")]
        rows.append(line(name, "core+W11" if vera else "core", "static dataflow, better of the two orderings", a["serial"], {s: min(x[str(s)] for x in b) for s in SYNC}, a["ng16"]))
json.dump(rows, open("/home/claude/work/r5/runtime/out/critical_all.json", "w"), indent=1)
