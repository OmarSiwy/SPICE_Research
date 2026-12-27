"""Every element alone in a circuit, two of a kind, and beside one source, under every card: what divides by a count of nothing shows here and nowhere else.
OURS=<circuit-spice> [BEFORE=<circuit-spice>] alone.py     a minute. Asked of OURS by itself: it ends by an exit code of its own, 0, 1 or 2, and never by a signal; where that is not 0 it says why; it ends within 20 seconds of the processor; and what it tells with exit 0 holds no nan.
With BEFORE the bytes are held against each other as well. 26 December 2026, main 5fd8ed93: `.sens` beside a diode, a transistor, a B or a switch alone ended by signal 8 without a word, 22 of 2,263; and 13 ended with 1 and no word why, `.trannoise` at a node that no capacitance holds, whose noise has no bound, and an E that hangs on itself under `uic`. Exit 1 where one of these fails."""
import collections, itertools, os, re, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

ELEMENTS = {
    "V": "v1 a 0 dc 1 ac 1 sin(1 1 1meg)", "V of nothing": "v1 a 0", "I": "i1 0 a dc 1m ac 1", "R": "r1 a 0 1k", "C": "c1 a 0 1p", "L": "l1 a 0 1n", "D": "d1 a 0 d\n.model d d", "M1": "m1 a a 0 0 n\n.model n nmos", "BSIM3": "m1 a a 0 0 n w=1u l=1u\n.model n nmos level=8 version=3.3.0",
    "BSIM4": "m1 a a 0 0 n w=1u l=1u\n.model n nmos level=14 version=4.8.2", "Q": "q1 a a 0 q\n.model q npn", "VBIC": "q1 a a 0 0 q\n.model q npn level=4", "J": "j1 a 0 0 j\n.model j njf", "Z": "z1 a 0 0 z\n.model z nmf", "E": "e1 a 0 a 0 .5", "E of itself": "e1 a 0 a 0 1", "G": "g1 a 0 a 0 1m", "F": "v1 b 0 0\nf1 a 0 v1 1",
    "H": "v1 b 0 0\nh1 a 0 v1 1", "B volts": "b1 a 0 v=1", "B amperes": "b1 a 0 i=v(a)*1m", "T": "t1 a 0 b 0 z0=50 td=1n", "O": "o1 a 0 b 0 o\n.model o ltra r=1 l=1n c=1p len=1", "S": "s1 a 0 a 0 s\n.model s sw vt=1", "W": "v1 b 0 0\nw1 a 0 v1 w\n.model w csw it=1m", "K": "l1 a 0 1u\nl2 b 0 1u\nk1 l1 l2 .9", "a call of nothing": "x1 a s\n.subckt s p\n.ends", "nothing": "",
}
CARDS = [".op", ".op\n.save v(a)", ".dc v1 0 1 .5", ".dc temp 0 50 25", ".ac dec 1 1 1k", ".ac lin 1 1 1", ".tran 1n 10n", ".tran 1n 10n uic", ".noise v(a) v1 dec 1 1 1k", ".tf v(a) v1", ".sens v(a)", ".pz a 0 a 0 vol pz", ".pz v(a) v1", ".pz", ".pss 1meg", ".hb 1meg", ".hb v(a) 1meg 4", ".hb 1meg 4\n.hbac dec 1 1k 10k", ".hb 1meg 4\n.hbnoise v(a) v1 dec 1 1k 10k",
         ".pac 1meg dec 1 1k 10k", ".pnoise v(a) v1 dec 1 1k 10k 1meg", ".op\n.mc 3 .1", ".op\n.temp 0 50", ".tran 1n 10n\n.trannoise v(a)", ".tran 1n 5u\n.four 1meg v(a)", ".tran 1n 5u\n.fft v(a) np=64", ".sp dec 1 1meg 1g", ".tran 1n 10n\n.meas tran x max v(a)", ".op\n.ic v(a)=1", ".op\n.nodeset v(a)=1", ""]


def decks():
    for (name, element), card in itertools.product(ELEMENTS.items(), CARDS):
        yield f"{name}, {card.split(chr(10))[-1]}", f"alone\n{element}\n{card}\n.end\n"
        first = element.split("\n")
        if element and not name.startswith(("F", "H", "W", "K")):
            twice = first[0].replace("1", "7", 1)
            yield f"two of {name}, {card.split(chr(10))[-1]}", f"alone\n{element}\n{twice}\n{card}\n.end\n"
        if element and not re.search(r"(?m)^v1 ", element):
            yield f"{name} beside a source, {card.split(chr(10))[-1]}", f"alone\nv1 s 0 dc 1 ac 1 sin(1 1 1meg)\nrs s a 1k\n{element}\n{card}\n.end\n"


def run(program, text):
    def bound():
        resource.setrlimit(resource.RLIMIT_CPU, (20, 20))
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/d.sp", "w").write(text)
        done = subprocess.run([program, "d.sp", "out=o.data", "threads=1"], cwd=folder, capture_output=True, preexec_fn=bound)
        return done.returncode, done.stdout, done.stderr, {name: open(f"{folder}/{name}", "rb").read() for name in sorted(os.listdir(folder)) if name != "d.sp"}


def main():
    programs = [os.environ["OURS"], *([os.environ["BEFORE"]] if "BEFORE" in os.environ else [])]
    jobs, count, faults, other = list(decks()), collections.Counter(), collections.defaultdict(list), 0
    with ThreadPoolExecutor(8) as pool:
        for (name, text), (ours, *before) in zip(jobs, pool.map(lambda job: [run(program, job[1]) for program in programs], jobs)):
            count[ours[0]] += 1
            if ours[0] in (-9, -24):
                faults["no end in 20 s"].append(name)
            elif ours[0] < 0:
                faults[f"signal {-ours[0]}"].append(name)
            elif ours[0] not in (0, 1, 2):
                faults[f"exit {ours[0]}"].append(name)
            elif ours[0] and not re.search(rb"refused: \S|warning: \S", ours[1] + ours[2]):
                faults["not 0 and no word why"].append(name)
            # A distortion of nothing and a noise over a gain of nothing are nan in ngspice 47 as well.
            elif ours[0] == 0 and not re.search(r"\.four|\.fft|noise", name) and re.search(rb"(?i)\bnan\b", ours[1] + b"".join(ours[3].values())):
                faults["nan told as an answer"].append(name)
            other += bool(before) and before[0] != ours
            if before and before[0] != ours:
                print(f"DIFFERENT {name}: was {[line for line in (before[0][1] + before[0][2]).split(b'\n') if line not in (ours[1] + ours[2]).split(b'\n')][:3]}, is {[line for line in (ours[1] + ours[2]).split(b'\n') if line not in (before[0][1] + before[0][2]).split(b'\n')][:3]}")
    for what, names in sorted(faults.items()):
        print(f"FAULT {what}: {len(names)}: " + "; ".join(names[:40]))
    print(f"{len(jobs)} circuits: {sum(map(len, faults.values()))} faults" + (f", {other} different" if len(programs) > 1 else "") + f"; by exit {dict(count)}")
    return bool(faults) or bool(other)


if __name__ == "__main__":
    sys.exit(main())
