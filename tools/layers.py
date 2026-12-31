#!/usr/bin/env python3
"""Moves `src/` into the folders of docs/NEXT.md, point 7: the files, the imports by path, and every mention of a path that has moved. It goes out when all branches are over.

    python3 tools/layers.py            in a clean worktree; what it could not decide is printed, and nothing is committed
    python3 tools/layers.py left       changes nothing: the mentions of old paths it leaves alone, each with why; exit 1 where one should have moved

A mention moves when the path it names has moved and stands at its new place; so a second run finds nothing, and a path of ESpice or of a file long gone stays.
Left alone: patches, logs and `.txt` records, the copies in docs/research/sources/, and a path at a commit (`<commit>:src/...`).
"""
import collections
import os
import re
import subprocess
import sys

# A folder imports from those below it alone: text, session, analysis, device, solver, base.
FOLDERS = {
    "src/core": "src/base/core", "src/exec": "src/base/exec", "src/probe": "src/base/probe", "src/events": "src/base/events",
    "src/vera": "src/device/vera", "src/kernel": "src/device/kernel", "src/technique": "src/device/technique", "src/device/models": "src/device/model/models",
    "src/registry": "src/analysis/registry", "src/operating_point": "src/analysis/operating_point", "src/small_signal": "src/analysis/small_signal",
    "src/periodic": "src/analysis/periodic", "src/window": "src/analysis/window",
    "src/run": "src/session/run", "src/sched": "src/session/sched", "src/plan": "src/session/plan", "src/forecast": "src/session/forecast",
    "src/calibrate": "src/session/calibrate", "src/advise": "src/session/advise",
    "src/output": "src/text/output", "src/frontend": "src/text",
    "src/bench/circuits": "bench/circuits", "src/bench": "bench/bottleneck",
}
# The netlist reader's files. One that is not here goes to `control`, and is named.
TEXT = {
    "": "root",
    "reader/": "builtin cursor dice expression files formula index names notes number operator outline passes polynomial template walk",
    "netlist/": "behaviour calls cards coupling elaborate exchange extent joining ladder line models naming passive place ports reached source starts",
    "control/": "answers climb crew groups measure nominal options periodic plots refused runs saved search session settle spectra",
}
PLACE = {stem: folder for folder, stems in TEXT.items() for stem in stems.split()}
# What names a folder otherwise than by its path.
BESIDE = {
    "tools/check_style.py": [('os.path.relpath(d, root).split(os.sep)[:2] == ["src", "frontend"]', 'os.path.relpath(d, root).split(os.sep)[:2] == ["src", "text"] and "output" not in d.split(os.sep)')],
    "research/frontend/expressions.py": [('"src", "frontend", "expression.zig"', '"src", "text", "reader", "expression.zig"')],
    "research/audit/trial.py": [('("src/text/", "src/text/output/")', '"src/text/"')],
    "docs/research/12-planner-scheduler-and-tests.md": [("#13-scheduler-srcsched", "#13-scheduler-srcsessionsched"), ("#14-planner-srcplan", "#14-planner-srcsessionplan")],
}
RECORDS = (".patch", ".diff", ".log", ".txt")
MENTION = re.compile(r"(?<![\w-])src/(?:[\w./*-]|\{[^{}\s]*\})*")
SHORT = re.compile(r"(?<![\w/.$}-])(?:device|frontend)/\w+\.zig\b")  # a path from src/ on


def moved(path):
    """Where a path of the old tree stands in the new one; itself where it stays."""
    if match := re.fullmatch(r"src/frontend/(\w+)(\.zig)", path):
        return f"src/text/{PLACE.get(match[1], 'control/')}{match[1]}.zig"
    if match := re.fullmatch(r"src/device/(\w+\.zig)", path):
        return f"src/device/model/{match[1]}"
    for old in sorted(FOLDERS, key=len, reverse=True):
        if path == old or path.startswith(old + "/"):
            return FOLDERS[old] + path[len(old):]
    return path


def renamed(mention, there):
    """A mention in the new tree, or itself: `there` says whether a path stands there."""
    text = mention.rstrip("./")
    tail = mention[len(text):]
    if match := re.fullmatch(r"([^{}*]*)\{([^{}]*,[^{}]*)\}([^{}*]*)", text):
        places = collections.defaultdict(list)
        for name in match[2].split(","):
            new = moved(match[1] + name + match[3])
            if not there(new):
                return mention
            folder, _, file = new.rpartition("/")
            places[folder].append(file[:len(file) - len(match[3])] if match[3] else file)
        return "`, `".join(f"{folder}/{{{','.join(names)}}}{match[3]}" if len(names) > 1 else f"{folder}/{names[0]}{match[3]}" for folder, names in places.items()) + tail
    if match := re.match(r"([^{*]*)/([^/{*]*[{*].*)", text):
        new = moved(match[1])
        return f"{new}/{match[2]}{tail}" if there(new) else mention
    new = moved(text)
    return new + tail if there(new) else mention


