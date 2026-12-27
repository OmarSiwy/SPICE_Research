"""What the final measurement (final.py) goes by and what needs no clock: made before it, beside other work, through busy.sh. Each step goes on where it was stopped.

    python3 before.py typed              every circuit of the coverage table once as a user types it, by $FINAL: whether it ends whole, and in which words not
    python3 before.py ask                ngspice, once more, on the circuits that it did not end in the old records: serial, KLU and Sparse, `LONGEST` seconds each
    python3 before.py careful [row]...   the careful run that judges a headline (and any circuit whose deck decks.py wrote): by ngspice, and by ours at a tenth of its tolerance in steps of a quarter, finer until
                                         the two lie within `AGREE` of each other. At one setting they would agree and prove little: both choose their steps by one rule, and on 1,000 FinFETs as they come they lie 4e-4 apart and both 0.15 off
    python3 before.py settings [row]...  for a headline whose delay is over 1% off as typed: per side the setting with the fewest instructions, on one thread, that brings it within that of the careful run
    python3 before.py race [row]...      ngspice's serial settings by their instructions: what takes over `FAR` times the least is not worth a place in the window
    python3 before.py nodes [row]...     every node, and not the saved ones alone, of ours and of ngspice at tight tolerances: where a transient starts (its operating point) and where it ends, and an operating point itself;
                                         circuits of up to 10,000 nodes. The judge sees the saved nodes, so a fault beside them is found here or nowhere
All of it goes into $FINAL_OUT. A circuit that is held out is named where it differs, and nothing it says is shown."""
import json
import os
import re
import struct
import subprocess
import sys
import tempfile

import final
from final import OUT, ROWS, coverage, kept

HELD = {c["name"] for c in coverage.CIRCUITS if c["held out"] == "holdout"}
NODES, FAULT = 10_000, 5e-3  # volts; what the table's rule allows an operating point
# Options and the part of ngspice's own longest step (the print step, or a fiftieth of the run) that no step may pass.
LEVELS = (("reltol=1e-5 vntol=1e-8 abstol=1e-14 chgtol=1e-16 trtol=1", 10), ("reltol=1e-6 vntol=1e-8 abstol=1e-14 chgtol=1e-17 trtol=1", 40), ("reltol=1e-6 vntol=1e-8 abstol=1e-14 chgtol=1e-17 trtol=1", 160),
          ("reltol=1e-5 vntol=1e-7 trtol=1", 40), ("reltol=1e-4 vntol=1e-7 trtol=1", 40))


def folder():
    return tempfile.TemporaryDirectory(dir="/dev/shm", prefix="before.")


def put(name, what):
    os.makedirs(os.path.dirname(f"{OUT}/{name}.json"), exist_ok=True)
    with open(f"{OUT}/{name}.part", "w") as file:
        json.dump(what, file, indent=None if name.startswith("careful/") else 1)
    os.replace(f"{OUT}/{name}.part", f"{OUT}/{name}.json")


def tried(row, way, path, text=None, limit=final.LONGEST):
    """One run: (seconds, its answer's columns), or (words, None) where there is no whole answer. `text` stands in for the deck as the way writes it."""
    with folder() as where:
        if text:
            os.makedirs(f"{where}/{way}/data")
            open(f"{where}/{way}/deck.cir", "w").write(text)
        try:
            found, answer = final.once(row, way, where, path, limit)
        except SystemExit as fault:
            return " ".join(str(fault).split())[-400:], None
        return (f"no end in {limit} s", None) if found.get("over") else (found["seconds"], final.raw(answer))


def typed():
    found = kept("typed")
    for name in sorted(final.records(), key=lambda n: os.path.getsize(final.deck_path(n) or "/dev/null")):
        if name in found or not final.deck_path(name):
            continue
        said, answer = tried(name, "typed", final.deck_path(name))
        found[name] = ["whole", said] if answer else [said, None]
        put("typed", found)
        if not answer:
            print(name, "is held out and does not end whole" if name.split(".")[0] in HELD else said, flush=True)
    print(f"{len(found)} asked, {sum(said == 'whole' for said, _ in found.values())} whole")


def ask():
    found = kept("asked")
    for name, record in final.records().items():
        path = final.deck_path(name)
        if not path or {"n1", "s1"} <= found.get(name, {}).keys() or any(v.get("whole") and v.get("seconds") for v in record["ngspice"].values()):
            continue
        found[name] = found.get(name, {}) | {way: tried(name, way, path)[0] for way in ("n1", "s1")}
        put("asked", found)
        print(name, {way: said if isinstance(said, float) else "no whole answer" for way, said in found[name].items()}, flush=True)


