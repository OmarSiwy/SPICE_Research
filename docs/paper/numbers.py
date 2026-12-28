#!/usr/bin/env python3
"""Every speed we publish against another simulator, and what each stands on. Exit 1 where a row says it lacks something it has, or the other way round.

    python3 docs/paper/numbers.py            counts, by what is lacking and by page
    python3 docs/paper/numbers.py marked     the rows that lack something
    python3 docs/paper/numbers.py <words>    the rows that hold every word

A number whose `alone` says "range" may be quoted too, and only as a range: its two passes with the spread of each, for two runs of the same thing in it lay over 1% apart (the final measurement of 28 December 2026, the lead's word).
A number may be quoted when it has all of these: its circuit, both waveforms looked at by a named script, a machine that `timed.sh` called ALONE, the
commit of our engine, and of a transient the share of its transistors that switch, which stands in the same line wherever the number is quoted. `numbers.tsv` has one row a circuit, number of cores, rival and engine; a number that several pages repeat stands
once, at the page or log it comes from. `lacks` names what is missing; such a row is marked and stays. `switching` is that share: the
transistors with a terminal that moves by half the supply (research/vs-ngspice/switching.py and its logs/switching.tsv); `none` where there is no transistor. The coverage
table's numbers are read from it and not copied: it has them, its judge looks at both waveforms, and `pieces.py` keeps no disturbed run.
Speeds only: errors, counts, estimates and means over rows of the table are not in it.
"""
import collections
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def table(path):
    lines = [line.rstrip("\n").split("\t") for line in open(os.path.join(HERE, path), encoding="utf-8") if not line.startswith("#")]
    return lines[0], [line + [""] * (len(lines[0]) - len(line)) for line in lines[1:]]


def lacks(row):
    return ", ".join(name for name, missing in (("the rival's faster solver", "not the faster solver" in row["remark"]), ("waveforms", row["waveforms"] != "yes" or not row["looked at by"]), ("ALONE", row["alone"] not in ("ALONE", "range")),
                                                ("engine", not re.match(r"[0-9a-f]{7,40}\b", row["engine"])),
                                                ("the share that switches", (row["what"].startswith("tran") or row["circuit"].endswith(".tran")) and not row["switching"])) if missing)


def coverage():
    head, lines = table("../../research/coverage/table.tsv")
    share = {deck[0]: "none" if deck[2] == "no transistor" else deck[1] for deck in table("../../research/vs-ngspice/logs/switching.tsv")[1]}
    at = {name: k for k, name in enumerate(head)}  # `by` stands three times: of the gains and the judge none does
    for line in lines:
        seen = all(line[at[f"{side} error"]] for side in ("ngspice", "core")) or all(line[at[f"{side} {what}"]] for side in ("ngspice", "core") for what in ("swing",))
        wrong = line[at["verdict"]] if "wrong" in line[at["verdict"]] else ""
        switching = share.get(f"{line[0]}.tran", "-").replace("-", "") if line[1] == "tran" else "at rest" if line[1] == "op" else line[1]
        for cores in "124":
            if line[at[f"gain {cores}"]]:
                missing = [name for name, bad in (("waveforms", not seen), ("a right answer: " + wrong, wrong), ("engine", not line[at["core at"]]),
                                               ("the share that switches", not switching)) if bad]
                yield {"circuit": f"{line[0]}.{line[1]}", "rival": "ngspice 47", "cores, ours": cores, "gain": line[at[f"gain {cores}"]], "engine": line[at["core at"]], "switching": switching,
                       "page": "research/coverage/table.tsv", "lacks": ", ".join(missing)}


def main():
    head, lines = table("numbers.tsv")
    rows = [dict(zip(head, line)) for line in lines]
    wrong = [f"{r['circuit']}, {r['page']}: lacks '{lacks(r)}', the row says '{r['lacks']}'" for r in rows if lacks(r) != r["lacks"]]
    print("\n".join(wrong), end="\n" if wrong else "")
    rows += coverage()
    asked = [word.lower() for word in sys.argv[1:]]
    if asked:
        for r in rows:
            if r["lacks"] if asked == ["marked"] else all(word in " ".join(r.values()).lower() for word in asked):
                print(" | ".join(r.get(k, "") for k in ("circuit", "what", "rival", "cores, ours", "gain", "engine", "alone", "switching", "page", "lacks", "remark")))
        return bool(wrong)
    marked = [r for r in rows if r["lacks"]]
    print(f"{len(rows)} numbers, {len(rows) - len(marked)} that may be quoted, {sum(r.get('alone') == 'range' for r in rows)} of them as a range alone, {len(marked)} marked")
    for name, count in collections.Counter(r["lacks"] for r in marked).most_common():
        print(f"  {count:5} lack {name}")
    print("by page: numbers, marked")
    for page, count in collections.Counter(re.split(r" (?=[A-Z0-9])", r["page"])[0] for r in rows).most_common():
        print(f"  {count:5} {sum(re.split(r' (?=[A-Z0-9])', r['page'])[0] == page for r in marked):5}  {page}")
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
