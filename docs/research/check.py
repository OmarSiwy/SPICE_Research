#!/usr/bin/env python3
"""Mechanical checks of the knowledge base. Prints only failures; exit code 1 if there is one.

    python3 check.py        links, anchors, ledger against verdicts, what is built against what was promised, coverage of every source, the register of optimizations against the code
    python3 check.py -b     the same, and every closed idea judged on one path only
    python3 check.py -x     the same, then runs every example (compiled ones under the heavy lock)
"""
import collections, fcntl, glob, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
LOCK = "/home/claude/work/build/heavy.lock"
STATUS = {"built", "building", "planned", "hook", "pinned only", "closed: measured", "closed: argued",
          "never tested", "owner ruled out", "waits for hardware", "feature", "upkeep", "owner's decision"}
bad = []


def read(path):
    return open(path, encoding="utf-8").read()


def rel(path):
    return os.path.relpath(path, HERE)


def table(name):
    lines = read(os.path.join(HERE, name)).splitlines()
    head = lines[0].split("\t")
    for n, line in enumerate(lines[1:], 2):
        cells = line.split("\t")
        if len(cells) != len(head):
            bad.append(f"{name}:{n}: {len(cells)} columns, not {len(head)}")
        yield dict(zip(head, cells))


def anchors(path, cache={}):
    """The anchors GitHub gives a file's headings, repeated ones numbered."""
    if path not in cache:
        seen, out, fenced = collections.Counter(), set(), False
        for line in read(path).splitlines():
            if line.lstrip().startswith("```"):
                fenced = not fenced
            m = None if fenced else re.match(r"#{1,6}\s+(.*?)\s*#*$", line)
            if m:
                text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", m[1]).lower()
                slug = re.sub(r"[^\w\- ]", "", text).strip().replace(" ", "-")
                out.add(slug + (f"-{seen[slug]}" if seen[slug] else ""))
                seen[slug] += 1
            out.update(re.findall(r'<a (?:id|name)="([^"]+)"', line))
        cache[path] = out
    return cache[path]


def target(origin, link):
    path, _, anchor = link.partition("#")
    full = os.path.normpath(os.path.join(HERE, path)) if path else origin
    if path and origin.endswith(".md"):
        full = os.path.normpath(os.path.join(os.path.dirname(origin), path))
    if not os.path.exists(full):
        return f"no file {link}"
    if anchor and full.endswith(".md") and anchor not in anchors(full):
        return f"no anchor {link}"


def links():
    own = [p for p in glob.glob(f"{HERE}/**/*", recursive=True)
           if p.endswith((".md", ".tsv")) and "/sources/" not in p]
    for path in own:
        text = re.sub(r"`[^`\n]*`", "", re.sub(r"(?ms)^```.*?^```", "", read(path)))
        for link in re.findall(r"\]\(([^)\s]+)\)", text):
            if not re.match(r"[a-z]+:", link):
                why = target(path, link)
                if why:
                    bad.append(f"{rel(path)}: {why}")


def ledger():
    heads = collections.defaultdict(list)
    for path in sorted(glob.glob(f"{HERE}/verdicts/*.md")):
        for head in re.findall(r"(?m)^### (.*)$", read(path)):
            heads[head.split()[0].rstrip(":").lower()].append((rel(path), head))
            if not re.search(r": (TAKEN|DISCARDED|OPEN|pointer to \S+)", head):
                bad.append(f"{rel(path)}: verdict without TAKEN, DISCARDED, OPEN or a pointer: {head}")
    rows = list(table("ideas.tsv"))
    ids = collections.Counter(r["id"].lower() for r in rows)
    ids.update(a.lower() for r in rows for a in r["also"].split(", ") if a)
    bad.extend(f"ideas.tsv: id {i} held by {n} rows (column `id` or `also`)" for i, n in ids.items() if n > 1)
    bad.extend(f"ideas.tsv: {r['id']}: status '{r['status']}'" for r in rows if r["status"] not in STATUS)
    bad.extend(f"ideas.tsv: {r['id']}: no verdict headed by this id" for r in rows if r["id"].lower() not in heads)
    for i, found in heads.items():
        if i not in ids:
            bad.append(f"{found[0][0]}: verdict without a ledger row: {found[0][1]}")
        full = [f for f in found if ": pointer to " not in f[1]]
        if len(full) > 1:
            bad.append(f"id {i}: {len(full)} full verdicts, in " + ", ".join(f[0] for f in full))
    for r in rows:
        named = heads.get(r["id"].lower(), [])
        if named and all(": pointer to " in f[1] for f in named):
            bad.append(f"ideas.tsv: {r['id']}: only a pointer carries this id")
        for cell in ("source", "code_or_plan"):
            for link in re.split(r"[\s;,]+", r[cell]):
                if link.startswith(("sources/", "verdicts/")):
                    why = target(f"{HERE}/ideas.tsv", link)
                    if why:
                        bad.append(f"ideas.tsv: {r['id']}: {why}")


def paths():
    """The owner's rule: an idea closes only when it was judged on the CPU and on a card."""
    judged = {r["id"]: r for r in table("paths.tsv")}
    for r in table("ideas.tsv"):
        if r["status"].startswith("closed") and not (r["id"] in judged and judged[r["id"]]["cpu"] and judged[r["id"]]["card"]):
            bad.append(f"paths.tsv: {r['id']} is closed without a verdict on both paths, CPU and card")
    if "-b" in sys.argv:
        bad.extend(f"paths.tsv: {i}: not judged on both paths" for i, r in judged.items() if "not judged" in (r["cpu"], r["card"]))


