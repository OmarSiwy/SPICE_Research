"""Switching converters, drawn by seed: eight kinds with ideal switches, level 1 or VDMOS, every third diode with a transit time. 464 of them are the judge's of T20 to T22 (`judge.py`).
`draw(seed)`: a name, the cards, the .tran card, " uic" or nothing, the step it prints by."""
import math
import random

KINDS = ("buck", "buck_sync", "boost", "buckboost", "flyback", "halfbridge", "dickson", "doubler")
def draw(seed):
    r = random.Random(seed); kind = KINDS[seed % len(KINDS)]
    pick = lambda a, b: a * (b / a) ** r.random()
    f = pick(5e4, 2e6); T = 1 / f; vin = pick(3, 60); load = pick(0.05, 5)  # amperes, about
    duty = r.uniform(0.2, 0.7); edge = pick(T / 2000, T / 50); sw = r.choice(("mos1", "vdmos", "ideal")); uic = r.random() < 0.4
    tt = r.choice((0, 0, pick(5e-9, 5e-8))); cj = r.choice((0, pick(5e-11, 1e-9)))
    vout = {"buck": vin * duty, "buck_sync": vin * duty, "boost": vin / (1 - duty), "buckboost": vin * duty / (1 - duty), "flyback": vin * duty / (1 - duty), "halfbridge": vin / 2}.get(kind, vin * 2)
    rl = vout / load; ripple = r.uniform(0.15, 1.5)  # light loads run dry
    L = max(vin * duty * T / (ripple * load), 1e-8); Cout = pick(5, 100) * load * T / vout
    esr = pick(1e-3, 0.1); half = T / 2
    on = duty * T - edge
    def switch(name, a, b, g, ref="0", drive=(0, 10)):  # n-channel, or an ideal one
        if sw == "ideal": return f"s{name} {a} {b} {g} {ref} sm\n"
        if sw == "vdmos": return f"m{name} {a} {g} {b} pm\n"
        return f"m{name} {a} {g} {b} {b} nm w={wide:.4g} l=1u\n"
    wide = 0.02 * load / 0.05 * r.uniform(0.5, 2)
    cards = {"mos1": f".model nm nmos level=1 vto=2 kp=60u gamma=0 lambda=0.01 cgso=3e-10 cgdo=3e-10 tox=5e-8 cbd={pick(1e-11,5e-10):.4g} is=1e-14 rd={0.02/load:.4g}\n",
             "vdmos": f".model pm vdmos nchan vto=2.5 kp={load*8:.4g} rd={0.03/load:.4g} rs={0.01/load:.4g} rg=3 cgdmax={load*2e-10:.4g} cgdmin={load*2e-11:.4g} cgs={load*5e-10:.4g} cjo={load*3e-10:.4g} is=1e-12 rb={0.02/load:.4g} tt=20n mtriode=1\n",
             "ideal": f".model sm sw ron={0.05/load:.4g} roff=1meg vt=5 vh={r.choice((0,0.5))}\n"}[sw]
    dcard = f".model dm d is={load*1e-12:.4g} rs={0.03/load:.4g} n=1 cjo={cj:.4g} vj=0.7 m=0.4 tt={tt:.4g}\n"
    gate = lambda name, g, ref, delay=0.0, w=on, hi=10: f"v{name} {g} {ref} pulse(0 {hi} {delay+0.1*T:.6g} {edge:.4g} {edge:.4g} {w:.6g} {T:.6g})\n"
    start = f" ic={vout*r.uniform(0.6,1):.4g}" if uic else ""
    supply = f"vin in 0 {vin:.4g}\n"
    out = f"co out co {Cout:.4g}{start}\nresr co 0 {esr:.4g}\nrl out 0 {rl:.4g}\n"
    if kind == "buck": body = supply + gate("g", "g", "x") + switch("1", "in", "x", "g", "x") + f"d1 0 x dm\nl1 x out {L:.4g}\n" + out
    elif kind == "buck_sync":
        dead = 2 * edge + T / 100; low = T - on - 2 * edge - 2 * dead
        body = supply + gate("g", "g", "x") + switch("1", "in", "x", "g", "x") + gate("h", "h", "0", on + 2 * edge + dead - edge, max(low - edge, edge)) + switch("2", "x", "0", "h") + f"d1 0 x dm\nl1 x out {L:.4g}\n" + out
    elif kind == "boost": body = supply + gate("g", "g", "0") + f"l1 in x {L:.4g}\n" + switch("1", "x", "0", "g") + "d1 x out dm\n" + out
    elif kind == "buckboost": body = supply + gate("g", "g", "x") + switch("1", "in", "x", "g", "x") + f"l1 x 0 {L:.4g}\nd1 out x dm\n" + out
    elif kind == "flyback":
        n = pick(0.2, 2); k = r.choice((1 - pick(1e-3, 3e-2), 0.98))
        clamp = f"dc x cl dm\nrc cl in {pick(5,50)*rl:.4g}\ncc cl in {Cout/20:.4g}\n" if r.random() < 0.6 else f"rs x sn {pick(10,200)/load:.4g}\ncs sn 0 {pick(1e-10,3e-9)*load:.4g}\n"
        body = supply + gate("g", "g", "0") + f"l1 in x {L:.4g}\nl2 0 y {L*n*n:.4g}\nk1 l1 l2 {k:.4f}\n" + switch("1", "x", "0", "g") + clamp + "d1 y out dm\n" + out
    elif kind == "halfbridge":
        dead = T / 50 + edge; w = half - dead - 2 * edge
        res = f"l1 x a {rl/(2*math.pi*f)*r.uniform(0.5,3):.4g}\nc1 a out {1/(2*math.pi*f*rl)*r.uniform(0.3,2):.4g}\nrl out 0 {rl:.4g}\n"
        body = supply + gate("g", "g", "x", 0, w) + switch("1", "in", "x", "g", "x") + gate("h", "h", "0", half, w) + switch("2", "x", "0", "h") + "d1 x in dm\nd2 0 x dm\n" + res
    elif kind == "dickson":
        stages = r.randint(2, 5); fly = pick(2, 20) * load * T / vin; body = supply + f"vp p 0 pulse(0 {vin:.4g} 0 {edge:.4g} {edge:.4g} {half-edge:.6g} {T:.6g})\nvq q 0 pulse({vin:.4g} 0 0 {edge:.4g} {edge:.4g} {half-edge:.6g} {T:.6g})\n"
        n0 = "in"
        for s in range(stages): body += f"d{s} {n0} n{s} dm\nc{s} n{s} {'pq'[s%2]}{s} {fly:.4g}\nr{s} {'pq'[s%2]}{s} {'pq'[s%2]} {0.05*vin/load:.4g}\n"; n0 = f"n{s}"
        body += f"d{stages} {n0} out dm\n" + out.replace(f"rl out 0 {rl:.4g}", f"rl out 0 {rl*stages/2:.4g}")
    else:  # doubler by four switches
        dead = T / 50 + edge; w = half - dead - 2 * edge; fly = pick(2, 20) * load * T / vin
        hi = vin * 3 + 10
        body = supply + gate("g", "g", "0", 0, w, hi) + gate("h", "h", "0", half, w, hi) + "".join(switch(*s) for s in (("1", "in", "a", "g"), ("2", "b", "0", "g"), ("3", "a", "out", "h"), ("4", "in", "b", "h"))) + f"c1 a b {fly:.4g}\n" + out + "rb b 0 1meg\nra a 0 1meg\n"
    step = T / r.choice((50, 100, 200)); cycles = r.choice((10, 20, 40))
    text = f"* {kind} {sw} seed {seed}\n" + body + cards * (kind != "dickson") + dcard
    return kind + "/" + sw + ("/uic" if uic else ""), text, f".tran {step:.4g} {cycles*T:.6g}", (" uic" if uic else ""), step

# The care of a careful run, the most first: a circuit that stops at one is asked at the next.
CAREFUL = ("reltol=1e-6 vntol=1e-8 abstol=1e-12 chgtol=1e-17 trtol=1", "reltol=1e-5 vntol=1e-7 abstol=1e-11 chgtol=1e-16 trtol=1", "reltol=1e-4 vntol=1e-6 abstol=1e-10 chgtol=1e-15 trtol=1", "trtol=1")
