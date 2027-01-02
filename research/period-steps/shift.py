"""shift.py <program> <label>: the same circuit with every source 0.37 of a period later has the same period later: means and the size of first harmonics, over the swing."""
from judge import *
names = ["buck, BSIM4 switch", "buck, synchronous BSIM4", "buck, S switch", "boost, VDMOS", "boost, VDMOS, BSIM-like diode snubbed", "flyback, coupled coils", "charge pump, diodes", "class E", "sampling switch, 20 fF", "switched-capacitor resistor", "inverter chain of 4", "inverter chain of 10", "level 1 CMOS inverter"]
def val(s):
    m = re.fullmatch(r"([\d.]+)(u|n|p|m)?", s); return float(m[1]) * {"u": 1e-6, "n": 1e-9, "p": 1e-12, "m": 1e-3, None: 1}[m[2]]
def one(n):
    text, tone, _ = C[n]; T = 1 / num(tone)
    later = re.sub(r"pulse\((\S+) (\S+) (\S+) ", lambda m: f"pulse({m[1]} {m[2]} {val(m[3]) + 0.37 * T:.9g} ", text); got = []
    for k, t in enumerate((text, later)):
        plots, said, code = run(sys.argv[1], t + f".pss {tone} 256", f"{sys.argv[2]}/shift{k}_" + re.sub(r"[^a-zA-Z0-9]+", "_", n)); q = [q for q in plots if "Steady" in q[0]]
        if not q or "NOT COMPLETE" in said: return "none"
        got.append(wave(q[0], True))
    e, c = off(got[1], got[0]); return f"{e:.1e} {c}"
for n, r in zip(names, many(names, one)): print(f"{n:40} {r}", flush=True)
