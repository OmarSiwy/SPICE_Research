#!/usr/bin/env python3
"""r5-eval-K6's open question on a real library: how many kernel shapes do the transistor bins of SkyWater's 130 nm need?

    shapes.py <clone of google/skywater-pdk-libs-sky130_fd_pr>/cells

Reads the typical corner of every binned BSIM4 card. `flags`: the distinct sets of integer selectors (what a flags-only
kernel is made for). `folded`: flags and which parameters are exactly 0, 1 or -1 over all their binning terms (what a full
shape folds). Read from the cards, not from the model's own set-up code: a derived decision can split a set further."""
import collections, glob, re, sys
FLAGS = re.compile(r"^(\w*mod|binunit|paramchk|igcmod|igbmod|permod|acnqsmod|trnqsmod|rbodymod|rgatemod|tnoimod|fnoimod|geomod|diomod|version)$")
flags, folded, bins = collections.Counter(), collections.Counter(), 0
by_file = {}
for path in sorted(glob.glob(sys.argv[1] + "/*fet*/*__tt.pm3.spice")):
    text = "\n".join(l for l in open(path) if not l.lstrip().startswith("*"))
    text = re.sub(r"\n\s*\n+", "\n", text)
    text = re.sub(r"\n\s*\+", " ", text)
    here = set(), set()
    for line in re.findall(r"(?im)^\s*\.model\s.*$", text):
        polarity = line.split()[2].lower()
        values = {k.lower(): v for k, v in re.findall(r"(\w+)\s*=\s*('[^']*'|\{[^}]*\}|[^\s]+)", line)}
        numbers = {}
        for k, v in values.items():
            try: numbers[k] = float(v)
            except ValueError: numbers[k] = None              # an expression of mismatch parameters: never folded
        chosen = tuple(sorted((k, numbers[k]) for k in numbers if FLAGS.match(k)))
        pattern = []
        for k, v in numbers.items():
            if FLAGS.match(k) or k in ("lmin", "lmax", "wmin", "wmax", "level"): continue
            if k[0] in "lwp" and k[1:] in numbers: continue   # a binning term: judged with its base
            terms = [numbers.get(b + k, 0.0) for b in "lwp"]
            if v in (0.0, 1.0, -1.0) and all(t == 0.0 for t in terms): pattern.append((k, v))
        key = (polarity, chosen)
        flags[chosen] += 1; folded[(chosen, tuple(sorted(pattern)))] += 1; bins += 1
        here[0].add(chosen); here[1].add((chosen, tuple(sorted(pattern))))
    print(f"{path.split('/')[-1]:55s} flag sets {len(here[0])}, folded shapes {len(here[1])}")
print(f"{bins} bins: {len(flags)} flag sets, {len(folded)} folded shapes; the commonest folded shapes hold {[n for _, n in folded.most_common(8)]}")
every = [dict(f) for f in flags]
print("flags that differ between sets:", {k: sorted({str(f.get(k)) for f in every}) for k in set().union(*every) if len({f.get(k) for f in every}) > 1})
patterns = [set(p) for _, p in folded]
common = set.intersection(*patterns)
held = sum(len(p) * n for (_, p), n in folded.items()) / bins
print(f"parameters a bin could fold: {held:.0f} on average; {len(common)} of them are the same on every bin, so one shape for the library folds {len(common) / held:.0%}")
