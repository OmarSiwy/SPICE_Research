"""careful.py [names]: a transient ten times as careful as truth(), and how far truth() is from it."""
from judge import *
names = [n for n in C if not C[n][1].startswith("v(") and any(p in n for p in sys.argv[1:] or [""]) and truth(n)]
def careful(n):
    text, tone, settle = C[n]; T = 1 / num(tone); tag = re.sub(r"\W+", "_", n)
    plots, said, code = run(os.environ["BASE"], text + f".option reltol=1e-5 trtol=1 vntol=1e-8 abstol=1e-14 chgtol=1e-16\n.tran {T/4000:g} {settle*T:.9g} {(settle-1)*T:.9g} {T/4000:g}", f"truth/{tag}_careful", 2400)
    if not plots or "NOT COMPLETE" in said: return None
    w = wave(plots[0]); pickle.dump((w, 0), open(f"{M}/truth/{tag}.careful", "wb")); return off(truth(n)[0], w)
for n, t in zip(names, many(names, careful)): print(f"{n:45}", "NONE" if t is None else f"{t[0]:.1e} {t[1]}", flush=True)