def rewritten(path, text, there, left):
    """A file's text with its mentions moved; what stays though its path has moved goes to `left`."""
    def one(match):
        old = match[0]
        new = renamed(old, there)
        if new == old:
            return old
        before = text[text.rfind("\n", 0, match.start()) + 1:match.start()]
        if re.search(r"\b[0-9a-f]{7,40}:$|\b9578555 \(`$", before) or before in (f"| `{old}` | `", f"| `{new}` | `"):  # a row of PROVENANCE.md: ours beside ESpice's
            left.append((path, old, "at a commit, or ESpice's"))
            return old
        return new

    def short(match):
        new = renamed("src/" + match[0], there)
        if new == "src/" + match[0] or 'import("' == text[match.start() - 8:match.start()]:
            return match[0]
        if os.path.exists("tests/" + match[0]):
            left.append((path, match[0], "it may be a suite's"))
            return match[0]
        return new.removeprefix("src/")

    text = re.sub(r"git diff ([0-9a-f]{7,40}) HEAD -- (src/[\w./]+)", r"git diff \1:\2 HEAD:\2", text)
    text = MENTION.sub(one, text)
    return text if path == "build/modules.zon" else SHORT.sub(short, text)


def main():
    asked = sys.argv[1:] == ["left"]
    if sys.argv[1:] and not asked:
        sys.exit(__doc__)
    git = lambda *words: subprocess.run(["git", *words], check=True, capture_output=True, text=True).stdout
    os.chdir(git("rev-parse", "--show-toplevel").strip())
    if not asked and git("status", "--porcelain", "--untracked-files=no"):
        sys.exit("commit first: the move is a commit of its own")
    files = [file for file in git("ls-files", "-z").split("\0") if file and os.path.isfile(file) and not os.path.islink(file)]
    new = {file: moved(file) for file in files}
    clash = [f"{file} -> {to}" for file, to in new.items() if to != file and to in new]
    if clash:
        sys.exit("already there: " + ", ".join(clash))
    for file in files:
        if file.startswith("src/frontend/") and file.endswith(".zig") and os.path.basename(file)[:-4] not in PLACE:
            print(f"{file} is not in the table: it goes to {new[file]}; look whether something below imports it")
    stands = {to[:k] for to in new.values() for k in [*(at.start() for at in re.finditer("/", to)), len(to)]}
    left, changed = [], 0
    for file in files:
        if file == "tools/layers.py":
            continue
        data = open(file, "rb").read()
        if b"\0" in data[:8192] or b"/" not in data:
            continue
        try:
            text = data.decode()
        except UnicodeDecodeError:
            continue
        if file.endswith(RECORDS) or file.startswith(("docs/research/sources/", "research/src-layers/")):
            left += [(file, old, "a record") for old in MENTION.findall(text) if renamed(old, stands.__contains__) != old]
            continue
        after = rewritten(file, text, stands.__contains__, left)
        for was, now in BESIDE.get(file, []):
            after = after.replace(was, now)
        if file.endswith(".zig"):
            def imported(match, folder=os.path.dirname(file), to=os.path.dirname(new[file])):
                old = os.path.normpath(os.path.join(folder, match[1]))
                return f'@import("{os.path.relpath(new[old], to)}")' if old in new else match[0]
            after = re.sub(r'@import\("([^"]+\.zi?[go]n?)"\)', imported, after)
        if after != text:
            changed += 1
            if asked:
                print(f"{file}: has a mention that should have moved")
            else:
                open(file, "w").write(after)
    if asked:
        print("\n".join(f"{n:4} {why}: {file}" for (file, why), n in sorted(collections.Counter((file, why) for file, _, why in left).items())))
        sys.exit(bool(changed))
    moves = [(old, to) for old, to in new.items() if old != to]
    for old, to in moves:
        os.makedirs(os.path.dirname(to), exist_ok=True)
        os.rename(old, to)
        while not os.listdir(old := os.path.dirname(old)):
            os.rmdir(old)
    git("add", "--update")
    if moves:
        git("add", "--", *(to for _, to in moves))
    print(f"{len(moves)} files moved, the text of {changed} changed, {len(left)} mentions left alone (`tools/layers.py left`)")


if __name__ == "__main__":
    main()
