"""Operating points of transistor stages whose gates hang on wires of small resistors, against the same circuit with every such wire as one node. No other simulator is asked.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] drawn_together.py [how many, 1500] [first draw, 0]     a minute
The circuits: one to three stages in a row, BSIM4, BSIM3 or MOS1 without an oxide, the BSIM4 plain, with the resistances of their gate and bulk, or with a gate that leaks; each gate net hangs on capacitors to the supplies,
to the stage before and to its own output, and in half of them on a leak of 1e9 to 1e16 ohm or on a shut transistor. Every gate's net is two to four nodes on resistors of 1 micro-ohm to 10 kilohm.
The truth: no direct current flows along a gate's wire, so drawing it together moves nothing. (An output is one node: its wire carries the stage's own current.) Half are asked at tight tolerances, to 1e-5 V, half as they
come, to 5 mV: a stage turns the last tenth of `reltol` at its gate into that much. A circuit that has no point as one node is not judged.
26 December 2026: written after `digital_pll`, whose net behind a wire of 33 ohm stood 0.11 V off on main without a word (DECISIONS C19).
Exit 1: a point that is another than the one node's, or no point where BEFORE has the right one."""
import collections, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

MODELS = {
    "bsim4": ("nmos(level=54 toxe=1.8n vth0=0.3 k1=0.5{})", "pmos(level=54 toxe=1.8n vth0=-0.35 k1=0.5{})"),
    "bsim3": ("nmos(level=8 tox=4n vth0=0.4{})", "pmos(level=8 tox=4n vth0=-0.45{})"),
    "mos1": ("nmos(level=1 vto=0.4 kp=200u lambda=0.05{})", "pmos(level=1 vto=-0.4 kp=80u lambda=0.05{})"),
}


def draw(seed):
    r = random.Random(f"drawn together {seed}")
    size = lambda low, high: f"{10 ** r.uniform(low, high):.3g}"
    kind = r.choice(("bsim4", "bsim4", "bsim4", "bsim3", "mos1"))
    inner = r.choice(("", " rgatemod=1 rshg=0.1", " rgatemod=1 rshg=5 rbodymod=1", " rgatemod=2 rshg=1k igcmod=1 igbmod=1")) if kind == "bsim4" else ""
    cards = [f"va a 0 {r.choice((1.2, 1.5, 1.8))}"] + [f".model {name} {text.format(inner)}" for name, text in zip(("nch", "pch"), MODELS[kind])]
    nets, before = {}, "a"

    def net(name):
        count = r.randint(2, 4)
        cards.extend(f"rw{name}{k} {name}_{r.randrange(k)} {name}_{k} {size(-6, 4)}" for k in range(1, count))
        nets[name] = count
        return lambda: f"{name}_{r.randrange(count)}"

    for stage in range(r.randint(1, 3)):
        gate, out = net(f"g{stage}"), lambda name=f"o{stage}": name
        cards += [f"mp{stage} {out()} {gate()} a a pch w={size(-6.4, -5)} l=100n", f"mn{stage} {out()} {gate()} 0 0 nch w={size(-6.7, -5.3)} l=100n"]
        for k, end in enumerate([before, r.choice(("0", "a"))] + [r.choice(("0", "a", out()))] * r.randint(0, 2)):
            cards.append(f"c{stage}{k} {end} {gate()} {size(-17, -13)}")
        if r.random() < 0.25:
            cards.append(f"rl{stage} {gate()} {r.choice(('0', 'a'))} {size(9, 16)}")
        elif r.random() < 0.33:
            cards.append(r.choice((f"ml{stage} {gate()} 0 0 0 nch w=1u l=100n", f"ml{stage} {gate()} a a a pch w=1u l=100n")))
        if r.random() < 0.3:
            cards.append(f"ro{stage} {out()} 0 {size(4, 9)}")
        before = out()
    tight = r.random() < 0.5
    if tight:
        cards.append(".options reltol=1e-6 vntol=1e-9 abstol=1e-15")
    return "\n".join(cards), nets, tight


def run(program, cards):
    with tempfile.NamedTemporaryFile("w", suffix=".cir", dir="/dev/shm") as deck:
        deck.write(f"drawn\n{cards}\n.op\n.end\n")
        deck.flush()
        done = subprocess.run([program, deck.name, "threads=1"], capture_output=True, text=True)
    said = done.stdout + done.stderr
    return None if "no operating point" in said or done.returncode else {name: float(volts) for name, volts in re.findall(r"v\((g\w+)\)\s+(\S+)", said)}


def ask(program, seed):
    cards, nets, tight = draw(seed)
    one = run(program, re.sub(r"\b(g\d)_\d\b", r"\1", re.sub(r"(?m)^rw.*\n", "", cards)))
    if one is None:
        return "not judged", 0
    wires = run(program, cards)
    if wires is None:
        return "no point", 0
    far = max(abs(wires[f"{net}_{k}"] - one[net]) for net, count in nets.items() for k in range(count))
    return "right" if far <= (1e-5 if tight else 5e-3) else "WRONG", far


if __name__ == "__main__":
    count, first = (int(word) for word in (sys.argv[1:] + ["1500", "0"][len(sys.argv) - 1:]))
    programs, told = [name for name in ("BEFORE", "OURS") if name in os.environ], {}
    for name in programs:
        with ThreadPoolExecutor(6) as pool:
            told[name] = list(pool.map(lambda seed: ask(os.environ[name], seed), range(first, first + count)))
        print(name, dict(collections.Counter(word for word, _ in told[name])), f"farthest {max(far for _, far in told[name]):.3g} V")
    faults = [k for k, (word, _) in enumerate(told["OURS"]) if word == "WRONG" or word == "no point" and "BEFORE" in told and told["BEFORE"][k][0] == "right"]
    for k in faults[:40]:
        print("FAULT", first + k, *told["OURS"][k], "BEFORE", *(told["BEFORE"][k] if "BEFORE" in told else ()))
    print(len(faults), "faults in", count, "circuits")
    sys.exit(bool(faults))
