#!/usr/bin/env python3
"""What ngspice's four BSIM4 give a card that is silent: every default of `b4v5set.c` (a card's version 4.0 to 4.5), `b4v6set.c`,
`b4v7set.c` and `b4set.c` (4.8), beside each other. The reader runs every card by 4.8, so a default that differs has to be written
on the card (`cards.zig`, `asBefore46`); ask again when ngspice moves.

Usage: python3 -I bsim4_defaults.py <ngspice's source, the folder src> [out=<tsv>]
Prints those that differ between releases that know them, and writes them all. The source is read as text.
"""
import re
import sys

RELEASES = (("4.5", "bsim4v5/b4v5set.c", "BSIM4v5"), ("4.6", "bsim4v6/b4v6set.c", "BSIM4v6"), ("4.7", "bsim4v7/b4v7set.c", "BSIM4v7"), ("4.8", "bsim4/b4set.c", "BSIM4"))


def defaults(path, mark):
    """Per parameter what it is set to where the card does not give it, in the source's words."""
    text = re.sub(r"/\*.*?\*/", "", open(path, errors="replace").read(), flags=re.S)
    found = {}
    for name, value in re.findall(rf"if\s*\(\s*!\s*(?:model|here)->{mark}\w+Given\s*\)\s*\{{?\s*(?:model|here)->{mark}(\w+)\s*=\s*([^;]+);", text):
        found.setdefault(name, re.sub(r"\s+", " ", value).replace(mark, "").replace("model->", ""))
    return found


def main():
    folder, *words = sys.argv[1:]
    known = [defaults(f"{folder}/spicelib/devices/{path}", mark) for _, path, mark in RELEASES]
    names = sorted(set().union(*known))
    print(", ".join(f"{release}: {len(one)}" for (release, _, _), one in zip(RELEASES, known)))
    for name in names:
        if name != "version" and len({re.sub(r"[()\s]", "", one[name]) for one in known if name in one}) > 1:
            print(name, [one.get(name, "-") for one in known])
    for word in words:
        if word.startswith("out="):
            with open(word[4:], "w") as out:
                out.write("parameter\t" + "\t".join(release for release, _, _ in RELEASES) + "\n")
                out.writelines(name + "\t" + "\t".join(one.get(name, "-") for one in known) + "\n" for name in names)


if __name__ == "__main__":
    main()
