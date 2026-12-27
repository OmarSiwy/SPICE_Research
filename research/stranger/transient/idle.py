"""Operating points that must not hang on what has nothing to do with them: the same circuit behind 0 to 5 resistors on nodes of their own. No other simulator is asked.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] idle.py [how many, 150] [first draw, 0]     half a minute
The circuits: a gate between two capacitors, the first of a loop of two stages, MOS1 with and without an oxide; the loop has two states, or one.
The truth: an idle resistor carries nothing and touches nothing, so all six points of a circuit are one, to 1 mV. Which of two states it is, is not judged.
27 December 2026: written after `espice`'s `gate_on_nothing.cir`, 4.089 V or 5.000 with such a resistor. On main bd40fd90 25 of 150 hang on them, by up to 5 V: whether anything feels the gate was
asked of each device at two drawn points, where a transistor was shut or its own forward junction drowned the gate's slope (DECISIONS C14).
Exit 1: a circuit whose points part."""
import os, random, sys
from concurrent.futures import ThreadPoolExecutor
from islands import run


def draw(seed):
    """The six decks of one circuit."""
    r = random.Random(seed)
    oxide, volts, up, down = r.choice(["", "", " tox=10n"]), r.choice([1.8, 3.3, 5]), r.choice([1, 3, 9]), r.choice([1, 3, 9])
    is_p, load, width = r.random() < 0.5, lambda: r.choice(["10k", "100k", "1meg"]), lambda: r.choice([1, 5, 20])
    head = f".model x pmos(level=1 vto=-{r.choice([.4, .6, .9])} kp=60u{oxide})\n.model y nmos(level=1 vto={r.choice([.4, .6, .9])} kp=100u{oxide})\nvdd vdd 0 {volts}\n"
    cards = f"m0 d g vdd vdd x w={width()}u l=1u\nr0 d 0 {load()}\n" if is_p else f"m0 d g 0 0 y w={width()}u l=1u\nr0 d vdd {load()}\n"
    cards += f"ca g vdd {up}f\ncb g 0 {down}f\nm1 e d 0 0 y w={width()}u l=1u\nr1 vdd e {load()}\nm2 d e 0 0 y w={width()}u l=1u\n"
    return [head + "".join(f"rq{k} q{k} 0 1k\n" for k in range(count)) + cards for count in range(6)]


def apart(program, seed):
    """How far the six points part, the most of any node; or nothing where one of them has no point."""
    points = [run(program, cards, ".op", False) for cards in draw(seed)]
    return None if None in points else max(max(at[node][0] for at in points) - min(at[node][0] for at in points) for node in ("g", "d", "e"))


if __name__ == "__main__":
    count, first = (int(word) for word in (sys.argv[1:] + ["150", "0"][len(sys.argv) - 1 :]))
    fault = False
    for name in ("BEFORE", "OURS"):
        if name in os.environ:
            with ThreadPoolExecutor(5) as pool:
                all_apart = list(pool.map(lambda seed: apart(os.environ[name], seed), range(first, first + count)))
            far = sorted(((volts, seed) for seed, volts in enumerate(all_apart, first) if volts and volts > 1e-3), reverse=True)
            print(f"{name:7} {len(far)} of {count} hang on idle resistors" + "".join(f", {volts:.2f} V in {seed}" for volts, seed in far[:4]) + f"; {all_apart.count(None)} without a point somewhere")
            fault = name == "OURS" and bool(far)
    sys.exit(fault)
