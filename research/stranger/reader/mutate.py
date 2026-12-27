"""The conformance suite's netlists and my own of edges.py, each broken in small ways drawn at random: a word gone, doubled, swapped with its neighbour, in capitals, run into the next, a line cut, joined, split by a `+`, doubled, moved, a comment put in, quotes, brackets, commas, blanks and
signs put in or taken out, a digit or a unit changed. Some stay right, most become wrong; on both the two programs must say the same: exit code, stdout, stderr, files. OURS=<circuit-spice> BEFORE=<circuit-spice> NETLISTS=<the conformance suite's tests/netlist> [KEEP=<folder for the decks that differ>] mutate.py <how many of each> [run]         `check` reads and builds alone; with `run` every deck that BEFORE takes is run too, 4 s of the processor each; where one alone is late on a full machine both run again with 60."""
import collections, os, random, re, resource, subprocess, sys, tempfile, glob
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import edges
P = [os.environ["OURS"], os.environ["BEFORE"]]; S = os.environ["NETLISTS"]; KEEP = os.environ.get("KEEP", tempfile.gettempdir())
def words(line): return re.split(r"(\s+)", line)
def mutate(text, r):
    L = text.split("\n"); said = []
    for _ in range(r.choice((1, 1, 1, 2, 3))):
        if len(L) < 2: break
        k = r.choice([i for i, l in enumerate(L) if i and l.strip() and not l.startswith("*")] or [0]); l = L[k]; w = words(l); real = [i for i, x in enumerate(w) if x.strip()]; i = r.choice(real or [0]); at = r.randrange(len(l) + 1); kind = r.randrange(26); said.append(f"{kind}@{k + 1}")
        if not real: L[k] = r.choice(("+", "r9 a 0 1k", ".op")); continue
        if kind == 0: w[i] = ""; L[k] = "".join(w)
        elif kind == 1: w[i] = w[i] + " " + w[i]; L[k] = "".join(w)
        elif kind == 2 and len(real) > 1: j = real[real.index(i) - 1]; w[i], w[j] = w[j], w[i]; L[k] = "".join(w)
        elif kind == 3: L[k] = r.choice((l.upper(), l.lower(), l.swapcase()))
        elif kind == 4 and i + 1 < len(w): w[i + 1] = ""; L[k] = "".join(w)
        elif kind == 5: L[k] = l[:at]
        elif kind == 6: L[k:k + 1] = [l[:at], r.choice(("+", "+ ", " + ", "+\t")) + l[at:]]
        elif kind == 7 and i > 0: L[k:k + 1] = ["".join(w[:i]), r.choice(("", "* c", "$ c", "+")) , "+ " + "".join(w[i:])]
        elif kind == 8: L[k:k + 1] = [l, l]
        elif kind == 9: j = r.randrange(1, max(2, len(L))); L.insert(j, L.pop(k))
        elif kind == 10: L[k] = l[:at] + r.choice((" $ x", " ; x", "$x", ";x", " * x", " // x", "//", "#")) + l[at:]
        elif kind == 11: L[k] = l[:at] + r.choice("'\"(){}[]=,;:*/+-!@%^&|~<>?\\ \t.0kme_$#") + l[at:]
        elif kind == 12 and l: L[k] = l[:max(0, at - 1)] + l[at:]
        elif kind == 13: L[k] = re.sub(r"[(){}'\"]", lambda m: "" if r.random() < .5 else m[0], l)
        elif kind == 14: L[k] = l.replace("=", r.choice((" = ", "= ", " =", "==", " ")))
        elif kind == 15: L[k] = l.replace(" ", r.choice(("  ", "\t", ",", ", ")))
        elif kind == 16: L[k] = re.sub(r"\d+", lambda m: r.choice(("0", "-1", "1e400", m[0] + "k", m[0] + "e", m[0] + ".5", "", m[0] * 2)) if r.random() < .4 else m[0], l)
        elif kind == 17: w[i] = r.choice(("nosuch", "0", "dc", "tran", "{x}", "'1'", "=", "vdd", "1k", "par('1')", "v(a)", "ac", "m", ".op", "*", "+", "a=1", "a b=2")); L[k] = "".join(w)
        elif kind == 18: L.insert(k, r.choice((".if (0)", ".if (1)", ".else", ".endif", ".ends", ".end", ".subckt q a", ".param x=1", ".param", ".endl", ".lib q", ".control", ".endc", ".op", "", "+", "+ 1", "garbage", ".temp 50", ".options foo", ".global a", ".include nosuch")))
        elif kind == 19: del L[k]
        elif kind == 20: L[k] = (" " if r.random() < .5 else "\t") + l
        elif kind == 21: L[k] = l + r.choice((" ", "\t", "\r", " foo", " foo=1", " 1", " )", " =", ",", " +", " \\\\", " \\"))
        elif kind == 22: w[i] = r.choice(("'%s'", "\"%s\"", "{%s}", "(%s)", "%s,", "-%s", "+%s", ".%s", "%s.", "%s%s", "%s=")).replace("%s", w[i]); L[k] = "".join(w)
        elif kind == 23: w[i] = w[i][:-1]; L[k] = "".join(w)
        elif kind == 24: w[i] = w[i][::-1]; L[k] = "".join(w)
        else: L[k] = "".join(w[::-1])
    return "\n".join(L), " ".join(said)
