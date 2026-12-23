#!/usr/bin/env python3
"""Run one deck under ngspice with accounting and keep every raw output.

usage: run.py TAG DECK [--opt "klu"] [--opt "bypass=0"] ... [--mode op|tran|optran]
              [--bin PATH] [--raw] [--timeout S] [--tran "2p 1n"] [--print "v(a) v(b)"]

Writes raw/TAG.sp (wrapper deck), raw/TAG.log (stdout+stderr), raw/TAG.json
(parsed statistics), and with --raw an ASCII rawfile raw/TAG.raw of the
transient plus raw/TAG.op.txt (printed operating point).
"""
import json
import os
import re
import resource
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(HERE, "raw")

KEYS = {
    "Total iterations": "totiter",
    "Transient iterations": "traniter",
    "Circuit Equations": "eqns",
    "Circuit original non-zeroes": "orignz",
    "Circuit fill-in non-zeroes": "fillnz",
    "Circuit total non-zeroes": "totalnz",
    "Transient timepoints": "tranpoints",
    "Accepted timepoints": "accept",
    "Rejected timepoints": "reject",
    "Total analysis time (seconds)": "time",
    "Matrix load time": "load",
    "Matrix synchronize time": "sync",
    "Matrix reorder time": "reorder",
    "Matrix factor time": "factor",
    "Matrix solve time": "solve",
    "Transient analysis time": "trantime",
    "Transient load time": "tranload",
    "Transient sync time": "transync",
    "Transient factor time": "tranfactor",
    "Transient solve time": "transolve",
    "Transient trunc time": "trantrunc",
    "Netlist loading time": "t_netload",
    "Subckt and Param expansion time": "t_expand",
    "Netlist parsing time": "t_parse",
    "Maximum ngspice program size": "maxsize_mb",
}


def parse_block(text):
    d = {}
    for line in text.splitlines():
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        if k in KEYS:
            try:
                d[KEYS[k]] = float(v.split()[0])
            except ValueError:
                pass
    return d


