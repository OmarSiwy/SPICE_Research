"""vary.py <deck> <out> [w=<share>] [vth=<volts>] [c=<share>] [seed=1] [scale=1]   the deck with its parts nearly equal: every width off by a normal share,
every threshold by a normal shift (`delvto`), every capacitor by a uniform share. `scale` multiplies all three on the same draws, so a run at scale=0.01
shows the first order of the one at 1."""
import random, re, sys
from contract import number

def vary(text, w=0.0, vth=0.0, c=0.0, seed=1, scale=1.0):
    draw = random.Random(seed); out = []
    for line in text.split("\n"):
        k = line[:1].lower()
        if k == "m":
            a, b = draw.gauss(0, 1), draw.gauss(0, 1)
            if w: line = re.sub(r"(?i)\bw=(\S+)", lambda m: f"w={number(m[1]) * (1 + scale * w * a):.17g}", line, count=1)
            if vth: line += f" delvto={scale * vth * b:.17g}"
        elif k == "c" and c:
            f = line.split(); f[3] = format(number(f[3]) * (1 + scale * c * draw.uniform(-1, 1)), ".17g"); line = " ".join(f)
        out.append(line)
    return "\n".join(out)

if __name__ == "__main__":
    given = dict(a.split("=") for a in sys.argv[3:])
    open(sys.argv[2], "w").write(vary(open(sys.argv[1]).read(), **{k: (int if k == "seed" else float)(v) for k, v in given.items()}))