def built():
    """What a path of INDEX.md promised is held against what came: a built idea of its tables has a row under "Built from these paths"."""
    paths, _, after = read(f"{HERE}/INDEX.md").partition("## Paths to the next speed")[2].partition("## Built from these paths")
    named = lambda text: collections.Counter(i for line in text.splitlines() if line.startswith("|") for i in re.findall(r"\[([\w-]+)\]\(verdicts/", line.split(" | ")[0]))
    told, status = named(after.partition("\n## ")[0]), {r["id"]: r["status"] for r in table("ideas.tsv")}
    bad.extend(f"INDEX.md: {i} has {n} rows under 'Built from these paths'" for i, n in told.items() if n > 1)
    bad.extend(f"INDEX.md: {i} is built and has no row under 'Built from these paths'" for i in named(paths).keys() - told if status.get(i) == "built")


def coverage():
    covered = {r["source"] for r in table("coverage.tsv")}
    for line in read(f"{HERE}/sources/MAP.tsv").splitlines():
        copy = line.split("\t")[1].replace("(in repository) ", "")
        path = next((p for p in (f"{HERE}/{copy}", f"{ROOT}/{copy}") if os.path.exists(p)), None)
        if path is None:
            bad.append(f"sources/MAP.tsv: no file {copy}")
        elif not covered & {copy, rel(path), os.path.relpath(path, ROOT)}:
            bad.append(f"coverage.tsv: no row for {copy}")
    mapped = read(f"{HERE}/sources/MAP.tsv")
    bad.extend(f"sources/MAP.tsv: no line for {rel(p)}" for p in glob.glob(f"{HERE}/sources/**/*.md", recursive=True)
               if rel(p) not in mapped)


def decisions():
    """A number is one decision's: two branches that meet took M18 twice on 25 December. P1 to P13 were taken twice in the first week and are cited so."""
    numbers = collections.Counter(re.findall(r"(?m)^(?:[-*] )?\*\*([A-Z]+\d+[a-z]?)[.:]", read(f"{ROOT}/docs/DECISIONS.md")))
    bad.extend(f"DECISIONS.md: {n} decisions are numbered {number}" for number, n in numbers.items() if n > 1 and not re.fullmatch(r"P([1-9]|1[0-3])", number))
    # What is decided anew is named by a row, a verdict or the log. Three gates stopped on that alone, after every check of the branch was green (LY1, ML15).
    for remote in ("github", "origin"):
        main = subprocess.run(["git", "-C", ROOT, "show", f"{remote}/main:docs/DECISIONS.md"], capture_output=True, text=True)
        if main.returncode == 0:
            record = "\n".join(read(path) for path in glob.glob(f"{HERE}/**/*", recursive=True) if path.endswith((".md", ".tsv")) and "/sources/" not in path)
            bad.extend(f"DECISIONS.md: {number} is new and named nowhere in docs/research (a line of 16-log.md)" for number in numbers
                       if f"**{number}." not in main.stdout and not re.search(rf"\b{number}\b", record))
            break
    # .gitattributes joins both sides of the log, so a line that one branch changed comes back beside its old form.
    subjects = collections.defaultdict(list)
    for n, line in enumerate(read(f"{HERE}/16-log.md").splitlines(), 1):
        if line.startswith("| ") and not line.startswith("| What |"):
            subjects[re.sub(r"^[^:`]{2,40}: ", "", line[2:].split(" | ")[0]).lower()].append(n)
    bad.extend(f"16-log.md: lines {', '.join(map(str, at))} are on one subject: {what[:80]}" for what, at in subjects.items() if len(at) > 1)
    for n, line in enumerate(read(f"{HERE}/16-log.md").splitlines(), 1):
        if line.startswith("| ") and line.count(" | ") != 2:
            bad.append(f"16-log.md:{n}: {line.count(' | ') + 1} columns, not 3, so find.py does not see it")


def examples():
    lock = None  # taken once, for all compiled examples, after the Python ones
    for path in sorted(glob.glob(f"{HERE}/examples/*"), key=lambda p: (not p.endswith(".py"), p)):
        if path.endswith(".py"):
            command = [sys.executable, "-B", path]
        elif path.endswith((".c", ".zig")):
            head = read(path)[:3000].replace("\\\n//!", " ")
            found = re.search(r"(?m)(?<![\w./])((?:gcc|clang|zig|python3 -m ziglang)\s.*?)(?:\*/|\s{2,}\(|$)", head)
            command = ["sh", "-c", found[1].strip()] if found else None
            if lock is None and os.path.exists(LOCK):
                lock = open(LOCK)
                fcntl.flock(lock, fcntl.LOCK_EX)
        else:
            continue
        if command is None:
            bad.append(f"{rel(path)}: no command in its header")
            continue
        done = subprocess.run(command, cwd=os.path.dirname(path), capture_output=True, text=True)
        if done.returncode:
            bad.append(f"{rel(path)}: exit {done.returncode}: {(done.stderr or done.stdout).strip()[-300:]}")


sys.path.insert(0, os.path.join(ROOT, "docs")); sys.dont_write_bytecode = True
import optimizations  # noqa: E402
links(); ledger(); paths(); built(); coverage(); decisions(); bad.extend(optimizations.faults())
if "-x" in sys.argv:
    examples()
print("\n".join(sorted(set(bad))), end="\n" if bad else "")
sys.exit(bool(bad))
