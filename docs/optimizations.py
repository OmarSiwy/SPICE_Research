#!/usr/bin/env python3
"""Holds docs/OPTIMIZATIONS.md against the code, so that a cleanup cannot lose an optimization unseen. docs/research/check.py asks it too.

    python3 docs/optimizations.py             the counts; exit 1 with the reasons where a row and the code part
    python3 docs/optimizations.py <words>     the rows that hold every word, whole; `nothing` lists what no check holds

A row's *Where* names files and what stands in them; each must be there, outside of comments. What a row says *shows its loss* must stand in the file it
names. `ledger: <line>; ...` there says that research/audit/ledger.py goes red on those lines of its ledger.tsv when the optimization goes, `clock only: <line>; ...` that
no count shows it and the ledger's clock has to be run on them; the first must be lines whose run goes through the row's code (ledger-map.tsv). `ledger, by trial <n>: <line>; ...`: seen red there when removal <n> of research/audit/trial.py took it out; after `clock only` it says that the counts stayed green. `none needed: <why>`: it costs a running program nothing. Every idea of docs/research/ideas.tsv that is `built` and saves time or memory has a row with its id, or a line in "Built ideas without a row".
Whoever takes an optimization out writes into its *Where* `taken out by <who>, <date>: <the number that says it may go>`, and the row stays.
"""
import collections
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PAGE = os.path.join(HERE, "OPTIMIZATIONS.md")
COLUMNS = ("Name (record)", "What it does", "Where", "Gain", "Needs; what to know", "Shows its loss")
NO_TIME = {"none", "accuracy", "reach", "robustness", "upkeep", "evidence", "runs that stop", "tellings within 1.5 times of the clock"}


def rows():
    """Every row of the register: its subsystem and its cells by column."""
    subsystem = ""
    for line in open(PAGE, encoding="utf-8"):
        subsystem = line[4:].strip() if line.startswith("### ") else subsystem
        cells = [cell.strip().replace("\\|", "|") for cell in re.split(r"(?<!\\)\|", line.strip())[1:-1]]
        if len(cells) == len(COLUMNS) and cells[0] != COLUMNS[0] and not cells[0].startswith("---"):
            yield {"subsystem": subsystem} | dict(zip(COLUMNS, cells))


def without_row():
    """The built ideas that the page says have no row, with why."""
    text = open(PAGE, encoding="utf-8").read().split("## Built ideas without a row", 1)
    return dict(re.findall(r"(?m)^- `([^`]+)`: (.+)$", text[1])) if len(text) == 2 else {}


def code_of(path, cache={}):
    """A file's text without its comments."""
    if path not in cache:
        full = os.path.join(ROOT, path)
        cache[path] = re.sub(r"(?m)(^|\s)(//|#).*$", "", open(full, encoding="utf-8").read()) if os.path.isfile(full) else None
    return cache[path]


def ledger():
    """The ledger's lines, and which rows each carries."""
    folder = os.path.join(ROOT, "research", "audit")
    lines, carried = ([line.rstrip("\n").split("\t") for line in open(os.path.join(folder, name), encoding="utf-8") if not line.startswith("#")] for name in ("ledger.tsv", "ledger-map.tsv"))
    return {line[0] for line in lines}, {(line[0], line[2]) for line in carried}


def bare_name(name):
    """A row's name without its record."""
    return re.sub(r" \([^()]*(\([^()]*\))?[^()]*\)$", "", name)


