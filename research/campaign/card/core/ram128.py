#!/usr/bin/env python3
"""The memory of layout_100k at work: its deck in, the same circuit writing two words and reading them back out.

    python3 -I ram128.py layout_100k.tran.txt layout_rw.txt      the core's deck; .cir as the second name: ngspice's, from its .cir

layout_100k is RAM128 of Caravel's management core as extracted (research/testbed/sky130.py), its 45 inputs on pulses of
unrelated periods for 300 ps. Here the same 45 pins get what their names ask, in two cycles of 12 ns: 0xa5a5a5a5 written to
address 0x7f, which all seven address pins rise to, and read back. The clock is high for 7 ns, since a read settles some 6 ns
behind it with the extracted wires and the bench's transistors, and low for 5, since the latches take a word then. The pins are the SPEF's inputs in
its order, which is their names sorted; each driver's resistor was held against the SPEF's node of the same number. Nothing
but the pulses, the time, its step and the watched nodes changes.

    python3 -I ram128.py read answers.txt      the word on Do0 through a run's rows; at the end it must be 0xa5a5a5a5
"""
import sys

PINS = sorted([f"A0[{i}]" for i in range(7)] + ["CLK", "EN0"] + [f"Di0[{i}]" for i in range(32)] + [f"WE0[{i}]" for i in range(4)])
# The nodes of Do0, in the order of their sorted names.
OUT = dict(zip(sorted(f"Do0[{i}]" for i in range(32)), "701 714 721 733 735 752 754 765 778 780 796 703 807 818 811 829 839 836 860 880 886 896 801 908 914 917 923 932 940 946 950 957".split()))
PERIOD, HIGH, EDGE, STEP, END, WORD, ADDRESS = 12e-9, 7e-9, 50e-12, 20e-12, 19.4e-9, 0xA5A5A5A5, 0x7F


def pulse(pin):
    """delay, width and period of a pin's pulse from 0 to the supply."""
    name, bit = pin.split("0[")[0], int(pin.split("[")[1][:-1]) if "[" in pin else 0
    if name == "CLK":
        return 0.5e-9, HIGH - EDGE, PERIOD
    if name == "EN0":
        return 0.1e-9, 1e-6, 2e-6
    if name == "WE":
        return 0.1e-9, PERIOD - EDGE, 1e-6                          # the first cycle
    high = (ADDRESS if name == "A" else WORD) >> bit & 1
    return 0.15e-9 if high else 1e-6, 1e-6, 4e-6                    # 0.35 ns before the clock, and there it stays


def read(path):
    """Prints Do0 each nanosecond; returns whether the word written stands on it at the end, every bit at its level."""
    columns, level = None, None
    for line in open(path):
        words = line.split()
        if words[:1] == ["columns"]:
            columns = [words[1:].index(f"v(n{OUT[f'Do0[{i}]']})") for i in range(32)]
        elif words[:1] == ["row"]:
            now, bits = float(words[1]), [float(words[1 + c]) for c in columns]
            word = sum((v > 0.6) << i for i, v in enumerate(bits))
            if level != int(now * 1e9):
                print(f"{now * 1e9:6.2f} ns  {word:08x}")
            level = int(now * 1e9)
    moving = sum(0.12 < v < 1.08 for v in bits)
    print(f"{now * 1e9:6.2f} ns  {word:08x}, {moving} bits off their level")
    return word == WORD and moving == 0


def main():
    if sys.argv[1] == "read":
        sys.exit(not read(sys.argv[2]))
    source, to = sys.argv[1:]
    ngspice, out = to.endswith(".cir"), []
    for line in open(source):
        words = line.split()
        if words and ("pulse(" in line if ngspice else words[0] == "vpulse"):
            node = words[1]
            delay, width, period = pulse(PINS[int(node[2:])])
            values = f"{delay!r} {EDGE!r} {EDGE!r} {width!r} {period!r}"
            line = f"{words[0]} {node} 0 pulse(0.0 1.2 {values})\n" if ngspice else f"vpulse {node} 0 0.0 1.2 {values}\n"
        elif words[:1] == ["tran"]:
            line = f"tran {STEP!r} {END!r}" + (" uic" if "uic" in words else "") + "\n"
        elif words[:1] in (["watch"], ["wrdata"]):
            nodes = [f"in{PINS.index(p)}" for p in ("CLK", "WE0[0]", "A0[0]", "Di0[0]")] + ["n" + n for n in OUT.values()]
            line = "watch vdd " + " ".join(nodes) + "\n" if words[0] == "watch" else "wrdata layout_rw.data " + " ".join(f"v({n})" for n in ["vdd"] + nodes) + "\n"
        out.append(line)
    open(to, "w").write("".join(out))


if __name__ == "__main__":
    main()