def careful(row):
    path, name = (ROWS[row][1] if row in ROWS else final.deck_path(row)), "careful/" + row
    own, kind = kept(name), final.asked_of(path).split()[0]
    if own.get("agree") is not None and own["agree"] <= final.AGREE:
        return print(f"{row}: there already", flush=True)
    for options, part in LEVELS:
        if own.get("options") == options and own.get("part", 10) == part and "agree" not in own:  # ngspice's half is made
            theirs, took = own["rows"], own["seconds"]
        else:
            took, answer = tried(row, "n1", path, final.finer(path, "n1", options, part), 6 * 3600)
            if not answer:
                print(f"{row}, a {part}th: ngspice: {took}", flush=True)
                continue
            theirs = final.rows_of(path, answer)
        mine, answer = tried(row, "t4", path, final.finer(path, "t4", re.sub(r"reltol=1e-(\d)", lambda m: f"reltol=1e-{int(m[1]) + 1}", options), 4 * part), 6 * 3600)
        if not answer:
            print(f"{row}, a {part}th: ours: {mine}", flush=True)
            continue
        apart = coverage.apart(kind, final.rows_of(path, answer), theirs)
        best = {"rows": theirs, "options": options, "part": part, "seconds": took, "agree": apart and apart[1], "most": apart and apart[0]}
        if apart and (own.get("agree") is None or apart[1] < own["agree"]):
            own = best
            put(name, own)
        print(f"{row}, a {part}th: ngspice {took:.0f} s and {len(theirs)} points, ours {mine:.0f} s; {apart} apart", flush=True)
        if apart and apart[1] <= final.AGREE:
            return
    sys.exit(f"{row}: the two careful runs do not agree within {final.AGREE}: not to be compared")


def counted(way, path, row, text, limit):
    """Millions of user instructions of one run on one thread, its seconds and its rows; words and None where it has no whole answer within `limit` seconds."""
    sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../audit"))
    import ledger
    with folder() as where:
        words, _, start = final.call(row, way, path)
        open(where + "/deck.cir", "w").write(text)
        open(where + "/.spiceinit", "w").write(start)
        program = final.NG if way in final.SETTINGS else final.FINAL + "/bin/circuit-spice"
        try:
            done = subprocess.run([ledger.tool("perf"), "stat", "-x,", "-o", "stat", "-e", "instructions:u,task-clock:u", program, *words[1:]], cwd=where, capture_output=True, text=True, errors="replace", timeout=limit, env={"HOME": where, "XDG_DATA_HOME": where, "PATH": "/usr/bin"})
        except subprocess.TimeoutExpired:
            return f"stopped at {limit:.0f} s", None, None
        answer = where + ("/n.raw" if way in final.SETTINGS else "/o.raw")
        if done.returncode or not os.path.exists(answer):
            return " ".join((done.stdout + done.stderr).split())[-200:] or "no answer", None, None
        count, clock = (float(re.search(rf"(?m)^([\d.]+),[^,]*,{what}", open(where + "/stat").read())[1]) for what in ("instructions", "task-clock"))
        return count / 1e6, clock / 1e3, final.rows_of(path, final.raw(answer))


def settings(rows):
    found = kept("settings")
    for row in rows or [row.removesuffix(final.RIGHT) for row in ROWS if row.endswith(final.RIGHT)]:
        path, truth = ROWS[row][1], kept("careful/" + row)
        if truth.get("agree") is None or truth["agree"] > final.AGREE:
            sys.exit(f"{row}: no careful run to go by")
        found[row] = {}
        for side, way in (("ours", "t1"), ("ngspice", "n1")):
            best, tries = None, []
            for trtol in ("", " trtol=1"):
                for reltol in ("1e-3", "3e-4", "1e-4", "3e-5", "1e-5"):
                    for part in (1, 2, 3, 4, 6, 10, 20):
                        count, clock, answer = counted(way, path, row, final.finer(path, way, f"reltol={reltol}{trtol}", part), None if best is None else 2 * best["seconds"] + 5)
                        off = final.late(answer, truth["rows"]) if answer else None
                        tries.append([reltol + trtol, part, round(count) if answer else count, off and round(100 * off[0], 3)])
                        if best and answer and count >= best["instructions"]:
                            break  # finer steps cost more still
                        if off and abs(off[0]) <= final.DELAY:
                            best = {"options": f"reltol={reltol}{trtol}", "part": part, "instructions": count, "seconds": clock, "off": off[0]}
                            break
            found[row][side] = best
            print(f"{row} {side}: {best}; tried: {tries}", flush=True)
        put("settings", found)


def race(rows):
    found = kept("race")
    todo = [(row, ROWS[row][1], ("n1", "n1b", "s1")) for row in ROWS if not row.startswith("layout_rw") and not row.endswith(final.RIGHT)]
    todo += [(name, deck, ("n1", "n1b")) for name, (deck, _, ways, _) in final.circuits().items() if "n1b" in ways]
    for row, path, ways in todo:
        if rows and row not in rows or row in found:
            continue
        found[row], limit = {}, None
        for way in ways:
            count, clock, _ = counted(way, path, row, final.deck_of(path, final.SETTINGS[way][1]), limit)
            found[row][way] = count
            limit = limit or (4 * clock + 5 if clock else None)  # four times what KLU took is far enough behind
        put("race", found)
        print(row, {way: v if isinstance(v, str) else round(v) for way, v in found[row].items()}, "left out:", sorted(final.behind(row)) or "none", flush=True)


