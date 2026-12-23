#!/usr/bin/env python3
"""Search the ideas ledger (ideas.tsv) and open a verdict.

    python3 find.py                         counts by class (what the paper says), status and factor
    python3 find.py text [text ...]         rows holding every text (any case)
    python3 find.py -s "never tested"       by status; -f steps  by factor; -l gpu  by lane
    python3 find.py -v r1-A14               the whole verdict of one id
    python3 find.py --half                  closed on one path only: still open on the other (paths.tsv)
"""
import argparse, collections, glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
# What the paper counts. `never tested` is for a new idea alone: it needs a verdict that says why, and a test.
CLASSES = {"taken": ("built", "building", "planned"), "closed": ("closed: measured", "closed: argued"), "ruled out by the owner": ("owner ruled out",),
         "waits for hardware": ("waits for hardware",), "feature": ("feature",), "a place in the code, off": ("hook", "pinned only"),
         "neither": ("upkeep", "owner's decision"), "open": ("never tested",)}


def rows(name="ideas.tsv"):
    lines = open(os.path.join(HERE, name), encoding="utf-8").read().splitlines()
    head = lines[0].split("\t")
    return [dict(zip(head, line.split("\t"))) for line in lines[1:]]


def verdicts(wanted):
    for path in sorted(glob.glob(os.path.join(HERE, "verdicts", "*.md"))):
        for block in re.split(r"(?m)^(?=#{2,3} )", open(path, encoding="utf-8").read()):
            if re.match(r"### " + re.escape(wanted) + r"\b", block, re.I):
                yield os.path.relpath(path, HERE), block.rstrip()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("text", nargs="*")
    p.add_argument("-s", "--status"); p.add_argument("-f", "--factor"); p.add_argument("-l", "--lane")
    p.add_argument("-v", "--verdict"); p.add_argument("--half", action="store_true")
    a = p.parse_args()
    if a.verdict:
        asked = a.verdict.lower()
        main_id = next((r["id"] for r in rows() if asked in r["also"].lower().split(", ")), a.verdict)
        if main_id != a.verdict:
            print(f"{a.verdict} is the same idea as {main_id}\n")
        found = list(verdicts(main_id)) + (list(verdicts(a.verdict)) if main_id != a.verdict else [])
        found.sort(key=lambda f: ": pointer to " in f[1].split("\n")[0])
        for path, block in found:
            print(f"[{path}]\n{block}\n")
        sys.exit(0 if found else f"no verdict '{a.verdict}'")
    half = {r["id"]: r for r in rows("paths.tsv") if "not judged" in (r["cpu"], r["card"])}
    kept = [r for r in rows()
            if (not a.half or r["id"] in half)
            and (not a.status or a.status.lower() in r["status"].lower())
            and (not a.factor or a.factor.lower() in r["factor"].lower())
            and (not a.lane or a.lane == r["lane"])
            and all(t.lower() in "\t".join(r.values()).lower() for t in a.text)]
    if not (a.text or a.status or a.factor or a.lane or a.half):
        of = {status: name for name, group in CLASSES.items() for status in group}
        print("class: " + ", ".join(f"{n} {k}" for k, n in collections.Counter(of[r["status"]] for r in kept).most_common()))
        for key in ("status", "factor"):
            print(key + ": " + ", ".join(f"{n} {k}" for k, n in collections.Counter(r[key] for r in kept).most_common(12)))
        return
    for r in kept:
        also = f" (also {r['also']})" if r["also"] else ""
        side = " [open on the " + ("card" if half[r["id"]]["card"] == "not judged" else "CPU") + "]" if r["id"] in half else ""
        print(f"{r['id']:14s} {r['status'] + side:18s} {r['name']}{also}\n{'':14s} {r['best_number'][:150]}")
    print(f"{len(kept)} rows")


if __name__ == "__main__":
    main()
