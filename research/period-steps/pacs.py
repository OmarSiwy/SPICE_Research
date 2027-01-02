"""pacs.py <label>=<program>...: '.pac' at 1 Hz from the supply to the output of converters, beside the slope of two settled careful transients; and the noise of a clocked switch beside kT/C."""
import time
from judge import *
progs = [a.split("=") for a in sys.argv[1:]]
W = {"buck, synchronous BSIM4": ("vin in 0 1.2", "v(out)"), "buck, BSIM4 switch": ("vin in 0 1.8", "v(out)"), "boost, VDMOS": ("vin in 0 5", "v(o)"), "buck, S switch": ("vin in 0 12", "v(o)"), "charge pump, diodes": ("vd v 0 3", "v(o)"), "sampling switch, 20 fF": ("vi i 0 0.4", "v(x)")}
def slope(n):
    path = f"{M}/truth/slope_{re.sub(r'[^a-zA-Z0-9]+', '_', n)}.pickle"
    if os.path.exists(path): return pickle.load(open(path, "rb"))
    src, out = W[n]; text, tone, settle = C[n]; T = 1 / num(tone); v = float(src.split()[-1]); got = []
    for d in (-0.02, 0.02):
        p, s, c = run(os.environ["BASE"], text.replace(src, src.rsplit(" ", 1)[0] + f" {v*(1+d)}") + f".option reltol=1e-5 trtol=1 vntol=1e-8 abstol=1e-14\n.tran {T/4000:g} {settle*T:.9g} {(settle-1)*T:.9g} {T/4000:g}", f"truth/slope_{re.sub(r'[^a-zA-Z0-9]+', '_', n)}_{d}", 2400, "8G")
        got.append(wave(p[0])[out][0])
    s = (got[1] - got[0]) / (0.04 * v); pickle.dump(s, open(path, "wb")); return s
def one(job):
    n, (l, p) = job; src, out = W[n]; text, tone, _ = C[n]; t = time.time()
    plots, said, code = run(p, text.replace(src, src + " ac 1") + f".pac {tone} lin 1 1 1", f"pacs/{l}_{re.sub(r'[^a-zA-Z0-9]+', '_', n)}", 900, "8G"); t = time.time() - t
    q = [q for q in plots if "Periodic AC" in q[0]]
    words = " | ".join(re.sub(r".*?warning: ", "", x)[:150] for x in said.split("\n") if "warning:" in x)
    return n, l, (q[0][2][0][q[0][1].index(out + "_h0")].real if q and len(q[0][2]) else None), t, words
if __name__ == "__main__":
    for n, s in zip(W, many(list(W), slope)): print(f"{n:30} slope {s:.5f}", flush=True)
    S = {n: slope(n) for n in W}
    for n, l, g, t, w in many([(n, p) for n in W for p in progs], one): print(f"{n:30} {l:6} {'none' if g is None else f'{g:.5f} off {abs(g/S[n]-1):.1e}'} {t:.1f} s  {w}", flush=True)
