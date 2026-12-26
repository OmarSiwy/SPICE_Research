"""Every analysis in 1, 2, 7, 8, 9 and 65 lanes by .step, .mc and .temp, and decks of two to five analyses in any order with a step around them, on 1, 3 and 16 threads: OURS against BEFORE byte by byte, and the threads against each other. fourteen.py"""
import collections, itertools, os, random, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import lanes as l, cross as x
from concurrent.futures import ThreadPoolExecutor
C = {"mos": x.C["mos"].replace("r1 in g 1k", "r1 in g {r}"), "coil": "vin in 0 dc 1 ac 1 sin(1 .5 10meg)\nr1 in a {r}\nl1 a out 1u ic=0\nc1 out 0 10p\nr2 out 0 1k tc1=1m\nd1 out 0 d\nvdd vdd 0 1\nrv vdd 0 1k\n"}
A = {k: v for k, v in x.A.items() if k not in ("mc", "mc ac")}; A["port noise"] = "@sp"
PORT = "vp1 p1 0 dc 0 portnum 1 z0 50\ncp1 p1 in2 1n\nrp in2 vb {r}\nvb vb 0 .7\ndp in2 0 d\ncp2 in2 p2 1n\nvp2 p2 0 dc 0 portnum 2 z0 75\n.sp dec 2 1meg 1g"
def card(a): return PORT if A[a] == "@sp" else A[a]
def around(how, n):
    if n == 1 and how != "mc": return ""
    v = [500 + 1500 * k / (n - 1) for k in range(n)] if n > 1 else [1000]
    return {"step": ".step param r list " + " ".join(f"{q:.6g}" for q in v), "temp": ".temp " + " ".join(f"{q / 20:.6g}" for q in v), "mc": f".mc {n} .05"}[how] + "\n"
jobs = [(f"{c} {a}, {n} by {how}", f".param r=1k\n{C[c]}{x.M}{card(a)}\n{around(how, n)}") for c in C for a in A for how in ("step", "mc", "temp") for n in (1, 2, 7, 8, 9, 65) if not (n == 65 and a in ("pss", "pnoise", "pac", "hbnoise", "trannoise"))]
for s in range(500):
    r = random.Random(f"several {s}"); k = [a for a in A if A[a] != "@sp"]; pick = r.sample(k, r.randint(2, 5)); jobs.append((f"several {s}: {pick}", f".param r=1k\n{C[r.choice(sorted(C))]}{x.M}" + "\n".join(A[a] for a in pick) + "\n" + (around(r.choice(("step", "mc", "temp")), r.choice((2, 3, 8, 9))) if r.random() < .5 else "")))
if __name__ == "__main__":
    c = collections.Counter(); per = collections.Counter(); bad = across = 0
    def one(j): return j[0], [(t, l.run(l.P[0], j[1], t), l.run(l.P[1], j[1], t)) for t in (1, 3, 16)]
    with ThreadPoolExecutor(4) as pool:
        for name, r in pool.map(one, jobs):
            old = len({str(v[2]) for v in r}) > 1; across += len({str(v[1]) for v in r}) > 1 and not old; c["the old one's threads differ"] += old
            if r[0][2][0] == 0: per["several" if name.startswith("several") else name.split(",")[0].split(" ", 1)[1]] += 1
            for t, a, b in r:
                c[{0: "whole", 1: "not complete", 2: "refused"}.get(b[0], str(b[0]))] += 1
                if a != b: bad += 1; (print(f"OTHER {name} on {t}: BEFORE {b[0]}, OURS {a[0]} {(a[1] + a[2])[-160:]!r}") if bad < 15 else None)
    print(f"{len(jobs)} netlists on 1, 3 and 16 threads, {3 * len(jobs)} runs: {bad} different, {across} where the threads differ on the new one alone; BEFORE: {dict(c)}"); print("   whole by analysis:", dict(per))
