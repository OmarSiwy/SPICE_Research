"""What a number may look like, in every place where one stands: signs and points alone, exponents that run into a unit or into nothing, digits of other alphabets, letters beyond ASCII in UTF-8 and in Latin-1, digits in names. Two programs byte by byte, by edges.py's `run`.
OURS=<circuit-spice> BEFORE=<circuit-spice> digits.py [show]     half a minute. The oracle is BEFORE. Exit 1 where anything differs."""
import collections, os, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import edges

WORDS = """1 0 00 007 1. .1 0.1 . + - +. -. +1 -1 +-1 -+1 --1 ++1 1.. 1..2 1.2.3 .1.2 ..1 1e 1e+ 1e- 1e. 1e1 1e+1 1e-1 1e1.5 1e1e1 1e+-1 1ee1 1E3 1e03 1e+03 1e 3 e3 e .e3 -e3 1e3k 1e3meg 1ek 1e3e 1e-3m 1ek3 1e9999999999 1e-9999999999 1e99999999999999999999
1k 1K 1k5 1k.5 1.5k 1.k 1kk 1k-1 1k+1 1m 1M 1meg 1MEG 1me 1mega 1megohm 1meg5 1mil 1mi 1g 1t 1x 1u 1n 1p 1f 1a 1z 1d 1d3 1D3 1q 1kohm 1ohm 1volt 1k_ 1_000 1_ _1 1'000 1,000 1:2 1/2 1*2 1%  0x10 0b101 0o7 1h 1i 1j inf nan INF infinity -inf 1#2 1$2 1@2 1! 1~ 1^2 1&2 1|2 1<2 1>2 1=2 1=
1µ 1µF 1μ 1Ω 1é é1 é 1² ² ½ ٣ १ １ １２ 1１ １k 1e１ 1．5 −1 –1 1  1 2 1​ 1  ₂ Ⅷ ① 𝟏 1𝟏 ß 1ß 𝔸1 1.٣ 1e٣
r1 1r n1e3 1e3x a1b2 9a 123456789012345678901234567890 0.000000000000000000000000000000000000000000001 1.7976931348623157e308 1.7976931348623159e308 4.9e-324 2e-324 0.1e1 00.1 0e0 -0 -0.0 0e999 1.00000000000000000000000000000000000001 9007199254740993 0.1k 100m 1000m 1e3 1000 1.0e3 1000.0""".replace("\n", " ")
WORDS = [word.encode().decode("unicode_escape") if "\\u" in word else word for word in WORDS.split(" ") if word] + ["\xb5", "1\xb5", "1\xe9", "1\x80", "1\x7f", "1\x01"]
PLACES = {
    "a resistor": "v1 a 0 1\nr1 a 0 {}\n", "a source": "v1 a 0 {}\nr1 a 0 1k\n", "a source, dc": "v1 a 0 dc {} ac {}\nr1 a 0 1k\n", "a parameter": ".param x={}\nv1 a 0 {{x}}\nr1 a 0 1k\n", "in braces": "v1 a 0 {{{}}}\nr1 a 0 1k\n", "in a sum": "v1 a 0 {{2+{}}}\nr1 a 0 1k\n",
    "in quotes": "v1 a 0 '{}*2'\nr1 a 0 1k\n", "a node": "v1 {} 0 1\nr1 {} 0 1k\n", "an element": "v1 a 0 1\nr{} a 0 1k\n", "a node asked for": "v1 {} 0 1\nr1 {} 0 1k\n.save v({})\n", "a model": ".model d1 d is={} n=1\nv1 a 0 .5\nd1 a 0 d1\n", "in brackets": ".model d1 d(is=1e-14 n={})\nv1 a 0 .5\nd1 a 0 d1\n",
    "a size": ".model n nmos vto=.5\nv1 a 0 1\nm1 a a 0 0 n w={} l=1u\n", "times": "v1 a 0 1\nr1 a 0 1k m={}\n", "a pulse": "v1 a 0 pulse(0 1 {} 1n 1n 5n 20n)\nr1 a 0 1k\n", "pairs": "v1 a 0 pwl(0 0 1n {} 2n 1)\nr1 a 0 1k\n", "a formula": "v1 a 0 1\nb1 b 0 v={}*v(a)\nr1 b 0 1k\n", "a gain": "v1 a 0 1\ne1 b 0 a 0 {}\nr1 b 0 1k\n",
    "a table": "v1 a 0 1\ne1 b 0 table {{v(a)}} = (0,0) (2,{})\nr1 b 0 1k\n", "a start": "v1 a 0 1\nr1 a b 1k\nc1 b 0 1p\n.ic v(b)={}\n", "an option": "v1 a 0 1\nr1 a 0 1k\n.option reltol={}\n", "a temperature": "v1 a 0 1\nr1 a 0 1k tc1=1m\n.temp {}\n", "a step": "v1 a 0 1\nr1 a 0 1k\n.step v1 0 {} 1\n", "a call": ".subckt s a w=1\nr1 a 0 {{w*1k}}\n.ends\nv1 a 0 1\nx1 a s w={}\n",
    "an analysis": "v1 a 0 1\nr1 a 0 1k\n.dc v1 0 1 {}\n", "a condition": ".if ({}==1)\nr1 a 0 1k\n.else\nr1 a 0 2k\n.endif\nv1 a 0 1\n", "a measure": "v1 a 0 1\nr1 a 0 1k\n.tran 1n 10n\n.meas tran x find v(a) at={}\n", "a function": ".func f(x) {{x+{}}}\nv1 a 0 {{f(1)}}\nr1 a 0 1k\n",
}


def main():
    for place, form in PLACES.items():
        for word in WORDS:
            edges.D[f"{place} | {word!r}"] = ("digits\n" + form.replace("{}", "\0").replace("{{", "{").replace("}}", "}").replace("\0", word) + ".op\n.end\n", {})
    jobs = [name for name in edges.D if " | " in name]
    count, other, kinds = collections.Counter(), 0, set()
    with ThreadPoolExecutor(8) as pool:
        for name, (ours, before) in zip(jobs, pool.map(lambda name: [edges.run(program, *edges.D[name], 0) for program in edges.P], jobs)):
            count[{0: "taken", 1: "not complete", 2: "refused"}.get(before[0], str(before[0]))] += 1
            kinds.add((name.split(" | ")[0], before[2][-60:]))
            if ours != before:
                other += 1
                if other <= 40:
                    print(f"OTHER {name}: BEFORE {before[0]}, OURS {ours[0]}\n   was {(before[1] + before[2])[-170:]!r}\n   is  {(ours[1] + ours[2])[-170:]!r}")
            elif len(sys.argv) > 1:
                print(name, "|", before[0], (before[2] or before[1]).decode(errors="replace").strip().split("\n")[-1][:140])
    print(f"{len(jobs)} netlists, {len(WORDS)} numbers in {len(PLACES)} places: {other} different; BEFORE: {dict(count)}")
    return other > 0


if __name__ == "__main__":
    sys.exit(main())
