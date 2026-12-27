"""Plain amplifier stages, BSIM4 or MOS1 without an oxide, whose gate hangs on a wire of two to six nodes that capacitors alone hold: drawn, the truth by the charge.
OURS=<circuit-spice> NG=<ngspice 47> plain_gates.py [how many, 3000] [first draw, 0]     half a minute
The truth: the wire keeps the charge it began with, none. ngspice has a source of volts in the wire's place, which rises with the supply to the level we tell: what it gives is the gate's charge, and with
the capacitors' own it must come to nothing. A slow rise with the wire itself is no judge here: ngspice's steps lose charge, and it ends 0.1 to 0.6 V from itself at another step.
27 December 2026: `sprack`'s draws (its `silent.py`). Of 3,077 with a BSIM4 main bd40fd90 told 1,221 over 1 mV off, up to 5 V, without a word: DECISIONS C17, "A pivot that rounding made".
Exit 1: a level off its charge by over 1 mV and `reltol` of the supply, or none."""
import os, random, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../switches"))
from rest import run


def draw(seed):
    """(cards, the supply, the capacitors)"""
    r = random.Random(f"silent {seed}")
    supply, count = r.choice([1.2, 1.8, 3.3, 5]), r.choice([2, 3, 4, 6])
    ohms, model, node = lambda low, high: float("%.3g" % 10 ** r.uniform(low, high)), r.choice(["bn", "mn"]), lambda: f"w{r.randrange(count)}"
    cards = [f"Vdd s 0 {supply}", f"R1 a s {ohms(-1, 2)!r}", f"R2 g 0 {ohms(-2, 1)!r}", f"R3 d {r.choice(['a', 's'])} {ohms(1, 4.5)!r}", f"M1 d {node()} g 0 {model} w={r.choice([1, 10])}u l=1u"]
    cards += [f"RW{i} w{i} w{r.choice([i - 1, r.randrange(i)])} {ohms(-3, 5)!r}" for i in range(1, count)]
    capacitors = [(node(), r.choice("asa0"), float("%.2g" % 10 ** r.uniform(-12, -8))) for _ in range(r.choice([1, 1, 2]))]
    return cards + [f"C{i} {a} {b} {c!r}" for i, (a, b, c) in enumerate(capacitors)] + [".model bn nmos(level=54 version=4.8)", ".model mn nmos(level=1 vto=.7 kp=1e-4)"], supply, capacitors


def off(seed):
    """How many volts the wire of draw `seed` is told off its charge, and how many it may be; None without a point."""
    cards, supply, capacitors = draw(seed)
    status, _, plots = run("\n".join(["plain", *cards, ".op", ".end", ""]))
    if status or not plots: return None
    here = {"0": 0.0, **{name[2:-1]: volts[0] for name, volts in plots[0][1].items() if name.startswith("v(")}}
    held = [re.sub(r"\bw\d+\b", "w", card) for card in cards[1:] if not re.match(r"RW|C", card)]
    held += [f"Vdd s 0 pwl(0 0 1 {supply} 3 {supply})", f"Vx w 0 pwl(0 0 1 {here['w0']!r} 3 {here['w0']!r})", ".options reltol=1e-6 abstol=1e-18 method=gear", ".tran 2m 1.2 0 2m uic"]
    said = subprocess.run([os.environ["NG"], "-b"], input="\n".join(["held", *held, ".control", "run", "meas tran q integ i(vx) from=0 to=1.2", ".endc", ".end", ""]), capture_output=True, text=True, timeout=120).stdout
    given = -float(re.search(r"(?m)^q\s*=\s*(\S+)", said)[1])
    return abs(sum(c * (here[a] - here[b]) for a, b, c in capacitors) + given) / sum(c for *_, c in capacitors), 1e-3 * max(1, supply)


if __name__ == "__main__":
    many, first = (int(word) for word in (sys.argv[1:] + ["3000", "0"][len(sys.argv) - 1:])[:2])
    with ThreadPoolExecutor(6) as pool: found = list(zip(range(first, first + many), pool.map(off, range(first, first + many))))
    faults = [(seed, told) for seed, told in found if told is None or told[0] > told[1]]
    print(f"{len(faults)} faults in {many} stages, {sum(told is not None and told[0] > 1e-3 for _, told in found)} over 1 mV off, the farthest {max((told[0] for _, told in found if told), default=0):.3g} V", faults[:8])
    sys.exit(bool(faults))
