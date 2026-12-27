"""The conformance suite as SPRack Python, and from each script the netlists of four programs.
SPRACK=<a clone of the fork, built> SPRACK_SUITE=<the suite> write.py <folder> [part of a deck's path ...]

Into <folder>, laid out as the suite's tests/netlist: `<deck>.py`, which builds the circuit and prints it for the program it is asked for, `<deck>.espice.cir`, `.ngspice.cir`,
`.xyce.cir` and `.vacask.sim` where SPRack writes the circuit without an error, the files the decks name, and `table.tsv`: for each deck and program `yes`, `yes, but` with
what SPRack warns of, or why not.
A deck is read as its own dialect where that knows every line, else as `espice` or `hspice` if one of them does: the suite's ngspice decks with `.hb` or `.mc` are no ngspice's."""
import collections, glob, json, os, re, shutil, sys, warnings
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.environ["SPRACK"] + "/tests")
SUITE = os.environ["SPRACK_SUITE"] + "/tests/netlist/"
TO = {"espice": ".espice.cir", "ngspice": ".ngspice.cir", "xyce": ".xyce.cir", "vacask": ".vacask.sim"}
ASKED = '\nif __name__ == "__main__":\n    import sys\n    print(c.netlist(sys.argv[1] if len(sys.argv) > 1 else "espice"), end="")\n'


def unread(text, dialect):
    """The lines no rule of the dialect reads. They are told only when they are written for another."""
    import sprack
    said = [e.message for e in sprack.translate(text, frm=dialect, to="xyce" if dialect != "xyce" else "ngspice", strict=False).report if "rule understood this line" in e.message]
    return [re.search(r"comment: (.*)", m)[1].strip() if "comment: " in m else m for m in said]


def one(job):
    """(deck, kind, dialect it was read in, {program: "yes" or why not}), None for a deck that is meant to be refused."""
    path, out = job
    import _src, sprack
    warnings.simplefilter("ignore")
    said, name = json.load(open(path[:-3] + ".expected.json")), path[len(SUITE):-3]
    if (said.get("expect") or {}).get("status") == "error": return None
    own, text = said.get("tokenizer") or "ngspice", open(path, encoding="utf-8", errors="replace").read()
    os.chdir(os.path.dirname(path))
    lines = {d: unread(text, d) for d in dict.fromkeys((own, "espice", "hspice"))}
    if re.search(r"(?i)\blevel\s*=\s*1040\b", text): own = "espice"  # PSP103 by our number: ngspice's reader takes a level it has not for level 1, and says nothing
    read = next((d for d in (own, *lines) if not lines[d]), own)
    for old in glob.glob(glob.escape(out + name) + ".*"):
        if re.fullmatch(r"\.(py|(espice|ngspice|xyce)\.cir|vacask\.sim)", old[len(out + name):]): os.remove(old)
    script, built = str(sprack.to_python(text, read)), {"__name__": "deck"}
    with open(out + name + ".py", "w", encoding="utf-8") as f: f.write(script.rstrip("\n") + "\n" + ASKED)
    exec(compile(script, name + ".py", "exec"), built)
    row = {}
    for to, end in TO.items():
        netlist = built["c"].netlist(to, strict=False)
        wrong, warned = ([" ".join(e.message.split()) for e in netlist.report if e.severity == s] for s in ("error", "warning"))
        if lines[read]: wrong = ["SPRack does not read: " + lines[read][0]] + wrong[len(lines[read]):]
        told = wrong or warned
        row[to] = ("" if wrong else "yes") + (("" if wrong else ", but ") + told[0][:200] + (f" (and {len(told) - 1} more)" if len(told) > 1 else "") if told else "")
        if not wrong:
            with open(out + name + end, "w", encoding="utf-8") as f: f.write(str(netlist))
    kind = said.get("analysis") or name.split("/")[0]
    return name, kind if isinstance(kind, str) else "+".join(kind), read, row


if __name__ == "__main__":
    out, parts = os.path.abspath(sys.argv[1]) + "/", sys.argv[2:]
    shutil.copytree(SUITE, out, dirs_exist_ok=True, ignore=lambda folder, names: [n for n in names if n.endswith((".sp", ".expected.json", ".md"))])
    decks = [p for p in sorted(glob.glob(SUITE + "**/*.sp", recursive=True)) if not parts or any(x in p[len(SUITE):] for x in parts)]
    with ProcessPoolExecutor(4) as pool: rows = [r for r in pool.map(one, [(p, out) for p in decks], chunksize=8) if r]
    if not parts:
        with open(out + "table.tsv", "w", encoding="utf-8") as f:
            f.write("deck\tanalysis\tread as\t" + "\t".join(TO) + "\n")
            for name, kind, read, row in rows: f.write("\t".join([name, kind, read, *(row[t].replace("\t", " ") for t in TO)]) + "\n")
    print(len(rows), "scripts; read as", dict(collections.Counter(r[2] for r in rows)), "; netlists:", {t: sum(r[3][t].startswith("yes") for r in rows) for t in TO}, "; all four", sum(all(v.startswith("yes") for v in r[3].values()) for r in rows))
