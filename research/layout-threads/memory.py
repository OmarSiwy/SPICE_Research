"""memory.py: layout_rw as pieces, each with its longest chain of instructions (G) and its bytes from memory (GB, by the processor's counters), and the time by both.
time of a piece = ((a chain)^n + (bytes / rate)^n)^(1/n), n = 1 (nothing overlaps) or 1.5; plus, a direction behind an own factor, what the workers wait for each other.
a, the rate of one core and the rate of several are fitted to the quiet clocks of main; the rest is foretold."""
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
def time(run, p, a, b1, b, n, wait=0.0, times=1.0):
    k = P.index(p); t = 0
    for piece, (i, d) in run.items():
        x, y = a * i[k], d[k] / ((b1 if p == 1 or piece.endswith("!") else b) * times); t += (x ** n + y ** n) ** (1 / n)
    return t + (OWN * wait * 1e-3 if p > 1 and any(q.startswith("own rows") and not q.endswith("!") for q in run) else 0)
fits = {}
for n in (1, 1.5):
    r = least_squares(lambda v: [time(main, p, *v, n) - t for p, t in ((1, 195.5), (4, 140.9), (8, 131.9))], (.1, 20, 26), bounds=((.02, 5, 5), (.4, 60, 90))); fits[n] = r.x
    print(f"n {n}: {r.x[0]:.3f} s a G instruction, one core {r.x[1]:.1f} GB/s, several {r.x[2]:.1f}; quiet main told {', '.join(f'{time(main, p, *r.x, n):.0f}' for p in (1, 4, 8))} for 195.5, 140.9, 131.9")
    for p, m, c in ((1, 315.0, 299.1), (4, 161.4, 157.9), (8, 127.05, 109.8)):
        s = least_squares(lambda v: [time(main, p, *r.x, n, 0, v[0]) - m], (.7,), bounds=(.05, 3)).x[0]; told = time(batch, p, *r.x, n, 0, s)
        print(f"   of today, {p} workers: main's {m:.0f} asks for {s:.2f} of the quiet rates; own-vectors then {told:.0f} without waits, read {c:.0f}" + (f": {(c - told) / OWN * 1e3:.2f} ms a direction left for waits" if p > 1 else ""))
print("GB from memory at 1, 4, 8, 16:"); 
for name, run in (("main before", main), ("own-vectors", batch), ("own-kept", kept), ("own-levels", levels), ("own-tree", whole)): print(f"   {name:12s}", [round(sum(d[k] for i, d in run.values())) for k in range(4)])
print("\nforetold quiet, s at 1, 4, 8, 16 workers (n 1 / n 1.5)")
def show(name, run, wait=0.0): print(f"   {name:58s}" + "  ".join(f"{time(run, p, *fits[1], 1, wait):4.0f}/{time(run, p, *fits[1.5], 1.5, wait):3.0f}" for p in P))
show("main before", main); show("own-vectors, waits of 0.3 ms a direction", batch, .3); show("own-vectors, no waits", batch); show("and own-kept", kept); show("and own-levels", levels); show("own-tree with own-kept", whole)
show("own-vectors and own-kept, indices of two bytes", fewer(kept, .85, .80)); show("  and the matrix padded less", fewer(kept, .80, .75)); show("  and factors in half precision", fewer(kept, .73, .63)); show("own-tree with all three", fewer(whole, .73, .63))
show("own-kept and rows inside 1,024", fewer(kept, .95, .95)); show("  and indices of two bytes as counted, far steps cut in two", fewer(kept, .95 * .957, .95 * .90))
show("own-kept, evaluation, assembly and steps at half their bytes", fewer(kept, 1, 1, .5)); show("own-tree with all, and those at half", fewer(whole, .73, .63, .5))
# The other machine's four clocks: one core and eight workers at the deck's longest step; eight at half of it and at a fivehundredth of the run.
half = {"evaluation": ((0, 0, 55.8, 0), (0, 0, 485, 0)), "assembly": ((0, 0, 29.7, 0), (0, 0, 574, 0)), "steps": ((0, 0, 14.6, 0), (0, 0, 256, 0)), "rest": ((0, 0, 4.3, 0), (0, 0, 12, 0)), "held": ((0, 0, 145, 0), (0, 0, 1749, 0)), "own!": ((0, 0, 146.4, 0), (0, 0, 10515 * .0345, 0)), "making!": ((0, 0, 58.7, 0), (0, 0, 13, 0))}
long = {"evaluation": ((0, 0, 24.3, 0), (0, 0, 180, 0)), "assembly": ((0, 0, 9.8, 0), (0, 0, 189, 0)), "steps": ((0, 0, 4.1, 0), (0, 0, 71, 0)), "rest": ((0, 0, 3.6, 0), (0, 0, 7, 0)), "held": ((0, 0, 6.7, 0), (0, 0, 79, 0)), "own!": ((0, 0, 225.2, 0), (0, 0, 16905 * .0345, 0)), "making!": ((0, 0, 61.5, 0), (0, 0, 17, 0))}
for n in (1, 1.5):
    f = lambda v: [time(main, 1, *v, n) - 319, time(main, 8, *v, n) - 163, time(half, 8, *v, n) - 156, time(long, 8, *v, n) - 105]
    r = min((least_squares(f, (a, b, c), bounds=((.02, 2, 2), (.6, 200, 400))) for a in (.1, .3) for b in (10, 50) for c in (30, 150)), key=lambda r: r.cost)
    print(f"the lead's machine, n {n}: {r.x[0]:.3f} s a G, {r.x[1]:.0f} and {r.x[2]:.0f} GB/s; told {', '.join(f'{x + t:.0f}' for x, t in zip(r.fun, (319, 163, 156, 105)))} for 319, 163, 156, 105")
