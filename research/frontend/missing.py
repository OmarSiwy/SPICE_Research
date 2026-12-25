#!/usr/bin/env python3
"""The parameters ngspice's models read and the engine's do not have, held against the table `missing` of
`src/frontend/models.zig`, by which the reader refuses them instead of leaving them out.

Usage: python3 -I missing.py <ngspice source tree> <circuit-spice, built with -Dmodels=all>
ngspice's names are those of the model tables in `spicelib/devices/`; each is given to the engine's model in a deck, and
the reader says which it does not have. Ends with 1 and a line for each name that neither the table nor `HARMLESS`
holds, for each the engine has by now, and for each model that says nothing of a name nobody has. A dependence on
length or width (`lvth0`) of a parameter the engine has needs no row: the reader refuses those by their form.
What an element may name is held too, against `REFUSED`: the reader refuses there whatever it does not know, so a name
that is only spelled otherwise here (`min` is `minsd`) shows as one more.
"""
import collections
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

# Not here: the engine's models that no build holds yet (`unmapped` in build/models.zig), and hicumL2_va, whose five nodes
# the reader's elements do not name. The model of the engine: ngspice's folders, the newest first, the card's type and level, an element of it.
DEVICES = {
    "diode": ("dio", "d", "d1 a 0 x"), "gummel_poon": ("bjt", "npn", "q1 a a 0 0 x"), "vbic13_4t": ("vbic", "npn level=4", "q1 a a 0 0 x"),
    "jfet": ("jfet", "njf", "j1 a 0 0 x"), "jfet2": ("jfet2", "njf level=2", "j1 a 0 0 x"), "mes": ("mes", "nmf", "z1 a 0 0 x"),
    "mesa": ("mesa", "nmf level=2", "z1 a 0 0 x"), "hfet1": ("hfet1", "nhfet level=5", "z1 a 0 0 x"), "hfet2": ("hfet2", "nhfet level=6", "z1 a 0 0 x"),
    "vdmos": ("vdmos", "vdmos", "m1 a a 0 x"),
    **{model: (folders, f"nmos level={level}", "m1 a a 0 0 x l=1u w=1u") for model, folders, level in (
        ("mos1", "mos1", 1), ("mos2", "mos2", 2), ("mos3", "mos3", 3), ("mos6", "mos6", 6), ("mos9", "mos9", 9), ("bsim1", "bsim1", 4),
        ("bsim2", "bsim2", 5), ("bsim3", "bsim3 bsim3v32", 8), ("bsim4va", "bsim4 bsim4v7 bsim4v6 bsim4v5", 14), ("b3soifd", "bsim3soi_fd", 55),
        ("b3soidd", "bsim3soi_dd", 56))},
}

# What a card may say without its answer being another's, by model and why. `*` is every model.
HARMLESS = {
    "*": {"the sign of the carriers, which the type says": "nmos pmos npn pnp njf pjf nmf pmf nhfet phfet vdmos vdmosn vdmosp",
          "whether ngspice checks the others": "paramchk"},
    "diode": {"self-heating, which an element turns on": "cth0 rth0", "of the tunnelling, nothing without jtun": "keg ntun xtitun"},
    "gummel_poon": {"of the quasi-saturation, nothing without rco": "cn gamma qco quasimod vg vo", "a limit that ngspice checks a device against": "rth0"},
    "vbic13_4t": {"limits that ngspice checks a device against": "bvbc bvbe bvce bvsub vbcfwd vbefwd vsubfwd",
                  "read and used nowhere": "ebbe vers vref"},
    "vdmos": {"self-heating, which an element turns on": "derating rth_ext", "of the distortion analysis": "phi"},
    "mos3": {"asked of a model, never given": "input_delta"},
    "mos9": {"asked of a model, never given": "alpha input_delta xd"},
    "bsim3": {"charges: this model is refused where they move": "acde acnqsmod cf cgbo cgdl cgdo cgsl cgso cj cjsw cjswg ckappa clc cle elm mj mjsw mjswg "
              "moin noff nqsmod pb pbsw pbswg tcj tcjsw tcjswg tpb tpbsw tpbswg vfbcv voffcv xpart",
              "of the resistances and areas by acm, nothing without it": "calcacm hdif ld ldif rd rdc rs rsc wmlt",
              "which units a dependence on length and width has, and those are refused": "binunit"},
    "b3soifd": {"of the body's currents, which b3soifdld.c puts to zero (lines 2121 to 2140)":
                "agidl aii alpha0 alpha1 beta0 bgidl bii cii dii edl isbjt istun kbjt1 ndiode ngidl ntun xbjt xdif xrec xtun",
                "of the body's junctions and noise, which the C does not use without the body's node": "cjswg mjswg noif pbswg tt",
                "a body contact, whose elements are refused for their nodes": "rbody rbsh", "self-heating, nothing without shmod": "cth0 rth0"},
    "b3soidd": {"a body contact, whose elements are refused for their nodes": "rbody rbsh", "self-heating, nothing without shmod": "cth0 rth0"},
}
NOBODYS = "nosuchname"

