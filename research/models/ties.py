#!/usr/bin/env python3
"""Lists where a model file may hand on the slope of the wrong side: where two sides are equal, a slope taken by a program is that of
the branch it took. `max(a, b)` and `min(a, b)`, `if (a > b) a = b`, `abs(v)` and the sign `v / (abs(v) + small)`, whose own slope
at 0 is so large that it is nothing beside a current of 0. `python3 ties.py models` counts them by file, `python3 ties.py models list`
prints each. A list to look at, no verdict: most sit on a card's numbers, and what is wrong at rest is found by `tests/at_rest.zig`.
In: the folder of the `.va` files. Out: the table on standard output."""
import collections
import glob
import os
import re
import sys

ZERO = re.compile(r"\(?0(\.0*)?\)?")
CLAMP = re.compile(r"if\s*\(\s*\(*\s*([A-Za-z_]\w*)\s*([<>]=?)\s*([A-Za-z_]\w*|0(?:\.0*)?)\s*\)?[^;\n]*?\)\s*(?:begin\s*)?\1\s*=\s*([^;]+);")
SIGN = re.compile(r"\b(\w+)\s*/\s*\(*\s*abs\(\s*\1\s*\)")
ABSOLUTE = re.compile(r"\babs\(\s*([vV]\w*|V\([^()]*\))\s*\)")


def arguments(text, start):
    """The arguments of the call whose bracket opened just before `start`."""
    depth, found, first = 0, [], start
    for at in range(start, len(text)):
        if text[at] == "(":
            depth += 1
        elif text[at] == ")" and depth == 0:
            return found + [text[first:at]]
        elif text[at] == ")":
            depth -= 1
        elif text[at] == "," and depth == 0:
            found.append(text[first:at])
            first = at + 1
    return found


def ties(text):
    """`(line, kind, words)` of every form in `text`, its comments gone."""
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m[0].count("\n"), text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    line = lambda match: text[: match.start()].count("\n") + 1
    for match in re.finditer(r"\b(max|min)\s*\(", text):
        sides = [re.sub(r"\s+", " ", side).strip() for side in arguments(text, match.end())]
        if len(sides) == 2:
            yield line(match), "with zero" if any(ZERO.fullmatch(side) for side in sides) else "max or min", f"{match[1]}({', '.join(sides)})"
    for match in CLAMP.finditer(text):
        if match[4].strip() == match[3]:
            yield line(match), "with zero" if ZERO.fullmatch(match[3]) else "clamp", f"if ({match[1]} {match[2]} {match[3]}) {match[1]} = {match[3]}"
    for match in SIGN.finditer(text):
        yield line(match), "sign", match[0]
    for match in ABSOLUTE.finditer(text):
        yield line(match), "abs", match[0]


def main():
    kinds = ("with zero", "max or min", "clamp", "abs", "sign")
    total = collections.Counter()
    print(f"{'model':<20}" + "".join(f"{kind:>12}" for kind in kinds))
    for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.va"))):
        with open(path, errors="replace") as file:
            found = sorted(ties(file.read()))
        count = collections.Counter(kind for _, kind, _ in found)
        total += count
        print(f"{os.path.basename(path)[:-3]:<20}" + "".join(f"{count[kind]:>12}" for kind in kinds))
        if len(sys.argv) > 2:
            for line, kind, words in found:
                print(f"    {line}: {kind}: {words[:120]}")
    print(f"{'all':<20}" + "".join(f"{total[kind]:>12}" for kind in kinds))


assert [kind for _, kind, _ in ties("x = max(a, 0.0);\ny = min(b, c); // max(d, e)\nif (p > q) p = q;\nm = v / (abs(v) + 1e-30);")] == ["with zero", "max or min", "clamp", "sign", "abs"]
if __name__ == "__main__":
    main()
