#!/usr/bin/env python3
"""The parameters ngspice's models read and the engine's do not have, which the reader refuses instead of leaving them
out: per model the names, for the table `missing` of `src/frontend/models.zig`.

Usage: python3 -I missing.py <ngspice source tree> <circuit-spice, built with -Dmodels=all>
ngspice's names are those of the model tables in `spicelib/devices/`; each is given to the engine's model in a deck, and
the reader says which it does not have. Not listed: what ngspice only checks a device against (`*_max`), names of the
carriers' sign, and second spellings, which are printed with the first for the table `synonyms`.
"""
import collections
import os
import re
import subprocess
import sys
import tempfile

# The model of the engine: ngspice's folder, the card's type and level, an element of it.
DEVICES = {
    "diode": ("dio", "d", "d1 a 0 x"), "gummel_poon": ("bjt", "npn", "q1 a a 0 0 x"), "vbic13_4t": ("vbic", "npn level=4", "q1 a a 0 0 x"),
    "jfet": ("jfet", "njf", "j1 a 0 0 x"), "jfet2": ("jfet2", "njf level=2", "j1 a 0 0 x"), "mes": ("mes", "nmf", "z1 a 0 0 x"),
    "mesa": ("mesa", "nmf level=2", "z1 a 0 0 x"), "hfet1": ("hfet1", "nhfet level=5", "z1 a 0 0 x"), "hfet2": ("hfet2", "nhfet level=6", "z1 a 0 0 x"),
    "vdmos": ("vdmos", "vdmos", "m1 a a 0 x"),
    **{model: (folder, f"nmos level={level}", "m1 a a 0 0 x l=1u w=1u") for model, folder, level in (
        ("mos1", "mos1", 1), ("mos2", "mos2", 2), ("mos3", "mos3", 3), ("mos6", "mos6", 6), ("mos9", "mos9", 9), ("bsim1", "bsim1", 4),
        ("bsim2", "bsim2", 5), ("bsim3", "bsim3", 8), ("bsim4va", "bsim4", 14))},
}


def table_of(folder):
    """ngspice's names by the number the C code knows each parameter by."""
    names = collections.defaultdict(list)
    for file in sorted(os.listdir(folder)):
        text = open(os.path.join(folder, file), errors="replace").read() if file.endswith(".c") else ""
        for body in re.findall(r"IFparm\s+\w*mPTable\s*\[\]\s*=\s*\{(.*?)\n\};", text, re.S):
            for name, number in re.findall(r"^\s*(?:IOP\w*|IP\w*)\(\s*\"([^\"]+)\"\s*,\s*(\w+)", body, re.M):
                names[number].append(name.lower())
    return names


def main():
    source, spice = sys.argv[1:3]
    for model, (folder, kind, element) in DEVICES.items():
        numbered = table_of(os.path.join(source, "spicelib", "devices", folder))
        names = [name for spelled in numbered.values() for name in spelled if not name.endswith("_max") and name not in ("nmos", "pmos", "level", "d", "type")]
        with tempfile.TemporaryDirectory() as work:
            deck = os.path.join(work, "deck.sp")
            lacking = set()
            for first in range(0, len(names), 10):  # the reader prints so many warnings and counts the rest
                open(deck, "w").write(f"t\nv1 a 0 1\n{element}\n.model x {kind}\n" + "".join(f"+ {name}=0\n" for name in names[first : first + 10]) + ".op\n")
                done = subprocess.run([spice, "check", deck], capture_output=True, text=True)
                lacking.update(name.lower() for name in re.findall(r"has no parameter '([^']+)'", done.stderr))
        spelled_twice = [f"{name}={other}" for spelled in numbered.values() for name in spelled if name in lacking for other in spelled if other not in lacking][:40]
        alone = sorted({name for spelled in numbered.values() if all(name in lacking for name in spelled if name in names) for name in spelled if name in lacking})
        print(f'    .{{ "{model}", "{" ".join(alone)}" }},' + (f"  // synonyms: {' '.join(spelled_twice)}" if spelled_twice else ""))


if __name__ == "__main__":
    main()
