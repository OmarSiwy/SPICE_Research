#!/usr/bin/env python3
"""The mechanical half of judging a cleanup branch: does it do what its base does, at the price its base has, and has it taken away no more than was approved?

Usage: judge.py <build before> <build after> <base> <branch> [part]...
A build is a folder with bin/ of `programs` and `vs-driver` (`-Dmodels=all`) and a file `commit`. Start it in a clean worktree of the branch, through busy.sh; the judge
itself, what is approved, the netlists, the corpus and the ledger are those of the tree that this file lies in, so that a branch without them can be judged. It wants
CUDA_VISIBLE_DEVICES=0 before busy.sh, or the ledger's three lines of the card do not run, a Python that has numpy (netlists.py) and `perf` in PATH.
$NETLISTS: the conformance suite's tests/netlist. $BASELINE: what the ledger is held against, research/audit/baseline.json unless given.
Parts, all unless named; exit 1 where one is RED:
- `builds`: each build is of the commit it is taken for, or of one whose sources are the same, and holds every program. Three builds were judged under a wrong name on 26 December.
- `words`: said.py, what a user can say about output, measures, options and analyses, 512 words in eleven formats: the same bytes, the same refusals.
- `netlists`: netlists.py, 732 decks, no byte moved and none ends otherwise. `corpus`: no verdict of corpus.py differs, better or worse.
- `coverage`: coverage.py, the 170 circuits of the coverage with their analyses as cards, the same bytes; 104 of them are in no line of the ledger.
- `ledger`: no line over 1.001 of its instructions, no count, answer or memory moved. A line that falls is named.
- `register`: a row of docs/OPTIMIZATIONS.md that is gone lay whole on approved ground (approved.txt), and one that lost a place lost it there. docs/optimizations.py agrees.
- `guards`: no guard is gone or silent: the checks of the hot path by name, also those that are known to fail, for one whose function has another name fails like before; the pairs of
  machine code; the ledger's lines. One that is gone is a fault unless a row that names it is marked as taken out in the same branch, and `no loop of` always is.
- `style`: tools/check_style.py; code lines before and after, as README.md counts them.
Then, for the eye and never RED, what a user or a caller could reach and no longer can: texts, public names and tests that are gone.
"""
import collections
import fnmatch
import json
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
OWN = os.path.dirname(os.path.dirname(HERE))
ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, check=True).stdout.strip()
PROGRAMS = ("circuit-spice", "circuit-core", "circuit-core-bench", "circuit-core-calibrate", "circuit-core-hotpath", "vs-driver")
OVER, UNDER = 1.001, 0.999
SOURCES = ("src", "models", "*.zig", "*.zon", ":!tests")
PARTS = ("builds", "style", "register", "guards", "words", "netlists", "corpus", "coverage", "ledger", "reach")
ANSWERS = []  # a part that runs decks says of how many both programs gave an answer, for two that both refuse a deck agree as well


def git(*words):
    return subprocess.run(["git", "-C", ROOT, *words], capture_output=True, text=True, check=True).stdout


def files_at(commit, *places):
    return {path: git("show", f"{commit}:{path}") for path in git("ls-tree", "-r", "--name-only", commit, *places).split("\n") if path.endswith((".zig", ".zon", ".md", ".tsv", ".py"))}


def code_lines(text, is_suite):
    """As README.md counts: a file of `src` up to its first test, one of `tests` whole, without empty lines and comments."""
    lines = text.split("\n")
    end = len(lines) if is_suite else next((at for at, line in enumerate(lines) if re.match(r'test[ "{]', line)), len(lines))
    return sum(1 for line in lines[:end] if line.strip() and not line.lstrip().startswith("//"))


def builds(before, after, base, branch):
    for build, wanted in ((before, base), (after, branch)):
        has = open(os.path.join(build, "commit")).read().split()[0]
        moved = git("diff", "--name-only", has, wanted, "--", *SOURCES).split()
        if moved:
            yield f"{build} is of {has[:12]}, and {len(moved)} files that a program is made of are others in {wanted}: {' '.join(moved[:4])}"
        # The ledger holds the new one against a file, so the old one's driver is not asked.
        yield from (f"{build} has no {name}" for name in PROGRAMS if not (build == before and name == "vs-driver") and not os.path.exists(os.path.join(build, "bin", name)))