def ends(path):
    """The first and the last point of a binary raw file with one real plot: name to volts."""
    with open(path, "rb") as file:
        head = b""
        while b"Binary:\n" not in head:
            head += file.read(1 << 16)
        at = head.index(b"Binary:\n") + 8
        text = head[:at].decode()
        names = [line.split()[1].lower() for line in text.split("Variables:\n")[1].split("\n") if line.startswith("\t")]
        points = []
        for back in (False, True):
            file.seek(-8 * len(names), 2) if back else file.seek(at)
            points.append(dict(zip(names, struct.unpack(f"<{len(names)}d", file.read(8 * len(names))))))
    return points


def nodes(rows):
    found = kept("nodes")
    every = {row: ROWS[row][1] for row in ROWS if not row.startswith("layout_rw") and not row.endswith(final.RIGHT)} | {name: deck for name, (deck, *_) in final.circuits().items() if name.rsplit(".", 1)[1] in ("op", "tran")}
    for row, path in every.items():
        kind = final.asked_of(path).split()
        if rows and row not in rows or row in found or kind[0] not in ("op", "tran"):
            continue
        points = {}
        for way in ("n1", "t4"):
            with folder() as where:
                text = re.sub(r"(?m)^\.save .*$", ".save all", final.finer(path, way, LEVELS[0][0], 1))
                words, _, start = final.call(row, way, path)
                open(where + "/deck.cir", "w").write(text)
                open(where + "/.spiceinit", "w").write(start)
                try:
                    done = subprocess.run([final.NG if way == "n1" else final.FINAL + "/bin/circuit-spice", *words[1:]], cwd=where, capture_output=True, text=True, errors="replace", timeout=3600, env={"HOME": where, "XDG_DATA_HOME": where, "PATH": "/usr/bin"})
                except subprocess.TimeoutExpired:
                    points[way] = "no end in an hour"
                    continue
                answer = where + ("/n.raw" if way == "n1" else "/o.raw")
                points[way] = ends(answer) if done.returncode == 0 and os.path.exists(answer) else " ".join((done.stdout + done.stderr).split())[-300:]
        fault = next((f"{way}: {said}" for way, said in points.items() if isinstance(said, str)), None)
        if fault:
            found[row] = {"said": "no whole answer" if row.split(".")[0] in HELD else fault}
        else:
            both = sorted(n for n in points["n1"][0].keys() & points["t4"][0].keys() if n.startswith("v("))
            alone = [sum(n.startswith("v(") for n in points[a][0].keys() - points[b][0].keys()) for a, b in (("n1", "t4"), ("t4", "n1"))]
            found[row] = {"nodes": len(both), "in one alone": alone, "itself": final.swings(row)}
            for at, which in enumerate(("start", "end")):
                far = sorted(((abs(points["n1"][at][n] - points["t4"][at][n]), n) for n in both), reverse=True)
                found[row][which] = {"over": sum(v > FAULT for v, _ in far), "worst": [] if row.split(".")[0] in HELD else far[:5]}
        put("nodes", found)
        r = found[row]
        if fault or r["nodes"] > NODES or max(r["start"]["over"], 0 if r["itself"] else r["end"]["over"]) or any(r["in one alone"]):
            if row.split(".")[0] in HELD:  # its name and how many: no node, no volt, no word of it
                print(row, "held out:", "no whole answer" if fault else f"{r['start']['over']} nodes over {FAULT} V apart at the start, {r['end']['over']} at the end", flush=True)
                continue
            print(row, fault or f"{r['nodes']} nodes, {r['in one alone']} in one program alone; over {FAULT} V apart: at the start {r['start']['over']}, {r['start']['worst'][:3]}; at the end {r['end']['over']}, {r['end']['worst'][:3]}" + (" (it swings by itself)" if r["itself"] else ""), flush=True)
    whole = [r for r in found.values() if "nodes" in r]
    print(f"{len(found)} circuits, {len(whole)} compared in {sum(r['nodes'] for r in whole)} nodes; {sum(r['start']['over'] > 0 for r in whole)} differ at the start by over {FAULT} V somewhere, {sum(r['end']['over'] > 0 for r in whole if not r['itself'])} at the end that do not swing by themselves")


def main():
    what, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if what == "careful":
        for row in rest or [row for row in ROWS if not row.startswith("layout_rw") and not row.endswith(final.RIGHT)] + [name for name in final.records() if os.path.exists(final.F + name + ".cir")]:
            careful(row)
    elif what in ("race", "nodes", "settings"):
        globals()[what](rest)
    elif what in ("typed", "ask"):
        globals()[what]()
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
