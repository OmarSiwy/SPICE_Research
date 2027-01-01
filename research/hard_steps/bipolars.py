"""Bipolars switched on and off, drawn by seed (`judge.py`). Seeds 0 to 99: `tf` and no `cje`, through a resistor; the same draws 100 to 199 through a coil; 200 to 299 and 300 to 399: all of tf, tr, cje, cjc."""
import random
CAREFUL = ("reltol=1e-6 vntol=1e-8 abstol=1e-12 chgtol=1e-17 trtol=1 method=gear", "reltol=1e-5 vntol=1e-7 abstol=1e-11 chgtol=1e-16 trtol=1 method=gear", "reltol=1e-6 vntol=1e-8 abstol=1e-12 chgtol=1e-17 trtol=1", "reltol=1e-5 vntol=1e-7 abstol=1e-11 chgtol=1e-16 trtol=1", "reltol=1e-4 vntol=1e-6 abstol=1e-10 chgtol=1e-15 trtol=1", "trtol=1")
def draw(seed):
    r = random.Random(seed % 100 + 1000 * (seed // 200)); coil = seed // 100 % 2; full = seed // 200 == 1
    pick = lambda a, b: a * (b / a) ** r.random()
    vcc = pick(3, 30); ic = pick(1e-3, 1); bf = pick(30, 300); kind = r.choice(("npn", "npn", "pnp")); s = 1 if kind == "npn" else -1
    tf = pick(1e-10, 2e-8); T = pick(50, 2000) * tf + 1e-7; edge = pick(T / 2000, T / 50); drive = r.uniform(1.5, 10)
    rc = vcc / ic; ib = ic / bf * drive; vin = r.uniform(3, 10); rb = (vin - 0.7) / ib
    how = r.choice(("resistor", "current", "follower" if not coil else "resistor"))
    card = f".model q {kind} is={pick(1e-16, 1e-13):.3g} bf={bf:.4g} br={pick(0.5, 5):.3g} tf={tf:.4g}"
    if full: card += f" tr={pick(3, 50) * tf:.4g} cje={pick(1e-12, 1e-10):.3g} cjc={pick(5e-13, 5e-11):.3g}"
    if r.random() < 0.5: card += f" vaf={pick(30, 200):.3g}"
    if r.random() < 0.4: card += f" ikf={ic * pick(0.5, 10):.3g}"
    if r.random() < 0.5: card += f" rb={min(100, 0.05 * rb):.3g} rc={0.01 * rc:.3g}"
    if r.random() < 0.2: card += f" re={0.02 / ic:.3g}"
    pulse = f"pulse({'0' if r.random() < 0.5 else f'{-s * 2:g}'} {s * vin:.4g} {0.1 * T:.4g} {edge:.4g} {edge:.4g} {0.4 * T:.5g} {T:.5g})"
    body = f"vcc cc 0 {s * vcc:.4g}\n"
    if how == "current": body += f"i1 0 b {s * ib:.4g}\ns1 b 0 g 0 sm\nvg g 0 pulse(5 0 {0.1 * T:.4g} {edge:.4g} {edge:.4g} {0.4 * T:.5g} {T:.5g})\n.model sm sw ron={0.05 / ib:.4g} roff=1meg vt=2.5 vh=0\n"
    else: body += f"vb i 0 {pulse}\nrb i b {rb:.4g}\n"
    if how == "follower": body += f"q1 cc b e q\nre e 0 {rc:.4g}\n"
    elif coil: body += f"l1 cc x {pick(0.05, 3) * T * rc:.4g}\nrx x c {rc:.4g}\nd1 c cl dm\nvcl cl cc {s * vcc:.4g}\nq1 c b 0 q\n.model dm d is=1e-13 rs={0.02 / ic:.3g} cjo=5p\n" if s > 0 else f"l1 cc x {pick(0.05, 3) * T * rc:.4g}\nrx x c {rc:.4g}\nd1 cl c dm\nvcl cl cc {s * vcc:.4g}\nq1 c b 0 q\n.model dm d is=1e-13 rs={0.02 / ic:.3g} cjo=5p\n"
    else: body += f"rx cc c {rc:.4g}\nq1 c b 0 q\n"
    step = T / r.choice((50, 100, 200))
    return f"{kind}/{how}{'/coil' if coil else ''}{'/full' if full else ''}", f"* bipolar {seed}\n{body}{card}\n", f".tran {step:.4g} {2.5 * T:.6g}", "", step