def style(before, after, base, branch):
    done = subprocess.run([sys.executable, "tools/check_style.py", "src", "tests", "bench", "tools", "build", "build.zig"], cwd=ROOT, capture_output=True, text=True)
    if done.returncode:
        yield done.stdout[-600:]
    for place in ("src", "tests"):
        was, now = (sum(code_lines(text, place == "tests") for path, text in files_at(commit, place).items() if path.endswith(".zig")) for commit in (base, branch))
        print(f"   {place}: {was:,} code lines before, {now:,} after, {now - was:+,}")


def rows_of(page):
    """Name to the places of a row, (path, name or nothing): the third column of docs/OPTIMIZATIONS.md."""
    found = {}
    for line in page.split("\n"):
        cells = [cell.strip() for cell in re.split(r"(?<!\\)\|", line.strip())[1:-1]]
        if len(cells) == 6 and not cells[0].startswith(("---", "Name (")):
            places = set()
            for part in cells[2].split(";"):
                path = re.search(r"`([\w./*-]+\.(?:zig|py|zon|sh|c|h))`", part)
                if path:
                    names = [name.strip(" `") for name in part[path.end():].lstrip(": ").split(",") if name.strip(" `")]
                    places |= {(path[1], name) for name in names} or {(path[1], "")}
            found[cells[0]] = (places, cells[2], cells[5])
    return found


def approved():
    """Two questions: may a place go, and may a row go whatever its places are."""
    ground, kept, named = [], [], []
    for line in open(os.path.join(HERE, "approved.txt"), encoding="utf-8"):
        line = line.split("#")[0].strip()
        if line.startswith("row "):
            named.append(line.removeprefix("row "))
        elif line:
            path, _, names = line.removeprefix("keep ").partition(":")
            (kept if line.startswith("keep ") else ground).append((path.strip(), {name.strip() for name in names.split(",") if name.strip()}))
    held = lambda sets, path, name: any(fnmatch.fnmatch(path, pattern) and (not names or name in names) for pattern, names in sets)
    return lambda path, name: held(ground, path, name) and not held(kept, path, name), lambda row: any(row.startswith(name) for name in named)


def is_out(name, now):
    """Whether a row was taken out: marked so, or gone."""
    return name not in now or "taken out by" in now[name][1]


def register(before, after, base, branch):
    done = subprocess.run([sys.executable, "docs/optimizations.py"], cwd=ROOT, capture_output=True, text=True)
    if done.returncode:
        yield done.stdout[-600:]
    may_go, row_may_go = approved()
    was, now = (rows_of(git("show", f"{commit}:docs/OPTIMIZATIONS.md")) for commit in (base, branch))
    everywhere = "\n".join(files_at(branch, "src").values())
    for name, (places, *_) in was.items():
        if is_out(name, was) and is_out(name, now):
            continue
        gone = is_out(name, now)
        if name not in now:
            yield f"the row \"{name}\" is deleted: it stays, marked `taken out by <who>, <date>: <number>`"
        lost = places if gone else places - now[name][0]
        stray = [] if gone and row_may_go(name) else sorted(f"{path}: {what}" for path, what in lost if not may_go(path, what))
        if gone:
            print(f"   gone: {name}")
        if gone and stray:
            yield f"the row \"{name}\" is gone, and these of its places are on no approved ground: {'; '.join(stray)}"
        elif stray:
            # A move or a new name is allowed, a loss is not: what has a new place under its old name is a move.
            unmoved = [place for place in stray if not re.search(rf"\b(fn|const|var) {re.escape(place.split(': ')[1])}\b" if ": " in place and place.split(": ")[1] else "^$", everywhere)]
            print(f"   changed: {name}: {'; '.join(stray)}")
            if unmoved:
                yield f"the row \"{name}\" lost {'; '.join(unmoved)}, which is defined nowhere in src: named anew or gone?"
    print(f"   {len(was)} rows before, {len(now)} after")