def faults():
    lines_of_ledger, carried = ledger()
    trials = dict(enumerate(re.findall(r'(?m)^    \("(.+?)", (?:True|False), "', open(os.path.join(ROOT, "research", "audit", "trial.py"), encoding="utf-8").read()), 1))
    bad, names, recorded = [], collections.Counter(), set()
    for row in rows():
        name, where, shows = row[COLUMNS[0]], row[COLUMNS[2]], row[COLUMNS[5]]
        names[name] += 1
        recorded |= {word.strip().lower() for word in name[name.rfind("(") + 1:].rstrip(")").split(",")}
        if where.startswith("taken out"):
            if not re.match(r"taken out by [^,]+, [^:]*\d[^:]*: .*\d", where):
                bad.append(f"{name}: taken out by whom, when and by which number?")
            continue
        places = re.findall(r"`([^`]+)`: ([^;`]+)", where)
        if not places:
            bad.append(f"{name}: no place in the code")
        for path, declared in places:
            text = code_of(path)
            if text is None:
                bad.append(f"{name}: no file {path}")
                continue
            for word in re.split(r",\s*", declared.strip()):
                last = word.split(".")[-1].strip()
                if last and not re.search(rf"(?<!\w){re.escape(last)}(?!\w)", text):
                    bad.append(f"{name}: no {last} in {path}. Taken out, or renamed?")
        by_ledger = re.match(r"(?:ledger|clock only)(?:, by trial (\d+))?: (.+)$", shows)
        if by_ledger:
            if by_ledger[1] and not name.startswith(trials.get(int(by_ledger[1]), "no such trial")):
                bad.append(f"{name}: trial {by_ledger[1]} takes out {trials.get(int(by_ledger[1]), 'nothing')}")
            for line in by_ledger[2].split("; "):
                if line not in lines_of_ledger:
                    bad.append(f"{name}: the ledger has no line {line}")
                elif shows.startswith("ledger:") and (line, bare_name(name)) not in carried:
                    bad.append(f"{name}: {line} does not run its code, says ledger-map.tsv")
        elif not re.match(r"nothing|none needed: \w", shows):
            held = re.findall(r"`([^`]+)`: \"(.*?)\"(?=;|$)", shows)
            if not held:
                bad.append(f"{name}: neither `nothing` nor a check")
            for path, words in held:
                full = os.path.join(ROOT, path)
                if not os.path.isfile(full) or words not in open(full, encoding="utf-8").read():
                    bad.append(f"{name}: {path} has no check \"{words[:80]}\"")
    bad += [f"{name}: {count} rows of one name" for name, count in names.items() if count > 1]
    lines = open(os.path.join(HERE, "research", "ideas.tsv"), encoding="utf-8").read().splitlines()
    head, excused = lines[0].split("\t"), {name.lower() for name in without_row()}
    for line in lines[1:]:
        idea = dict(zip(head, line.split("\t")))
        ids = {idea["id"].lower()} | {other.lower() for other in idea["also"].split(", ") if other}
        if idea["status"] == "built" and idea["factor"] not in NO_TIME and not ids & (recorded | excused):
            bad.append(f"the built idea {idea['id']} ({idea['name']}) has no row, and no word why not")
    return [f"OPTIMIZATIONS.md: {what}" for what in bad]


def main():
    asked, bad = [word.lower() for word in sys.argv[1:]], faults()
    print("\n".join(bad), end="\n" if bad else "")
    found = list(rows())
    if asked:
        for row in found:
            if row[COLUMNS[5]].startswith("nothing") if asked == ["nothing"] else all(word in " ".join(row.values()).lower() for word in asked):
                print("\n".join(f"{column}: {row[column]}" for column in ("subsystem",) + COLUMNS), end="\n\n")
        return bool(bad)
    bare = [row for row in found if row[COLUMNS[5]].startswith("nothing")]
    of = lambda word: sum(row[COLUMNS[5]].startswith(word) for row in found)
    print(f"{len(found)} optimizations: {len(bare)} whose loss nothing shows, {of('ledger')} that the ledger's counts hold, {of('clock only')} its clock alone, {sum('not on record' in row[COLUMNS[0]] for row in found)} not on record")
    for subsystem, count in collections.Counter(row["subsystem"] for row in found).items():
        print(f"  {count:4} {sum(row['subsystem'] == subsystem for row in bare):4}  {subsystem}")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