def main(argv):
    tag, deck = argv[1], argv[2]
    opts, mode, binp, want_raw, tmo, tran, prn = [], "optran", os.path.join(HERE, "ng/bin/ngspice"), False, 420, None, None
    i = 3
    while i < len(argv):
        a = argv[i]
        if a == "--opt":
            opts.append(argv[i + 1]); i += 2
        elif a == "--mode":
            mode = argv[i + 1]; i += 2
        elif a == "--bin":
            binp = argv[i + 1]; i += 2
        elif a == "--raw":
            want_raw = True; i += 1
        elif a == "--timeout":
            tmo = int(argv[i + 1]); i += 2
        elif a == "--tran":
            tran = argv[i + 1]; i += 2
        elif a == "--print":
            prn = argv[i + 1]; i += 2
        else:
            raise SystemExit("bad arg " + a)

    body, deck_tran, saves = [], None, None
    for line in open(deck):
        low = line.lower()
        if low.startswith(".tran"):
            deck_tran = line.split(None, 1)[1].strip()
            continue
        if low.startswith(".end") and not low.startswith(".ends") and not low.startswith(".endc"):
            continue
        if low.startswith(".save"):
            saves = line.split()[1:]
        if low.startswith(".include") or low.startswith(".lib"):
            f = line.split()
            q = f[1].strip("'\"")
            if not os.path.isabs(q):
                f[1] = "'" + os.path.join(os.path.dirname(os.path.abspath(deck)), q) + "'"
                line = " ".join(f) + "\n"
        body.append(line.rstrip("\n"))
    tran = tran or deck_tran
    ctl = [".control", "set noaskquit", "version -f"]
    if mode in ("op", "optran"):
        ctl += ["op", "echo @@@AFTER_OP", "rusage all"]
        if prn or saves:
            ctl += ["echo @@@OPVALUES", "print " + (prn or " ".join(saves)), "echo @@@ENDOPVALUES"]
    if mode in ("tran", "optran"):
        ctl += ["tran " + tran, "echo @@@AFTER_TRAN", "rusage all"]
        if want_raw:
            ctl += ["set filetype=ascii", f"write {RAW}/{tag}.raw"]
    ctl += ["echo @@@DONE", "quit", ".endc", ".end"]
    wrapper = f"{RAW}/{tag}.sp"
    with open(wrapper, "w") as f:
        f.write("\n".join(body) + "\n")
        for o in opts:
            f.write(f".options {o}\n")
        f.write("\n".join(ctl) + "\n")

    t0 = time.time()
    r0 = resource.getrusage(resource.RUSAGE_CHILDREN)
    with open(f"{RAW}/{tag}.log", "w") as log:
        try:
            rc = subprocess.run([binp, "-b", wrapper], stdout=log, stderr=subprocess.STDOUT, timeout=tmo).returncode
        except subprocess.TimeoutExpired:
            rc = "timeout"
    r1 = resource.getrusage(resource.RUSAGE_CHILDREN)
    wall = time.time() - t0
    text = open(f"{RAW}/{tag}.log", errors="replace").read()

    res = {"tag": tag, "deck": os.path.basename(deck), "opts": opts, "mode": mode, "tran": tran, "rc": rc,
           "wall_s": round(wall, 3), "cpu_user_s": round(r1.ru_utime - r0.ru_utime, 3),
           "cpu_sys_s": round(r1.ru_stime - r0.ru_stime, 3), "maxrss_mb": round(r1.ru_maxrss / 1024, 1)}
    m = re.search(r"Using (.*?) as Direct Linear Solver", text)
    res["solver"] = m.group(1) if m else None
    if "@@@AFTER_OP" in text:
        blk = text.split("@@@AFTER_OP", 1)[1].split("@@@", 1)[0]
        res["op"] = parse_block(blk)
    if "@@@AFTER_TRAN" in text:
        blk = text.split("@@@AFTER_TRAN", 1)[1].split("@@@", 1)[0]
        res["after_tran"] = parse_block(blk)
    if "@@@OPVALUES" in text:
        blk = text.split("@@@OPVALUES", 1)[1].split("@@@ENDOPVALUES", 1)[0]
        vals = {}
        for line in blk.splitlines():
            mm = re.match(r"\s*(\S+)\s*=\s*(\S+)", line)
            if mm:
                try:
                    vals[mm.group(1)] = float(mm.group(2))
                except ValueError:
                    pass
        res["op_values"] = vals
    # operating-point ladder messages
    res["msgs"] = {
        "dyn_gmin_start": text.count("Starting dynamic gmin stepping"),
        "true_gmin_start": text.count("Starting true gmin stepping"),
        "src_step_start": text.count("Starting source stepping"),
        "gmin_steps_ok": text.count("One successful gmin step"),
        "src_steps_ok": text.count("One successful source step"),
        "gmin_trials": text.count("Trying gmin"),
        "supplies_reduced": text.count("Supplies reduced"),
        "singular": text.count("ingular"),
        "tstep_too_small": text.count("imestep too small"),
        "done": "@@@DONE" in text,
    }
    oracle = {}
    for mm in re.finditer(r"^ORACLE (\S+) (.*)$", text, re.M):
        oracle.setdefault(mm.group(1), []).append(mm.group(2))
    if oracle:
        res["oracle"] = oracle
    json.dump(res, open(f"{RAW}/{tag}.json", "w"), indent=1)

    # one-line summary
    s = [f"{tag}: rc={rc} wall={wall:.1f}s cpu={res['cpu_user_s']:.1f}s rss={res['maxrss_mb']:.0f}MB solver={res['solver']}"]
    if "op" in res:
        o = res["op"]
        s.append("  OP : eqns=%d nz=%d fill=%d iters=%d time=%.3f load=%.3f reorder=%.3f factor=%.3f solve=%.3f" % (
            o.get("eqns", 0), o.get("orignz", 0), o.get("fillnz", 0), o.get("totiter", 0), o.get("time", 0),
            o.get("load", 0), o.get("reorder", 0), o.get("factor", 0), o.get("solve", 0)))
    if "after_tran" in res:
        a = res["after_tran"]
        tt = a.get("trantime", 0) or 1e-30
        s.append("  TRAN: pts=%d acc=%d rej=%d iters=%d trantime=%.3f load=%.1f%% factor=%.1f%% solve=%.1f%% trunc=%.1f%% other=%.1f%% fill=%d" % (
            a.get("tranpoints", 0), a.get("accept", 0), a.get("reject", 0), a.get("traniter", 0), tt,
            100 * a.get("tranload", 0) / tt, 100 * a.get("tranfactor", 0) / tt, 100 * a.get("transolve", 0) / tt,
            100 * a.get("trantrunc", 0) / tt,
            100 * (tt - a.get("tranload", 0) - a.get("tranfactor", 0) - a.get("transolve", 0) - a.get("trantrunc", 0)) / tt,
            a.get("fillnz", 0)))
        s.append("  total analysis time=%.3f reorder=%.3f" % (a.get("time", 0), a.get("reorder", 0)))
    s.append("  msgs=" + json.dumps(res["msgs"]))
    print("\n".join(s))


if __name__ == "__main__":
    main(sys.argv)