# What an element may name in ngspice and is refused here, by model and why.
REFUSED = {
    "*": {"what a transient under uic starts from, which `ic=` says, and an .ic here": "icvds icvgs icvbs icvbe icvce ic-vds ic-vgs",
          "of ngspice's old sensitivity analysis": "sens_area sens_l sens_w", "self-heating": "thermal rth0 cth0 nrb"},
    "vdmos": {"a word behind the model of three nodes, read as if there were four": "off"},
    "bsim1": {"what a transient under uic starts from": "vds vgs vbs"}, "bsim2": {"what a transient under uic starts from": "vds vgs vbs"},
    "bsim3": {"not in the engine's model": "nqsmod acnqsmod geo"},
    "bsim4va": {"not in the engine's model: a factor on the current, the charge and the flicker noise": "mult_i mult_q mult_fn"},
    "b3soifd": {"not in the engine's model": "bjtoff debug"}, "b3soidd": {"not in the engine's model": "debug"},
}


def names_of(devices, folders, table="mPTable"):
    """The names of ngspice's model tables; not its limits of a device (`*_max`) nor what chose the model. `pTable`: of an element."""
    names = []
    for folder, file in ((folder, file) for folder in (os.path.join(devices, name) for name in folders.split()) for file in sorted(os.listdir(folder))):
        text = open(os.path.join(folder, file), errors="replace").read() if file.endswith(".c") else ""
        for body in re.findall(rf"IFparm\s+\w*?(?<![mM]){table}\s*\[\]\s*=\s*\{{(.*?)\n\}};", text, re.S):
            for include in re.findall(r'#include "([^"]+)"', body):  # jfet2 keeps its names in a file of their own
                body += open(os.path.join(folder, include)).read()
            names += [name.lower() for name in re.findall(r"^\s*(?:IOP\w*|IP\w*|PARAM[RA]?)\(\s*\"([^\"]+)\"", body, re.M)]
    return [name for name in dict.fromkeys(names) if not name.endswith("_max") and name not in ("level", "d", "type", "version")]


def lacking(spice, kind, element, names):
    """Which of `names` the engine's model does not have, by the reader's own words."""
    lacks = set()
    with tempfile.TemporaryDirectory() as work:
        deck = os.path.join(work, "deck.sp")
        # The reader prints so many warnings and counts the rest; bsim3 has no charges, so nothing small signal runs.
        for first in range(0, len(names), 9):
            some = names[first : first + 9] + [NOBODYS]
            open(deck, "w").write(f"t\nv1 a 0 1\n{element}\n.model x {kind}\n" + "".join(f"+ {name}=0\n" for name in some) + ".op\n" + (".noise v(a) v1 dec 1 1 10\n" if "level=8" not in kind else ""))
            done = subprocess.run([spice, "check", deck], capture_output=True, text=True)
            found = {name.lower() for name in re.findall(r"has no parameter '([^']+)'", done.stderr)}
            if NOBODYS not in found:
                return None, done.stderr.strip()
            lacks |= found - {NOBODYS}
    return lacks, ""


def refused(spice, kind, element, names):
    """Which of `names` an element of the engine's model does not take, as a value and as a word."""
    def ask(name):
        with tempfile.TemporaryDirectory() as work:
            deck = os.path.join(work, "deck.sp")
            for written in (f"{name}=1", name):
                open(deck, "w").write(f"t\nv1 a 0 1\n{element} {written}\n.model x {kind}\n.op\n")
                if ": refused: " not in subprocess.run([spice, "check", deck], capture_output=True, text=True).stderr:
                    return False
        return True
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        return {name for name, no in zip(names, pool.map(ask, names)) if no}


def main():
    source, spice = sys.argv[1:3]
    code = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../src/frontend/models.zig")).read()
    table = collections.defaultdict(set)
    for model, names in re.findall(r'\.\{ "(\w+)", "([^"]*)" \}', re.search(r"const missing = .*?\n\};", code, re.S)[0]):
        table[model] |= set(names.split())
    faults = [f"{model}: the table has it and this script does not" for model in table.keys() - DEVICES.keys()]
    for model, (folders, kind, element) in DEVICES.items():
        names = names_of(os.path.join(source, "spicelib", "devices"), folders)
        lacks, said = lacking(spice, kind, element, names)
        if lacks is None:
            faults.append(f"{model}: not asked: {said}")
            continue
        harmless = {name for of in ("*", model) for some in HARMLESS.get(of, {}).values() for name in some.split()}
        binned = {name for name in lacks if name[0] in "lwp" and (name[1:] in harmless or name[1:] in names and name[1:] not in lacks)}
        faults += [f"{model}: ngspice reads '{name}', the engine has none, and neither the table nor HARMLESS holds it" for name in sorted(lacks - harmless - binned - table[model])]
        faults += [f"{model}: '{name}' is in the table, and the engine has it or ngspice does not" for name in sorted(table[model] - lacks)]
        given = names_of(os.path.join(source, "spicelib", "devices"), folders, "pTable")
        no, known = refused(spice, kind, element, given), {name for of in ("*", model) for some in REFUSED.get(of, {}).values() for name in some.split()}
        faults += [f"{model}: ngspice reads '{name}' on an element, the reader refuses it, and REFUSED does not hold it" for name in sorted(no - known)]
        faults += [f"{model}: '{name}' is in REFUSED, and an element takes it" for name in sorted(known & set(given) - no)]
        print(f"{model}: of {len(given)} names of an element {len(no)} are refused; {len(names)} names of ngspice's, {len(lacks)} the engine lacks: {len(table[model] & lacks)} refused, {len(binned - harmless - table[model])} by their form or their parameter's reason, {len(lacks & harmless - table[model])} harmless")
    print("\n".join(faults))
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
