"""Loops of voltage sources and coils, which have no point or none of their own: what is named after the failed run, in what words and what order, and how long it takes. Drawn circuits with one to four loops, through calls, beside capacitors and formulas, coils and sources in any order; then single loops of up to 100,000.
OURS=<circuit-spice> BEFORE=<circuit-spice> loops.py [draws, 2000]     a minute. The oracle is BEFORE; of the large ones the processor's seconds are printed beside each other. Exit 1 where words, names, order or an exit code differ, or a large loop takes over twice the time."""
import collections, os, random, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
P = [os.environ["OURS"], os.environ["BEFORE"]]


def draw(seed):
    r = random.Random(f"loops {seed}")
    nodes = ["0", *(f"n{k}" for k in range(r.randint(2, 12)))]
    cards, count = [], 0

    def branch(a, b, inside=False):
        nonlocal count
        count += 1
        kind = r.choice("vvvllleehbt" if not inside else "vl")
        volts = r.choice(("0", "1", "1", "2", "sin(0 1 1meg)", "dc 1 ac 1"))
        other = r.choice(nodes)
        return {"v": f"v{count} {a} {b} {volts}", "l": f"l{count} {a} {b} {r.choice(('1n', '1u', '1m'))}", "e": f"e{count} {a} {b} {other} 0 {r.choice((0, 1, 2))}", "h": f"h{count} {a} {b} vs 1", "b": f"b{count} {a} {b} v={r.choice(('1', 'v(' + other + ')*2'))}", "t": f"t{count} {a} {b} {other} 0 z0=50 td=1n"}[kind]
    for _ in range(r.randint(1, 4)):
        around = r.sample(nodes, min(len(nodes), r.randint(1, 6)))
        for at, node in enumerate(around):
            to = around[(at + 1) % len(around)]
            if node == to:
                to = "0"
            if r.random() < 0.25:
                if r.random() < 0.5:
                    node, to = to, node
                cards.append(f"x{len(cards)} {node} {to} {r.choice(('one', 'two', 'deep'))}")
            else:
                cards.append(branch(node, to) if r.random() < 0.5 else branch(to, node))
        if r.random() < 0.4:  # not closed
            cards.pop()
    cards += [f"r{k} {node} 0 {r.choice(('1k', '1meg'))}" for k, node in enumerate(nodes[1:])] + [f"c{k} {r.choice(nodes)} {r.choice(nodes[1:])} 1p" for k in range(r.randint(0, 3))]
    r.shuffle(cards)
    more = [".subckt one p q\nl1 p q 1u\n.ends", ".subckt two p q\nv1 p m 1\nl2 m q 1u\nr1 m 0 1k\n.ends", ".subckt deep p q\nx1 p w one\nx2 w q two\n.ends", "vs s 0 1", "rs s 0 1k"]
    return "\n".join(["drawn", *more, *cards, r.choice((".op", ".op", ".tran 1n 20n", ".tran 1n 20n uic", ".ac dec 1 1k 1meg", ".dc vs 0 1 .5", ".noise v(n0) vs dec 1 1k 1meg", ".tf v(n0) vs")), ".end", ""])


def run(program, text):
    def bound():
        resource.setrlimit(resource.RLIMIT_CPU, (120, 120))
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/d.sp", "w").write(text)
        before = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
        done = subprocess.run([program, "d.sp", "out=o.data", "threads=1"], cwd=folder, capture_output=True, preexec_fn=bound)
        spent = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - before
        return (done.returncode, done.stdout, done.stderr, {name: open(f"{folder}/{name}", "rb").read() for name in sorted(os.listdir(folder)) if name != "d.sp"}), spent


def main():
    count, other, named = collections.Counter(), 0, collections.Counter()
    with ThreadPoolExecutor(8) as pool:
        for seed, (ours, before) in enumerate(pool.map(lambda seed: [run(program, draw(seed))[0] for program in P], range(int(sys.argv[1]) if len(sys.argv) > 1 else 2000))):
            count[{0: "whole", 1: "not complete", 2: "refused"}.get(before[0], str(before[0]))] += 1
            named["a loop is named" if b"loop" in before[1] + before[2] else "no loop is named"] += 1
            if ours != before:
                other += 1
                if other <= 10:
                    print(f"OTHER draw {seed}: BEFORE {before[0]}, OURS {ours[0]}\n   was {(before[1] + before[2])[-300:]!r}\n   is  {(ours[1] + ours[2])[-300:]!r}")
    print(f"{sum(count.values())} drawn circuits: {other} different; BEFORE: {dict(count)}, {dict(named)}")
    ring = lambda n, kind, mixed=False: "a large loop\n" + "".join((f"l{k} n{k} n{(k + 1) % n} 1u\n" if kind == "l" or mixed and k % 3 else f"v{k} n{k} n{(k + 1) % n} {1 if k == 7 else 0}\n") for k in range(n)) + "r1 n0 0 1k\n.op\n.end\n"
    lasso = lambda n: "a long tail and a small loop\nv0 n0 0 1\n" + "".join(f"l{k} n{k - 1} n{k} 1u\n" for k in range(1, n)) + f"v1 n{n - 1} m 1\nl0 m n{n - 1} 1u\nr1 m 0 1k\n.op\n.end\n"
    calls = lambda n: "a loop through calls\n.subckt c a b\nv1 a m 1\nl1 m b 1u\n.ends\n" + "".join(f"x{k} n{k} n{(k + 1) % n} c\n" for k in range(n)) + "r1 n0 0 1k\n.op\n.end\n"
    for name, text in ((f"{what} of {n}", make(n)) for n in (1000, 10_000, 100_000) for what, make in (("sources", lambda n: ring(n, "v")), ("coils", lambda n: ring(n, "l")), ("both", lambda n: ring(n, "v", True)), ("a tail", lasso), ("calls", calls))):
        (ours, mine), (before, theirs) = (run(program, text) for program in P)
        slow = mine > 2 * theirs + 0.2
        other += ours != before or slow
        print(f"{name:20} exit {before[0]}, {'the same bytes' if ours == before else 'OTHER BYTES'}; {theirs:.2f} s before, {mine:.2f} s now{'  SLOWER' if slow else ''}; {(before[2] or before[1]).decode().strip().split(chr(10))[-1][:90]}", flush=True)
    return other > 0


if __name__ == "__main__":
    sys.exit(main())