def run(p, text, name, mode, seconds=4):
    def bound(): resource.setrlimit(resource.RLIMIT_CPU, (seconds, seconds)); resource.setrlimit(resource.RLIMIT_AS, (4 << 30, 4 << 30))
    place = os.path.dirname(name) if name.startswith("/") else None
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        if place:
            for x in os.listdir(place):
                if not x.endswith((".sp", ".json")): os.symlink(os.path.join(place, x), os.path.join(f, x))
        else:
            for n, t in edges.D[name][1].items(): open(f"{f}/{n}", "w").write(t)
        had = set(os.listdir(f)); open(f"{f}/d.sp", "wb").write(text.encode("utf-8", "surrogateescape")); q = subprocess.run([p] + (["check", "d.sp"] if mode == "check" else ["d.sp", "out=o.data", "threads=1"]), cwd=f, capture_output=True, preexec_fn=bound)
        if q.returncode in (-9, -24): return "late", b"", b"", {}
        return q.returncode, re.sub(rb"(?m)^(about|between|up to) .*$", b"", q.stdout), q.stderr, {n: open(f"{f}/{n}", "rb").read() for n in sorted(os.listdir(f)) if n not in had and n != "d.sp"}
def main():
    n = int(sys.argv[1]); also = "run" in sys.argv; base = {f: open(f, errors="surrogateescape").read() for f in sorted(glob.glob(S + "/**/*.sp", recursive=True))} | {k: t for k, (t, _) in edges.D.items() if len(t) < 2000}; jobs = [(f, s) for f in base for s in range(n)]
    c = collections.Counter(); kinds = collections.Counter(); moved = collections.Counter(); different = 0
    def one(j):
        f, s = j; r = random.Random(f"{os.path.relpath(f, S) if f.startswith('/') else f} {s}"); text, said = mutate(base[f], r); out = [run(p, text, f, "check") for p in P]
        if also and out[0] == out[1] and out[1][0] == 0: ran = [run(p, text, f, "run") for p in P]; ran = [run(p, text, f, "run", 60) for p in P] if (ran[0][0] == "late") != (ran[1][0] == "late") else ran; return j, text, said, out if ran[0] == ran[1] else ran, ran[1][0]
        return j, text, said, out, None
    with ThreadPoolExecutor(10) as pool:
        for (f, s), text, said, (a, b), ran in pool.map(one, jobs):
            c["read: " + {0: "taken", 2: "refused"}.get(b[0] if ran is None else 0, str(b[0]))] += 1
            if ran is not None: c["run: " + {0: "whole", 1: "not complete", 2: "refused"}.get(ran, str(ran))] += 1
            m = re.search(rb"refused: (.{0,24})", b[2] + b[1]); 
            if m: kinds[m[1]] += 1
            if a != b and "late" not in (a[0], b[0]) or (a[0] == "late") != (b[0] == "late"):
                different += 1; says = [re.sub(r"'.*'", "'..'", re.sub(r"^\S+ ", "", next((l for l in (z[2] + z[1]).decode(errors="replace").split("\n") if l not in (o[2] + o[1]).decode(errors="replace").split("\n")), "nothing"))) for z, o in ((b, a), (a, b))]; moved[f"exit {b[0]} to {a[0]}: {says[0][:70]} -> {says[1][:70]}"] += 1
                if different <= 40 or a[0] != b[0]:
                    x, y = [(z[1] + z[2]).decode(errors="replace").split("\n") for z in (b, a)]; print(f"OTHER {os.path.relpath(f, S) if f.startswith('/') else f} seed {s} ({said}): BEFORE {b[0]}, OURS {a[0]}\n   was {[l for l in x if l not in y][:3]}\n   is  {[l for l in y if l not in x][:3]}" + ("" if a[3] == b[3] else "\n   files differ")); open(f"{KEEP}/broken-{different}.sp", "w", errors="surrogateescape").write(text)
    print(f"{len(jobs)} broken netlists: {different} different; BEFORE:", dict(sorted(c.items(), key=str)), f"; {len(kinds)} beginnings of a refusal")
    for k, n in moved.most_common(): print(f"   {n} {k}")
    sys.exit(different > 0)
if __name__ == "__main__": main()