def hot_checks(build, commit):
    """The hot path's checks by name: whether each passes, and what it saw."""
    with tempfile.TemporaryDirectory() as folder:
        for path, text in files_at(commit, "tools/hotpath").items():
            open(os.path.join(folder, os.path.basename(path)), "w").write(text)
        known = os.path.join(folder, "known.txt")
        open(known, "w").write(git("show", f"{commit}:tools/hotpath/known.txt"))
        done = subprocess.run([sys.executable, "-B", os.path.join(folder, "gate.py"), os.path.join(build, "bin", "circuit-core-hotpath"), known, "report"], capture_output=True, text=True)
        said = done.stdout
        if done.returncode not in (0, 1) or "Traceback" in done.stderr:
            raise SystemExit(f"the hot path's gate broke off on {build}: {done.stderr[-400:]}")
    return {found[2]: (found[1] == "pass", found[3]) for found in re.finditer(r"(?m)^(pass|FAIL) (\S+) # (.*)$", said)}


def is_the_machine(before, after, name):
    """Whether a page fault behind the first run is no fault of the branch: in one of five rounds its program is clean, or the base's, asked right behind it, faults as well.
    Where no huge page is free the kernel moves pages under a program that runs: 3,700 faults at the start for 96, and some at every run, by main's own program on 26 December."""
    def is_clean(build):
        said = subprocess.run([os.path.join(build, "bin", "circuit-core-hotpath"), *name.split("/")[1:], "repeats=6"], capture_output=True, text=True).stdout
        faults = [int(found) for found in re.findall(r"\bfaults=(\d+)", said)]
        if len(faults) < 2:
            raise SystemExit(f"{build}: the hot path's program does not run {name}, which would excuse the other")
        return not any(faults[1:])
    return any(is_clean(after) or not is_clean(before) for _ in range(5))


def guards(before, after, base, branch):
    rows = rows_of(git("show", f"{base}:docs/OPTIMIZATIONS.md"))
    now_rows = rows_of(git("show", f"{branch}:docs/OPTIMIZATIONS.md"))
    freed = " ".join(guard for name, (_, _, guard) in rows.items() if is_out(name, now_rows))
    # A width is named in the register without its kind, `matrix_apply`; all else by its whole name.
    is_freed = lambda name: re.search(rf"(?<![\w/]){re.escape(name.removeprefix('width/'))}(?![\w/])", freed)

    def lost(kind, was, now):
        for name in sorted(was - now):
            print(f"   gone, {kind}: {name}")
            if not is_freed(name):
                yield f"the guard {name} ({kind}) is gone, and no row that went names it"
        for name in sorted(now - was):
            print(f"   new, {kind}: {name}")
    with ThreadPoolExecutor(2) as pool:
        was, now = pool.map(hot_checks, (before, after), (base, branch))
    if not was or not now:
        yield "the hot path's gate says nothing"
    yield from lost("hot path", was.keys(), now.keys())
    for name in sorted(was.keys() & now.keys()):
        if was[name][0] and not now[name][0] and not (name.startswith("faults/") and is_the_machine(before, after, name)):
            yield f"{name} passed and fails: {now[name][1]}"
    for name, (_, seen) in sorted(now.items()):
        if seen.startswith("no loop of") and not is_freed(name):
            yield f"{name} is silent, known to fail or not: {seen}"
    pairs = lambda commit: set(re.findall(r'"(\w+)=[A-Z]+"', re.search(r"\.codegen_pairs = \.\{(.*?)\n    \},", git("show", f"{commit}:build/modules.zon"), re.S)[1]))
    yield from lost("machine code", pairs(base), pairs(branch))
    ledger = lambda commit: {line.split("\t")[0] for line in git("show", f"{commit}:research/audit/ledger.tsv").split("\n") if line and not line.startswith("#")}
    yield from lost("ledger's line", ledger(base), ledger(branch))
    print(f"   {len(was)} checks of the hot path before, {len(now)} after")


def netlists(before, after, base, branch):
    named = [os.environ["NETLISTS"]] if "NETLISTS" in os.environ else []
    if not named:
        yield "$NETLISTS is not set: 265 of the 732 decks are the conformance suite's"
    programs = {"BEFORE": os.path.join(before, "bin", "circuit-spice"), "OURS": os.path.join(after, "bin", "circuit-spice")}
    done = subprocess.run([sys.executable, "-B", "research/stranger/transient/netlists.py", *named], cwd=OWN, env=os.environ | programs, capture_output=True, text=True)
    print("   " + "\n   ".join(done.stdout.strip().split("\n")[-2:]))
    counted = re.search(r"(\d+) netlists; (.*)\n(\d+) faults", done.stdout)
    if counted:
        whole = sum(int(number) for number in re.findall(r"(\d+) ends -> ends", counted[2]))
        ANSWERS.append(f"netlists {whole} compared, {counted[3]} other, {int(counted[1]) - whole} without an answer")
    if done.returncode or not counted:
        yield "\n".join(done.stdout.strip().split("\n")[:12]) or done.stderr[-400:] or "netlists.py says nothing"


