"""stretch.py <deck.txt> <times> <out>: every time of a description that many times as long."""
import sys
deck, by, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
with open(out, "w") as f:
    for line in open(deck):
        w = line.split()
        if w and w[0] == "tran": w[1:] = [repr(float(x) * by) for x in w[1:]]
        elif w and w[0] == "vpulse": w[5:10] = [repr(float(x) * by) for x in w[5:10]]
        elif w and w[0] in ("vpwl", "vsin", "ipulse", "ipwl"): sys.exit(f"{w[0]}: not stretched")
        f.write(" ".join(w) + "\n" if w else line)
