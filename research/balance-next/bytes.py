#!/usr/bin/env python3
"""Two programs on every periodic deck we have: python3 bytes.py <before> <now> [threads]
The 64 decks of research/balance/decks.py by `.hb` and by `.pss`, the 14 small signals and noises of cases.py and the corpus's own. A line a deck: millions of
instructions before and now, whether the bytes and the words are the same, whether there is an answer at all. Ends with 1 where one differs. Needs numpy and perf."""
import concurrent.futures
import glob
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "balance"))
import cases  # noqa: E402
import decks  # noqa: E402

BEFORE, NOW, threads = sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "1"
PERF = shutil.which("perf") or max(glob.glob("/nix/store/*/bin/perf"), key=os.path.getmtime)
CORPUS = os.environ.get("CORPUS", "/home/omare/Documents/Projects/Ongoing/spice-work/conformance/tests/netlist")


def every():
    for name, kind, deck, tone, count in decks.every():
        yield name, f"t\n{deck}.hb {tone} {count}\n.end\n", None
        osc = " " in tone.strip()
        if not osc and "buck" not in name: yield name + " .pss", f"t\n{deck}.pss {tone} 256\n.end\n", None
    for name, kind, deck, card in cases.every(): yield name, f"t\n{deck}{card}\n.end\n", None
    for path in sorted(glob.glob(CORPUS + "/**/*", recursive=True)):
        if not path.endswith((".sp", ".cir", ".net", ".spice")) or "sized" in path: continue
        text = open(path, errors="replace").read()
        if re.search(r"(?im)^\s*\.(hb|pss|hbac|hbnoise|pac|pnoise|sn|snnoise|snac|phasenoise|envelope)", text): yield path[len(CORPUS) + 1:], None, path


def one(prog, path, out):
    told = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", out + ".c", prog, path, "out=" + out, "format=raw", "threads=" + threads], capture_output=True, text=True, timeout=1800, cwd=os.path.dirname(path))
    raw = open(out, "rb").read() if os.path.exists(out) else b""
    return int(next(l for l in open(out + ".c") if "instructions" in l).split(",")[0]), re.sub(rb"(?m)^Date:.*$", b"", raw), told.stdout + told.stderr, told.returncode


def judged(case):
    name, text, path = case
    with tempfile.TemporaryDirectory() as f:
        if path is None: path = f + "/d.cir"; open(path, "w").write(text)
        a, b = one(BEFORE, path, f + "/a"), one(NOW, path, f + "/b")
        clean = lambda t: t.replace(f + "/a", "").replace(f + "/b", "")
        return name, a[0], b[0], a[1] == b[1], clean(a[2]) == clean(b[2]) and a[3] == b[3], len(a[1]) > 300, (clean(a[2]), clean(b[2]))


if __name__ == "__main__":
    rows, off, none = [], 0, 0
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        for name, a, b, same, said, answered, words in pool.map(judged, every()):
            rows.append(b / a); off += not (same and said); none += not answered
            print(f"{name[:60]:60} {a/1e6:10.1f} {b/1e6:10.1f} {b/a:7.4f} {'same' if same else 'OTHER BYTES'} {'' if said else 'OTHER WORDS'} {'' if answered else 'no answer'}", flush=True)
            if not said: print("   A", words[0][-300:], "\n   B", words[1][-300:])
    print(f"{len(rows)} compared, {off} different, {none} without an answer; instructions {statistics.median(rows):.4f} on the median, {min(rows):.4f} to {max(rows):.4f}")
    sys.exit(off > 0)
