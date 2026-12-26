"""How far a gate that only capacitors hold is told from its level, by the smallest resistor of its wire and by its capacitors.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] gate_level.py [stages a line, 1000]     half a minute
Each stage: a MOS1 without an oxide and so without a charge of its gate, a load of 1k to 100k, the gate on a wire of 2 to 20 nodes. One resistor of the wire is small, the others are 1k to 22k; one
or two capacitors go to the rails, no smaller than the line says. By hand: the capacitors divide the supply, for all began without charge, and no current flows in the wire.
Exit 1 while a stage is over 2 mV off. Main 2d149d05 is: the error goes as the conductance over the capacitance, ten times for ten of either, and now and then one is off by volts."""
import os, random, sys
from concurrent.futures import ThreadPoolExecutor
from floating_nodes import OURS, BEFORE, told
SMALL, LEAST = (0.005, 0.05, 0.5, 5.0, 50.0), (1e-15, 1e-14, 1e-13, 1e-12)


def stage(seed, small, least):
    r = random.Random(f"gate {seed}")
    count, supply = r.choice([2, 3, 5, 8, 20]), r.choice([1.2, 1.8, 3.3])
    ohms = [r.choice([1e3, 4.7e3, 1e4, 2.2e4]) for _ in range(count - 1)]
    ohms[r.randrange(count - 1)] = small
    ends = [(r.randrange(count), rail, least * r.choice([1, 1, 2, 5])) for rail in r.choice(["s", "s0", "ss"])]
    cards = [f"Vs s 0 {supply}", f"RD s d {r.choice([1e3, 1e4, 1e5])!r}", f"M1 d w{r.randrange(count)} 0 0 mn w={r.choice([1, 5, 20])}u l=1u", ".model mn nmos(level=1 vto=0.7 kp=100u lambda=0.02)"]
    cards += [f"RW{i} w{i} w{r.choice([i - 1, r.randrange(i)])} {o!r}" for i, o in enumerate(ohms, 1)] + [f"C{i} w{n} {rail} {c!r}" for i, (n, rail, c) in enumerate(ends)]
    return "gate\n" + "\n".join(cards) + "\n.op\n.end\n", supply * sum(c for _, rail, c in ends if rail == "s") / sum(c for *_, c in ends)


def off(seed, small, least, program):
    text, level = stage(seed, small, least)
    plots, _ = told(text, program)
    return abs(plots[0][1]["v(w0)"][0] - level) if plots else float("inf")


if __name__ == "__main__":
    if not OURS: sys.exit(__doc__)
    many, far = int(sys.argv[1]) if len(sys.argv) > 1 else 1000, 0
    for name, program in (("OURS", OURS), ("BEFORE", BEFORE)):
        if not program: continue
        print(f"{name}, {many} stages a line: nine in ten are within, over 2 mV, over 50 mV, over 0.5 V, the largest")
        for least in LEAST:
            for small in SMALL:
                with ThreadPoolExecutor(8) as pool: errors = sorted(pool.map(lambda s: off(s, small, least, program), range(many)))
                over = [sum(e > limit for e in errors) for limit in (2e-3, 5e-2, 0.5)]
                far += over[0] if program is OURS else 0
                print(f"  {least * 1e15:5g} fF, {small:5g} ohm  {errors[int(0.9 * many)] * 1e3:10.4f} mV {over[0]:5} {over[1]:5} {over[2]:5}  {errors[-1]:.3g} V")
    sys.exit(bool(far))
