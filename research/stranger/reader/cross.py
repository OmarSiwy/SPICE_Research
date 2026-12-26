"""Every analysis with every setting, one at a time and in pairs with temp, on three circuits where a setting shows: two programs byte by byte. And, by BEFORE alone, how many settings move an answer of each analysis, or the agreement would say nothing. OURS=<circuit-spice> BEFORE=<circuit-spice> cross.py"""
import collections, os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import analyses as a
from concurrent.futures import ThreadPoolExecutor
M = ".model n nmos level=1 vto=.5 kp=200u lambda=.1 kf=1e-24 tox=5n cgso=.2n cgdo=.2n\n.model q npn is=1e-16 bf=100 rb=50 cje=1p cjc=.5p tf=10p kf=1e-14\n.model d d is=1e-14 rs=5 cjo=1p kf=1e-15\n"
C = {"mos": "vin in 0 dc .8 ac 1 sin(.8 .1 10meg)\nvdd vdd 0 1.8\nr1 in g 1k tc1=1m\nm1 out g 0 0 n w=10u l=1u\nrd vdd out 5k tc1=2m\nc1 out 0 1p\ncf g out 50f\n", "bjt": "vin in 0 dc .75 ac 1 sin(.75 .02 10meg)\nvdd vdd 0 1.8\nr1 in b 500\nq1 out b 0 q\nrc vdd out 2k tc1=1m\nc1 out 0 1p\n", "diodes": "vin in 0 dc .9 ac 1 sin(.9 .3 10meg)\nr1 in out 1k\nd1 out x d\nd2 x 0 d\nc1 out 0 1p\ncx x 0 .5p\nvdd vdd 0 1\nrv vdd 0 1k\n"}
A = {"op": ".op", "dc": ".dc vin .5 1 .1", "dc temp": ".dc temp 0 100 50", "ac": ".ac dec 2 1k 1g", "noise": ".noise v(out) vin dec 2 10 1g", "noise each": ".noise v(out) vin dec 1 10 1g 1", "tf": ".tf v(out) vin", "sens": ".sens v(out)", "pz": ".pz in 0 out 0 vol pz", "pz bare": ".pz", "tran": ".tran 1n 200n", "tran uic": ".tran 1n 100n uic", "trannoise": ".tran 1n 100n\n.trannoise v(out) time=60n", "four": ".tran 1n 400n\n.four 10meg v(out)", "fft": ".tran 1n 400n\n.fft v(out) np=128", "pss": ".pss 10meg 128", "pac": ".pac 10meg dec 1 1k 1meg 2", "pnoise": ".pnoise v(out) vin dec 1 1k 1meg 10meg", "hb": ".hb 10meg 8", "hbac": ".hb 10meg 8\n.hbac dec 1 1k 1meg", "hbnoise": ".hb 10meg 8\n.hbnoise v(out) vin dec 1 1k 1meg", "sp": "@sp", "mc": ".op\n.mc 4 .05", "mc ac": ".ac dec 1 1k 1g\n.mc 3 .05\n.meas ac x max vm(out)"}
O = ["", "temp=85", "tnom=50", "reltol=1e-6", "reltol=.05", "abstol=1e-15", "abstol=1e-6", "vntol=1e-9", "vntol=1e-2", "gmin=1e-9", "gmin=1e-6", "gmin=1e-15", "method=gear", "method=trap", "trtol=1", "chgtol=1e-17", "itl1=2", "itl2=2", "itl4=2", "pivtol=1e-6", "pivrel=.5", "rshunt=1e6", "cshunt=1p", "gshunt=1u", "gminsteps=0", "srcsteps=0", "noopiter", "savecurrents", "numdgt=4", "ingold=2", "interp", "accurate", "runlvl=5", "delmax=.2n", "scale=.5", "bypass=1", "bypass=0", "threads=2", "seed=7", "defl=2u", "tnom=50 temp=85", "reltol=1e-5 temp=-40", "gmin=1e-9 temp=125", "method=gear reltol=1e-5", "cshunt=1p temp=85"]
E = {"": "", ".temp": ".temp 85", ".temp two": ".temp 0 85", ".step": ".step vdd 1.5 1.8 .3", ".step temp": ".step temp 0 100 50", ".nodeset": ".nodeset v(out)=.3", ".ic": ".ic v(out)=.3", ".save": ".save v(out)", ".save in": ".save @m1[gm] @q1[gm] @d1[id] v(out)", ".print": ".print v(out)"}
def text(c, card, o, e):
    if card == "@sp": card = "vp1 p1 0 dc 0 portnum 1 z0 50\ncp1 p1 in2 1n\nrp in2 vb 1k\nvb vb 0 .7\ndp in2 0 d\ncp2 in2 p2 1n\nvp2 p2 0 dc 0 portnum 2 z0 75\n.sp dec 2 1meg 1g"
    return f"{c}\n{C[c]}{M}{'.option ' + o if o else ''}\n{e}\n{card}\n.end\n"
jobs = [(c, n, o, "") for c in C for n in A for o in O] + [(c, n, "", e) for c in C for n in A for e in E if e] + [(c, n, "temp=85 reltol=1e-5", e) for c in C for n in A for e in E if e]
if __name__ == "__main__":
    c = collections.Counter(); moved = collections.defaultdict(set); plain = {}; bad = 0
    with ThreadPoolExecutor(8) as pool:
        for (k, n, o, e), (x, y) in zip(jobs, pool.map(lambda j: [a.run(p, text(j[0], A[j[1]], j[2], E[j[3]]), "csv") for p in a.edges.P], jobs)):
            c[{0: "whole", 1: "not complete", 2: "refused"}.get(y[0], str(y[0]))] += 1
            if not o and not e: plain[k, n] = y
            if y[0] == 0 and plain[k, n][0] == 0 and y[3] != plain[k, n][3]: moved[n].add(o or e)
            if x != y:
                bad += 1
                if bad < 15: print(f"OTHER {k}, {n}, option {o!r} {e}: BEFORE {y[0]}, OURS {x[0]}; {[l for l in (x[1] + x[2]).decode(errors='replace').split(chr(10)) if l not in (y[1] + y[2]).decode(errors='replace').split(chr(10))][:3]}")
    print("settings that move an answer:", {n: len(s) for n, s in moved.items()}); print(f"{len(jobs)} runs of every analysis with every setting: {bad} different; BEFORE:", dict(c)); sys.exit(bad > 0)
