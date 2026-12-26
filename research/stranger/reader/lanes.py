"""Rows side by side: .step, .mc and .dc of 1 to 100 rows, at and beside the widths of a vector, under four analyses and four kinds of device; circuits of one element under every analysis; and ten thousand elements. On 1, 3 and 16 threads, which must give the same bytes besides. OURS, BEFORE; lanes.py"""
import collections, itertools, os, re, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
P = [os.environ["OURS"], os.environ["BEFORE"]]
B = {"mos1": "vin in 0 dc .8 ac 1 sin(.8 .2 100meg)\nvdd vdd 0 1.8\nr1 in g {r}\nm1 out g 0 0 n w=10u l=1u\nrd vdd out 5k\nc1 out 0 1p\n.model n nmos level=1 vto=.5 kp=200u lambda=.1 kf=1e-25 tox=5n\n", "bsim4": "vin in 0 dc .6 ac 1 sin(.6 .2 100meg)\nvdd vdd 0 1.2\nr1 in g {r}\nm1 out g 0 0 n w=2u l=.1u\nrd vdd out 5k\nc1 out 0 10f\n.model n nmos level=14 version=4.8.2 toxe=2n\n", "bjt": "vin in 0 dc .75 ac 1 sin(.75 .02 100meg)\nvdd vdd 0 1.8\nr1 in b {r}\nq1 out b 0 q\nrd vdd out 2k\nc1 out 0 1p\n.model q npn is=1e-16 bf=100 cje=1p kf=1e-15\n", "diode": "vin in 0 dc .9 ac 1 sin(.9 .3 100meg)\nr1 in out {r}\nd1 out 0 d\nc1 out 0 1p\n.model d d is=1e-14 cjo=1p\n", "linear": "vin in 0 dc 1 ac 1 sin(0 1 100meg)\nr1 in out {r}\nl1 out a 1n\nc1 a 0 1p\nr2 a 0 1k\n"}
A = {"op": ".op", "tran": ".tran 100p 5n", "ac": ".ac dec 1 1meg 1g", "noise": ".noise v(out) vin dec 1 1k 1meg"}; N = (1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 33, 64, 100); jobs = []
for (d, body), (a, card), n in itertools.product(B.items(), A.items(), N):
    jobs.append((f"{d} {a} .step {n}", ".param r=1k\n" + body + card + f"\n.step param r list {' '.join(f'{500 + 1500 * k / (n - 1):.6g}' for k in range(n))}\n" if n > 1 else ".param r=1k\n" + body + card + "\n.step param r list 1k\n"))
    if a in ("op", "tran") and n in (1, 3, 8, 17, 33): jobs.append((f"{d} {a} .mc {n}", ".param r=1k\n" + body + card + f"\n.mc {n} .05\n.meas {'tran' if a == 'tran' else 'op'} x max v(out)\n" if a == "tran" else ".param r=1k\n" + body + card + f"\n.mc {n} .05\n"))
for (d, body), n in itertools.product(B.items(), (*N, 257, 1000)): jobs.append((f"{d} .dc {n}", ".param r=1k\n" + body + f".dc vin 0 1 {1 / max(1, n - 1):.9g}\n")); jobs.append((f"{d} .dc {n} by temp", ".param r=1k\n" + body + f".dc vin 0 1 {1 / max(1, n - 1):.9g} temp 0 50 25\n" if n < 100 else ".param r=1k\n" + body + ".step temp 0 100 25\n.dc vin 0 1 .01\n"))
ONE = {"v": "v1 a 0 dc 1 ac 1 sin(1 1 1meg)", "i": "i1 0 a dc 1m ac 1", "r": "r1 a 0 1k", "c": "c1 a 0 1p", "l": "l1 a 0 1n", "d": "d1 a 0 d\n.model d d", "m": "m1 a a 0 0 n\n.model n nmos", "q": "q1 a a 0 q\n.model q npn", "j": "j1 a 0 0 j\n.model j njf", "e": "e1 a 0 a 0 .5", "g": "g1 a 0 a 0 1m", "b": "b1 a 0 v=1", "t": "t1 a 0 b 0 z0=50 td=1n", "s": "s1 a 0 a 0 s\n.model s sw vt=1"}
for (e, c), a in itertools.product(ONE.items(), (".op", ".dc v1 0 1 .5", ".ac dec 1 1 1k", ".tran 1n 10n", ".tran 1n 10n uic", ".noise v(a) v1 dec 1 1 1k", ".tf v(a) v1", ".sens v(a)", ".pz a 0 a 0 vol pz", ".pz", ".pss 1meg", ".hb 1meg", ".pac 1meg dec 1 1k 10k", ".mc 3 .1\n.op", ".sp dec 1 1meg 1g")): jobs.append((f"one {e} {a.split()[0]}", c + "\n" + a + "\n"))
for n in (5000,): jobs += [(f"ladder {n} {a}", "v1 n0 0 dc 1 ac 1 pulse(0 1 1n 1n 1n 5n 20n)\n" + "".join(f"r{k} n{k} n{k + 1} 10\nc{k} n{k + 1} 0 1f\n" for k in range(n)) + c + f"\n.save v(n{n}) v(n10)\n") for a, c in A.items() if a != "noise"] + [(f"transistors {n} {a}", "v1 in 0 dc .5 ac 1 pulse(0 1.2 1n .1n .1n 2n 4n)\nvdd vdd 0 1.2\n.model n nmos level=14 version=4.8.2\n.model p pmos level=14 version=4.8.2\n" + "".join(f"mn{k} o{k} {'in' if k % 50 == 0 else f'o{k - 1}'} 0 0 n w=1u l=.1u\nmp{k} o{k} {'in' if k % 50 == 0 else f'o{k - 1}'} vdd vdd p w=2u l=.1u\n" for k in range(n)) + c + "\n.save v(o0) v(o49)\n") for a, c in (("op", ".op"), ("tran", ".tran 10p 1n"))]
def run(p, text, threads):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        open(f + "/d.sp", "w").write("lanes\n" + text + ".end\n"); q = subprocess.run([p, "d.sp", "out=o.data", f"threads={threads}"], cwd=f, capture_output=True); return q.returncode, re.sub(rb"(?m)^(about|between|up to) .*$", b"", q.stdout), q.stderr, {n: open(f"{f}/{n}", "rb").read() for n in sorted(os.listdir(f)) if n != "d.sp"}
if __name__ == "__main__":
    c = collections.Counter(); bad = across = 0
    def one(j): return j[0], [(t, run(P[0], j[1], t), run(P[1], j[1], t)) for t in (1, 3, 16)]
    with ThreadPoolExecutor(4) as pool:
        for name, r in pool.map(one, jobs):
            across += len({str(x[1]) for x in r}) > 1 and len({str(x[2]) for x in r}) == 1
            c["threads differ on the old one", ] += len({str(x[2]) for x in r}) > 1
            for t, a, b in r:
                c[{0: "whole", 1: "not complete", 2: "refused"}.get(b[0], str(b[0]))] += 1
                if a != b: bad += 1; (print(f"OTHER {name} on {t}: BEFORE {b[0]}, OURS {a[0]} {(a[1] + a[2])[-160:]!r}") if bad < 15 else None)
    print(f"{len(jobs)} netlists on 1, 3 and 16 threads, {3 * len(jobs)} runs: {bad} different, {across} where the threads differ on the new one alone; BEFORE: {dict(c)}")