def words(before, after, base, branch):
    programs = {"BEFORE": os.path.join(before, "bin", "circuit-spice"), "OURS": os.path.join(after, "bin", "circuit-spice")}
    done = subprocess.run([sys.executable, "-B", os.path.join(HERE, "said.py")], env=os.environ | programs, capture_output=True, text=True)
    last = done.stdout.strip().split("\n")[-1]
    print("   " + (last or done.stderr[-400:]))
    counted = re.search(r"^(\d+) runs.*?: (.*) by BEFORE; (\d+) words", last)
    if counted:
        taken = sum(int(number) for number in re.findall(r"(\d+) taken", counted[2]))
        ANSWERS.append(f"words {taken} compared, {counted[3]} other, {int(counted[1]) - taken} without an answer")
    if done.returncode or not counted:
        yield done.stdout[:1500] or done.stderr[-400:] or "said.py says nothing"


def corpus(before, after, base, branch):
    if "NETLISTS" not in os.environ:
        yield "$NETLISTS is not set"
        return
    with tempfile.TemporaryDirectory() as folder:
        tables = []
        for at, build in enumerate((before, after)):
            table = os.path.join(folder, f"{at}.tsv")
            done = subprocess.run([sys.executable, "-I", "research/frontend/corpus.py", os.path.join(build, "bin", "circuit-spice"), os.environ["NETLISTS"], f"out={table}"], cwd=OWN, capture_output=True, text=True)
            tables.append(open(table).read().split("\n") if os.path.exists(table) else [])
            if done.returncode not in (0, 1) or "Traceback" in done.stderr:
                yield f"corpus.py broke off on {build}: {done.stderr[-400:]}"
    if not tables[0] or not tables[1]:
        yield "corpus.py wrote no verdicts"
        return
    names = [sorted(line.split("\t")[1] for line in table if "\t" in line) for table in tables]
    if names[0] != names[1]:
        yield f"corpus.py judged {len(names[0])} decks of the one and {len(names[1])} of the other"
    moved = sorted(set(tables[1]) - set(tables[0]))
    print(f"   {len(tables[0]) - 1} verdicts, {len(moved)} other")
    silent = sum(line.startswith("refused") for line in tables[0])
    ANSWERS.append(f"corpus {len(tables[0]) - 1 - silent} compared, {len(moved)} other, {silent} refused")
    yield from (f"another verdict: {line[:200]}" for line in moved[:12])


def coverage(before, after, base, branch):
    programs = {"BEFORE": os.path.join(before, "bin", "circuit-spice"), "OURS": os.path.join(after, "bin", "circuit-spice")}
    done = subprocess.run([sys.executable, "-B", os.path.join(HERE, "coverage.py")], env=os.environ | programs, capture_output=True, text=True)
    last = done.stdout.strip().split("\n")[-1]
    print("   " + (last or done.stderr[-400:]))
    ANSWERS.append("coverage " + last.partition(": ")[2])
    if done.returncode or "compared whole" not in last:
        yield done.stdout[:1500] or done.stderr[-400:] or "coverage.py says nothing"


