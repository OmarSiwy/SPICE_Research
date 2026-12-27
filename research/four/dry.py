"""The conformance suite by way of SPRack Python, dry: each deck read, made a script, the script run, its circuit written for four programs. Nothing is kept and nothing simulated.
SPRACK=<a clone of the fork, built> SPRACK_SUITE=<the suite> dry.py     two minutes on six processes
Prints how many decks come through and, for each kind of reason, how many it stops, and how many it alone."""
import collections, glob, json, os, re, sys, warnings
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.environ["SPRACK"] + "/tests")
SUITE, TO = os.environ["SPRACK_SUITE"] + "/tests/netlist/", ("ngspice", "espice", "xyce", "vacask")


def one(path):
    import _src, sprack
    warnings.simplefilter("ignore")
    said = json.load(open(path[:-3] + ".expected.json"))
    dialect, text = said.get("tokenizer") or "ngspice", open(path, encoding="utf-8", errors="replace").read()
    if (said.get("expect") or {}).get("status") == "error": return None
    os.chdir(os.path.dirname(path))
    built, row = {}, {"dialect": dialect, "to": {}, "unread": {}}
    try: exec(str(sprack.to_python(text, dialect)), built)
    except Exception as e: return row | {"stopped": f"{type(e).__name__}: {e}"}
    for to in TO: row["to"][to] = [(e.code, re.sub(r"'[^']*'", "'..'", e.message)) for e in built["c"].netlist(to, strict=False).report if e.severity == "error"]
    for d in dict.fromkeys((dialect, "espice", "hspice")):  # a line that no rule reads is only told when it is written for another
        row["unread"][d] = any("rule understood this line" in e.message for e in sprack.translate(text, frm=d, to="xyce", strict=False).report)
    return row


def reason(k, m):
    if k=="untranslated": 
        w=re.search(r"comment: (\S+)",m); w=w[1].lower() if w else ""; return "line unread: Verilog-A source (.hdl)" if w==".hdl" else "line unread: "+("an analysis or card its dialect has not" if w.startswith(".") else "an element")
    if re.search(r"one of the|analyses in this netlist|single analysis|one analysis",m): return "several analyses in one netlist"
    if m.startswith("analysis") or "hspice statement" in m or re.search(r"statement '..' cannot be written.*(statistic|optim|Monte)",m): return "the target has no such analysis"
    if m.startswith("measure") or "'..' cannot be written" in m and "measure" in m: return "a measurement"
    if re.match(r"(device|lossyline|model|device '..'|ctlsrc|vswitch|cswitch|bjt|mosfet)\b",m) or "Verilog-A module" in m: return "the target has no such device or model"
    if m.startswith("expression"): return "a function in a formula"
    if re.match(r"(vsource|isource)\.",m): return "a source's word (distortion, port, shape)"
    if m.startswith("options") or re.match(r"\w+\.\w+",m) or "instance parameter" in m or k=="loss": return "a parameter or an option"
    if m.startswith("statement") or m.startswith("'.."): return "another statement (statistics, optimizer, data)"
    return "other"


if __name__ == "__main__":
    with ProcessPoolExecutor(6) as pool: rows = [r for r in pool.map(one, sorted(glob.glob(SUITE + "**/*.sp", recursive=True)), chunksize=8) if r]
    print(len(rows), "decks meant to run", dict(collections.Counter(r["dialect"] for r in rows)), "; no script that runs:", sum("stopped" in r for r in rows))
    print("read whole by its own dialect", sum(not r["unread"].get(r["dialect"], 1) for r in rows), "; by that, espice or hspice", sum(not all(r["unread"].values()) for r in rows))
    rows = [r for r in rows if "stopped" not in r]
    print(f"{'without an error':52}" + "".join(f"{t} {sum(not r['to'][t] for r in rows)}   " for t in TO), "all four", sum(not any(r["to"].values()) for r in rows))
    stops = {t: [{reason(*e) for e in r["to"][t]} for r in rows] for t in TO}
    for why in sorted({w for t in TO for s in stops[t] for w in s}): print(f"{why:52}" + "".join(f"{sum(why in s for s in stops[t]):>9} ({sum(s == {why} for s in stops[t]):>3})" for t in TO))
