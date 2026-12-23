#!/usr/bin/env python3
"""Summarise raw/*.json into tables. usage: table.py PATTERN [PATTERN ...] (glob patterns on the tag)."""
import fnmatch
import glob
import json
import os
import re
import sys

RAW = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "raw")


def oracle(r):
    """Per-device seconds and BSIM4 counters from the instrumented binary, keyed by mode."""
    out = {"dc": {}, "tran": {}}
    for kind, lines in r.get("oracle", {}).items():
        for ln in lines:
            kv = dict(p.split("=", 1) for p in ln.split())
            m = kv.pop("mode")
            if kind == "dev":
                out[m][kv["name"]] = float(kv["sec"])
                out[m]["calls"] = int(kv["calls"])
            elif kind == "loads":
                out[m]["clear"] = float(kv["clear_s"])
                out[m]["loads"] = int(kv["calls"])
            elif kind == "bsim4":
                for k, v in kv.items():
                    out[m][k] = int(v)
    return out


def row(r):
    o = r.get("op", {})
    a = r.get("after_tran", {})
    orc = oracle(r)
    d = {"tag": r["tag"], "rc": r["rc"], "solver": (r.get("solver") or "?").split()[0], "wall": r["wall_s"], "cpu": r["cpu_user_s"], "rss": r["maxrss_mb"]}
    src = a or o
    d.update(n=int(src.get("eqns", 0)), nz=int(src.get("orignz", 0)), fill=int(src.get("fillnz", 0)))
    if o:
        d.update(op_it=int(o.get("totiter", 0)), op_t=o.get("time", 0), op_load=o.get("load", 0), op_reorder=o.get("reorder", 0),
                 op_factor=o.get("factor", 0), op_solve=o.get("solve", 0))
    if a:
        tt = a.get("trantime", 0) or 1e-30
        d.update(pts=int(a.get("tranpoints", 0)), acc=int(a.get("accept", 0)), rej=int(a.get("reject", 0)), it=int(a.get("traniter", 0)),
                 tt=tt, load=a.get("tranload", 0) / tt, factor=a.get("tranfactor", 0) / tt, solve=a.get("transolve", 0) / tt,
                 trunc=a.get("trantrunc", 0) / tt)
        d["other"] = 1 - d["load"] - d["factor"] - d["solve"] - d["trunc"]
        t = orc["tran"]
        if t:
            d["bsim4"] = t.get("BSIM4", 0) / tt
            d["clear"] = t.get("clear", 0) / tt
            d["rc"] = (t.get("Resistor", 0) + t.get("Capacitor", 0)) / tt
            d["otherdev"] = sum(v for k, v in t.items() if isinstance(v, float) and k not in ("BSIM4", "clear", "Resistor", "Capacitor")) / tt
            d["b4_inst"] = t.get("inst_initpred", 0) + t.get("inst_other", 0)
            d["b4_pred"] = t.get("inst_initpred", 0)
            d["b4_byp"] = t.get("bypass_other", 0) + t.get("bypass_initpred", 0)
            d["b4_sec"] = t.get("BSIM4", 0)
        # the operating point inside the tran command (total minus the standalone op minus the transient)
        if o:
            d["op2_t"] = a.get("time", 0) - o.get("time", 0) - tt
            d["op2_it"] = int(a.get("totiter", 0) - o.get("totiter", 0) - a.get("traniter", 0))
            d["op_share"] = d["op2_t"] / (d["op2_t"] + tt) if d["op2_t"] + tt > 0 else 0
    m = r.get("msgs", {})
    d["ladder"] = "".join(c for c, k in (("G", "dyn_gmin_start"), ("T", "true_gmin_start"), ("S", "src_step_start")) if m.get(k)) or "-"
    return d


def main(pats):
    rows = []
    for p in sorted(glob.glob(RAW + "/*.json")):
        r = json.load(open(p))
        if any(fnmatch.fnmatch(r["tag"], q) for q in pats):
            rows.append(row(r))
    print("| run | solver | n | nz(A) | fill | pts | rej | it/pt | tran s | BSIM4 | R,C | clear | factor | solve | LTE | other | OP it (in tran) | OP s | OP share | ladder |")
    print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for d in rows:
        if "tt" not in d:
            continue
        pc = lambda k: ("%.1f%%" % (100 * d[k])) if k in d else "-"
        if "bsim4" not in d:
            b4, rc, cl = "(load %s)" % pc("load"), "-", "-"
        else:
            b4, rc, cl = pc("bsim4"), "%.1f%%" % (100 * d["rc"]) if isinstance(d["rc"], float) else "-", pc("clear")
        print("| %s | %s | %d | %d | %d | %d | %d | %.2f | %.2f | %s | %s | %s | %s | %s | %s | %s | %s | %.2f | %s | %s |" % (
            d["tag"], d["solver"], d["n"], d["nz"], d["fill"], d["pts"], d["rej"], d["it"] / max(1, d["pts"]), d["tt"], b4, rc, cl,
            pc("factor"), pc("solve"), pc("trunc"), pc("other"), d.get("op2_it", "-"), d.get("op2_t", 0), pc("op_share"), d["ladder"]))
    print()
    print("| run | BSIM4 inst-evals (tran) | of which predictor iterate | bypassed | us per non-bypassed eval | OP-only: it | time s | load | reorder | factor | solve |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for d in rows:
        if "b4_inst" in d and d["b4_inst"]:
            ev = d["b4_inst"] - d["b4_byp"]
            print("| %s | %d | %.1f%% | %.1f%% | %.3f | %s | %.3f | %.3f | %.3f | %.3f | %.3f |" % (
                d["tag"], d["b4_inst"], 100 * d["b4_pred"] / d["b4_inst"], 100 * d["b4_byp"] / d["b4_inst"], 1e6 * d["b4_sec"] / max(1, ev),
                d.get("op_it", "-"), d.get("op_t", 0), d.get("op_load", 0), d.get("op_reorder", 0), d.get("op_factor", 0), d.get("op_solve", 0)))
        elif "tt" not in d and "op_it" in d:
            print("| %s | - | - | - | - | %s | %.3f | %.3f | %.3f | %.3f | %.3f |" % (
                d["tag"], d.get("op_it", "-"), d.get("op_t", 0), d.get("op_load", 0), d.get("op_reorder", 0), d.get("op_factor", 0), d.get("op_solve", 0)))


if __name__ == "__main__":
    main(sys.argv[1:] or ["*"])