def ledger(before, after, base, branch):
    baseline = os.path.abspath(os.environ.get("BASELINE", os.path.join(OWN, "research/audit/baseline.json")))
    with tempfile.TemporaryDirectory() as folder:
        record = os.path.join(folder, "after.json")
        with open(record, "w") as file:
            done = subprocess.run([sys.executable, "-B", "research/audit/ledger.py", "record", after], cwd=OWN, stdout=file, stderr=subprocess.PIPE, text=True)
        if done.returncode:
            yield f"the ledger ran not: {done.stderr[-400:]}"
            return
        was, now = json.load(open(baseline)), json.load(open(record))
        both = sorted(was["lines"].keys() & now["lines"].keys())
        # Named, for with one line that the baseline has not `counts` ends with "no judgement" and judges none: three heads had a yes that way on 26 December.
        done = subprocess.run([sys.executable, "-B", "research/audit/ledger.py", "counts", baseline, record, *both], cwd=OWN, capture_output=True, text=True)
        told = done.stdout
    judged = re.search(r"(?m)^(\d+) red of (\d+) lines$", told)
    print(f"   against {was['commit'][:8]}, {len(now['lines'])} lines ran, {judged[2] if judged else 'none'} judged")
    if not judged or int(judged[2]) != len(both):
        yield f"`counts` did not judge {len(both)} lines: {(done.stderr or told)[-400:]}"
    yield from (f"{name} has no baseline, nothing is said of it" for name in sorted(now["lines"].keys() - was["lines"].keys()))
    ANSWERS.append(f"ledger {len(both)} compared, {sum('answers ' in line and ' to ' in line for line in told.split(chr(10)) if line.startswith('RED'))} other")
    yield from (line[:300] for line in told.split("\n") if line.startswith("RED") and re.search(r"answers \w+ to|memory| to ", line))
    for name in sorted(was["lines"].keys() - now["lines"].keys()):
        yield f"{name} did not run"
    for name, line in now["lines"].items():
        old = was["lines"].get(name, {}).get("instructions")
        share = line["instructions"] / old if old and line["instructions"] else 1
        if share > OVER:
            yield f"{name} takes {share:.4f} of its instructions"
        elif share < UNDER:
            print(f"   falls: {name} to {share:.4f}")


def reach(before, after, base, branch):
    """What is gone and could be reached: for the eye."""
    was, now = files_at(base, "src", "tools"), files_at(branch, "src", "tools")
    drop = lambda files: {path: re.split(r'(?m)^(?:// ---- tests ----|test ")', text)[0] for path, text in files.items() if path.endswith(".zig")}
    was, now = drop(was), drop(now)
    texts = lambda files: {text for source in files.values() for text in re.findall(r'"((?:[^"\\\n]|\\.){3,})"', re.sub(r"(?m)^\s*//.*$", "", source))}
    names = lambda files: {f"{path}: {name}" for path, source in files.items() for name in re.findall(r"(?m)^\s*pub (?:inline )?(?:fn|const|var) (\w+)", source)}
    everywhere = "\n".join(now.values())
    gone = sorted(texts(was) - texts(now))
    print(f"   texts gone: {len(gone)}")
    print("".join(f"      \"{text[:150]}\"\n" for text in gone), end="")
    gone = sorted(name for name in names(was) - names(now) if not re.search(rf"\bpub (?:inline )?(?:fn|const|var) {name.split(': ')[1]}\b", everywhere))
    print(f"   public names gone, not moved: {len(gone)}")
    print("".join(f"      {name}\n" for name in gone), end="")
    tests = lambda commit: collections.Counter(name for source in files_at(commit, "src", "tests").values() for name in re.findall(r'(?m)^test "(.*)" \{', source))
    gone = tests(base) - tests(branch)
    print(f"   tests gone: {sum(gone.values())}")
    print("".join(f"      {name[:150]}\n" for name in sorted(gone)), end="")
    return iter(())


def main():
    if len(sys.argv) < 5 or set(sys.argv[5:]) - set(PARTS):
        sys.exit(__doc__)
    if git("rev-parse", "HEAD") != git("rev-parse", sys.argv[4]) or git("status", "--porcelain", "--untracked-files=no"):
        sys.exit(f"{ROOT} does not stand on {sys.argv[4]}, clean: the checks that read files would judge another tree")
    given = [os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2]), *sys.argv[3:5]]
    print(f"{sys.argv[4]} ({git('rev-parse', '--short', sys.argv[4]).strip()}) against {sys.argv[3]} ({git('rev-parse', '--short', sys.argv[3]).strip()})")
    for word, build in zip(("before", "after"), given):
        named = os.path.join(build, "commit")
        print(f"{word}: {open(named).read().strip() if os.path.exists(named) else 'NO FILE commit'} in {build}")
    red = []
    for part in sys.argv[5:] or PARTS:
        print(f"-- {part}", flush=True)
        for fault in globals()[part](*given):
            red.append(part)
            print(f"   RED {fault}", flush=True)
    counted = collections.Counter(red)
    print("== answers on both sides: " + "; ".join(ANSWERS or ["none asked"]))
    print("== " + ("nothing RED" if not red else ", ".join(f"{part} {number} RED" for part, number in counted.items())))
    return bool(red)


if __name__ == "__main__":
    sys.exit(main())
