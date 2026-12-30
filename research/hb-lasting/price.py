#!/usr/bin/env python3
"""The price of the check of P25 on the whole command: python3 price.py <the program before> <the program now> [clock] [copies=<times>] [unlike=<spread>] [name=<part of a name>]
Circuits of a thousand devices and more that leave a push a way back, folded and whole, by both cards: instructions on one thread, before and now, and what is said. `clock.py` has
those that leave none. With `clock`, under timed.sh, the least time of nine turns (four of the large) and the peak, on one thread and on four, beside a second copy of the program before.
`copies=10` has ten times as many of each part, `copies=0.1` a tenth; with `unlike=0.1` each device has a size of its own, off by a tenth on the average. Needs perf."""
import os
import random
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import judge  # noqa: E402
from judge import MOS, inverter  # noqa: E402

OPTIONS = dict(word.split("=", 1) for word in sys.argv[3:] if "=" in word)


def copies(text, count, shared):
    """`count` copies of the elements of `text`, whose nodes but those of `shared` are each copy's own."""
    out, dice, spread = [], random.Random(1), float(OPTIONS.get("unlike", 0))
    # The value of a resistor, a capacitor and a transistor's width.
    sized = lambda line: re.sub(r"(?<=w=)[\d.]+(?=u)|(?<= )[\d.]+(?=[a-z]*$)", lambda found: f"{float(found[0]) * dice.gauss(1, spread):.6g}", line, count=1) if spread and line[0] in "mrc" else line
    for k in range(max(int(count * float(OPTIONS.get("copies", 1))), 1)):
        for line in filter(None, text.split("\n")):
            words = sized(line).split()
            nodes = {"m": 4, "q": 3, "b": 2, "g": 4}.get(words[0][0], 2)
            out.append(" ".join([f"{words[0]}x{k}"] + [node if node in shared else f"{node}x{k}" for node in words[1:1 + nodes]] + [re.sub(r"v\((\w+)\)", lambda m: m[0] if m[1] in shared else f"v({m[1]}x{k})", word) for word in words[1 + nodes:]]))
    return "\n".join(out) + "\n"


def every():
    from fooled import divider_of_currents
    one = divider_of_currents("5f", "1g", 1).split("\n")
    is_head = re.compile(r"\.model|vdd|vc |vb ")
    head, body = "\n".join(filter(is_head.match, one)) + "\n", "\n".join(line for line in one if line and not is_head.match(line))
    yield "80 dividers that divide", head + copies(body, 80, ("v", "0", "c", "cb")), "1g"
    # Biased by its own output: a loop with gain that lasts.
    stage = "rd v d 5k\nm d g 0 0 n w=4u l=0.1u\nrf d g 100k\ncf d g 2f\ncd d 0 5f\nrl d o 2k\nco o 0 10f\nci in g 50f"
    yield "300 stages fed back", MOS + "vdd v 0 1.1\nvin in 0 sin(0 0.05 100meg)\n" + copies(stage, 300, ("v", "0", "in")), "100meg"
    pair = "rl v a 3k\nrr v b 3k\nma a inp t 0 n w=4u l=0.1u\nmb b inn t 0 n w=4u l=0.1u\nmt t vb 0 0 n w=8u l=0.1u\nca a 0 5f\ncb b 0 5f\nct t 0 5f\nmc v a y 0 n w=4u l=0.1u\nry y 0 5k\ncy y 0 10f"
    yield "300 steered pairs", MOS + "vdd v 0 1.1\nvb vb 0 0.55\nvp inp 0 sin(0.8 0.05 100meg)\nvn inn 0 sin(0.8 -0.05 100meg)\n" + copies(pair, 300, ("v", "0", "vb", "inp", "inn")), "100meg"
    ring = "".join(inverter(k, f"n{k}", f"n{(k + 1) % 5}").replace("mn", "ma").replace("mp", "mb") + f"c{k} n{k} 0 5f\n" for k in range(5))
    yield "120 rings at rest", MOS + "vdd v 0 sin(1.1 0.02 1g)\n" + copies(ring, 120, ("v", "0")), "1g"
    cell = "c x 0 1n\nb x 0 i='0.5m*v(x)+1m*v(x)*v(x)*v(x)+2m*v(s)'\nbs 0 s i='0.001m*v(x)'"
    yield "1000 cells on a line", "ik 0 s sin(0 1u 1meg)\nrs s 0 1k\n" + copies(cell, 1000, ("0", "s")), "1meg"


def clock(before, now):
    programs = {"before": before, "now": now, "copy": before}
    with tempfile.TemporaryDirectory() as folder:
        for name, deck, tone in every():
            for card, option in ((card, option) for card in (f".hb {tone} 8", f".pss {tone} 64") for option in ("", ".options fold=0\n")):
                with open(f"{folder}/d.cir", "w") as file:
                    file.write(f"t\n{deck}{option}{card}\n.end\n")
                for threads in (1, 4):
                    least, peak = dict.fromkeys(programs, 1e99), {}
                    for turn in range(9 if float(OPTIONS.get("copies", 1)) < 5 else 4):
                        for own in list(programs)[:: 1 if turn % 2 else -1]:
                            began = time.perf_counter()
                            run = subprocess.Popen([programs[own], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", f"threads={threads}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                            used = os.wait4(run.pid, 0)[2]
                            least[own], peak[own] = min(least[own], time.perf_counter() - began), used.ru_maxrss / 1024
                    print(f"{name:26} {card:14} {'whole' if option else 'folded':6} {threads} threads: {1e3 * least['before']:7.1f} ms, now {least['now'] / least['before']:.3f} of it, the copy {least['copy'] / least['before']:.3f}; peak {peak['now'] / peak['before']:.3f} of {peak['before']:.0f} MB", flush=True)


if __name__ == "__main__":
    before, now = sys.argv[1:3]
    if "clock" in sys.argv:
        sys.exit(clock(before, now))
    worst = 0
    for name, deck, tone in every():
        if OPTIONS.get("name", "") not in name:
            continue
        for card in (f".hb {tone} 8", f".pss {tone} 64"):
            for option in ("", ".options fold=0\n"):
                old, new = (judge.counted(one, f"t\n{deck}{option}{card}\n.end\n", None) for one in (before, now))
                push = judge.SAYS.search(new[2])
                worst = max(worst, new[0] / old[0])
                print(f"{name:26} {card:14} {'whole' if option else 'folded' if 'run as' in new[2] else 'as told':8} {old[0] / 1e6:9.1f} M to {new[0] / 1e6:9.1f}, {new[0] / old[0]:.3f}"
                      f" {'' if old[1] == new[1] else 'OTHER BYTES'} {'NO ANSWER' if 'NOT COMPLETE' in new[2] else push[0][23:90] if push else 'noted' if 'every way' in new[2] else 'P15' if 'not kept' in new[2] else 'silent'}", flush=True)
    print(f"{worst:.3f} at most")
