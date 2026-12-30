"""bytes.py <raw log>: MB that come from memory and from the third-level cache, a call of each region and a direction of each phase, by the processor's counters."""
import collections, sys
CODE = {"2115": "demand", "2138": "prefetch1", "65394": "prefetch2", "65393": "l3 by prefetch", "579": "l3 by demand"}
got = collections.defaultdict(dict); ph = collections.defaultdict(dict); names = []; dirs = {}
for l in open(sys.argv[1]):
    if l.startswith("== "): w = l.split(); raw = CODE[w[1].split("RAW=")[1]]; p = w[2]; continue
    if l.startswith("clock "):
        w = l.split(); d = {k: int(v) for k, v in zip(w[2::2], w[3::2]) if v.isdigit()}
        if w[1] != "whole": got[p, w[1]][raw] = (d["alone"] + d["work"], d["calls"], d["items"])
    elif l.startswith("phase "):
        head, rest = l.split(": directions "); n = int(rest.split()[0]); counts = sum(map(int, rest.split(" counts ")[1].split()))
        ph[p, head[6:]][raw] = counts; dirs[p, head.split()[1]] = n
def total(d): return sum(d.get(k, (0,))[0] if isinstance(d.get(k, 0), tuple) else d.get(k, 0) for k in ("demand", "prefetch1", "prefetch2")) * 64 / 1e6
def third(d): return sum(d.get(k, (0,))[0] if isinstance(d.get(k, 0), tuple) else d.get(k, 0) for k in ("l3 by prefetch", "l3 by demand")) * 64 / 1e6
for p in ("w1", "w4", "w8", "w16"):
    if not any(k[0] == p for k in got): continue
    print("==", p)
    for (q, n), d in got.items():
        if q == p:
            c = next(iter(d.values()))
            if total(d) > 50: print(f"  {n:20s} calls {c[1]:5d}  from memory {total(d):10.0f} MB, {total(d)/c[1]:7.2f} a call; from L3 {third(d)/c[1]:7.2f} a call   ({len(d)} counters)")
    for (q, n), d in ph.items():
        if q == p: print(f"      {n:14s} {total(d)/dirs[p, n.split()[0]]:7.2f} MB a direction from memory, {third(d)/dirs[p, n.split()[0]]:7.2f} from L3   ({len(d)} counters)")
