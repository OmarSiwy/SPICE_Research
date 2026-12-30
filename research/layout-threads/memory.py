"""memory.py: layout_rw as pieces, each with its longest chain of instructions (G) and its bytes from memory (GB, by the processor's counters), and the time by both.
time of a piece = ((a chain)^n + (bytes / rate)^n)^(1/n), n = 1 (nothing overlaps) or 1.5; plus, a direction behind an own factor, what the workers wait for each other.
The rates are the memory's own, read by rate.c in the lead's slot of 29 December: 24.7 GB/s on one core, 33.2 on four, 33.5 on eight. Only a is fitted, to main's
three clocks of before; the rest is foretold and held against the clocks there are."""
from scipy.optimize import least_squares
SYSTEMS, STEPS, OWN, HELD, MAKE = 3284, 1016, 25341, 6459, 324
P = (1, 4, 8, 16)
def gb(units, mb): return [units * b / 1e3 for b in mb]
common = {"evaluation": ((266.5, 69.4, 35.6, 18.4), gb(SYSTEMS, (87.3, 85, 86.4, 87.5))), "assembly": ((115.9, 30.6, 16.1, 8.1), gb(SYSTEMS, (104.8, 97.9, 94.7, 98))),
          "steps": ((46.5, 14.4, 7.5, 4.0), gb(STEPS, (150, 146, 128.7, 122))), "rest": ((8.3, 4.2, 3.8, 3.5), (12, 12, 11, 11))}
H = {"held": ((82.3, 22.8, 13.5, 8.6), gb(HELD, (37.2, 35.5, 27.9, 20.2)))}
SWEEPS, ROWS = (12.3, 11.9, 12.0, 12.0), (22.2, 21.1, 19.9, 15.7)
batch = common | H | {"own sweeps!": ((131.4,) * 4, gb(OWN, SWEEPS)), "own rows": ((170.0, 43.6, 23.2, 12.3), gb(OWN, ROWS)), "making!": ((96.2,) * 4, gb(MAKE, (90, 82, 74, 74)))}
main = common | {"held": ((92.8, 25.5, 14.9, 9.5), H["held"][1]), "own sweeps!": ((153.0,) * 4, gb(OWN, SWEEPS)), "own rows!": ((189.6,) * 4, gb(OWN, (22.2,) * 4)), "making!": batch["making!"]}
kept = batch | {"making!": ((53.1,) * 4, [61 * .080 + 422 * .045] * 4)}
LEVELS = (1, .56, .456, .403)  # of the sweeps' time, meetings of 1 us in it (logs/levels.txt)
levels = kept | {"own sweeps": ([131.4 * x for x in LEVELS], gb(OWN, SWEEPS))}; levels = {k: v for k, v in levels.items() if k != "own sweeps!"}
HOLD = (1, .95, .75, .54)  # of one worker's bytes a direction, as measured behind the held factor
def tree(making): return {k: v for k, v in kept.items() if not k.startswith(("own", "making"))} | {"own": ((301.4, 81.5, 47.5, 29.5), [OWN * 34.5 * h / 1e3 for h in HOLD]), "making": making}
whole = tree(((53.1, 17.8, 12.7, 10.2), (24, 23, 22, 20)))
def fewer(run, own, held, assembled=1.0):
    """The same with so much of a direction's bytes left."""
    return {k: (i, [x * (own if k.startswith("own") else held if k == "held" else assembled if k in ("evaluation", "assembly", "steps") else 1) for x in d]) for k, (i, d) in run.items()}
B = {1: 24.7, 4: 33.2, 8: 33.5, 16: 33.5}  # sixteen cores were not measured
def time(run, p, a, n):
    k = P.index(p); t = 0
    for piece, (i, d) in run.items():
        x, y = a * i[k], d[k] / (B[1] if piece.endswith("!") else B[p]); t += (x ** n + y ** n) ** (1 / n)
    return t
window = fewer(kept, .95, .95)
before = [(1, 195.5), (4, 140.9), (8, 131.9)]
for n in (1, 1.5):
    a = least_squares(lambda v: [(time(main, p, v[0], n) - t) / t for p, t in before], (.1,)).x[0]
    print(f"n {n}: {a:.3f} s a G instruction; main before told {', '.join(f'{time(main, p, a, n):.0f}' for p, _ in before)} at 1, 4, 8 for 195.5, 140.9, 131.9")
    print("   at eight, told and read: " + "; ".join(f"{name} {time(run, 8, a, n):.0f} for {read}" for name, run, read in (("own-vectors", batch, "112.3, 109.8"), ("own-kept", kept, "102.9"), ("the constant", window, "100.5"))))
    for name, run in (("own-levels", levels), ("own-tree", whole), ("own-tree and the constant", fewer(whole, .95, .95)), ("evaluation, assembly and steps at half", fewer(window, 1, 1, .5))):
        base = kept if name in ("own-levels", "own-tree") else window
        print(f"   {name}: " + ", ".join(f"{time(run, p, a, n) / time(base, p, a, n):.2f}" for p in (4, 8, 16)) + " of the time without it at 4, 8, 16")
print("GB from memory and the least seconds they take at 1, 4, 8, 16")
for name, run in (("main before", main), ("own-kept and the constant", window), ("own-tree and the constant", fewer(whole, .95, .95))):
    g = [sum(d[k] for i, d in run.values()) for k in range(4)]; print(f"   {name:28s}", [round(x) for x in g], [round(x / B[p]) for x, p in zip(g, P)])
