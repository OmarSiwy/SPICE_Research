#!/usr/bin/env python3
"""The operating-point oracle of the production models: circuits described once
here in, an ngspice deck per circuit and oracle and `../models.zon` (the
circuits, their tolerances and ngspice's node voltages) out.

Two oracles, each a run of ngspice 45.2:
- `osdi`: ngspice loads the same `.va` source through OSDI (`vera --emit-osdi`,
  VerA 0.23.0), so the device equations are the core's own and only the
  mapping, the stamps and the solver differ. ngspice solves to reltol 1e-10 and
  vntol 1e-13, so the tolerance is 1e-8 relative plus 1e-9 V.
- `builtin`: ngspice's own BSIM4 (LEVEL=54, Berkeley's C code) on the deck's
  original `.model` line: an independent implementation of the model. On
  these circuits it agrees with the Verilog-A port through OSDI to 1.2e-15 V
  (measured when the fixtures were written), so its tolerance is the same
  as the `osdi` oracle's: what ngspice's own convergence allows.

Cards come from `tests/cards/*.zon` (written by `tools/cards.py`); nothing is
retyped. A circuit's `modes` set model switches on every card it uses (the
resistance modes of BSIM4, whose internal nodes then stay unknowns); the
core receives them after the geometry, ngspice on the `.model` line. Run from the repository root:

    python3 -I tests/fixtures/models/generate.py NGSPICE VERA ZIG

NGSPICE is an ngspice 45.2 built with OSDI, VERA the pinned `vera`, ZIG the Zig
binary VerA builds an OSDI library with.
"""

import hashlib
import os
import re
import subprocess
import sys
import tempfile

HERE = "tests/fixtures/models"
# The constants ngspice's `print all` lists beside the circuit's unknowns.
CONSTANTS = {"false", "true", "boltz", "c", "e", "echarge", "kelvin", "no", "pi", "planck", "yes"}
CARDS = "tests/cards"
OSDI_TOLERANCE = (1e-8, 1e-9)
BUILTIN_TOLERANCE = OSDI_TOLERANCE


def card(name):
    """The parameters, model and source line of `tests/cards/<name>.zon`."""
    text = open(os.path.join(CARDS, name + ".zon")).read()
    model = re.search(r'\.model = "([^"]+)"', text).group(1)
    line = re.search(r'\.line = "([^"]*)"', text).group(1)
    params = re.findall(r'\.name = "([^"]+)", \.value = ([^ ]+) \}', text)
    return model, line, [(n, float(v)) for n, v in params]


def bsim4_inverter(vin):
    return {
        "supplies": [("vdd", "0", 1.2), ("in", "0", vin)],
        "resistors": [],
        "devices": [
            ("bsim4_pch", ("out", "in", "vdd", "vdd"), {"w": 0.8e-6, "l": 0.1e-6, "ad": 0.2e-12, "as": 0.2e-12, "pd": 2.1e-6, "ps": 2.1e-6}),
            ("bsim4_nch", ("out", "in", "0", "0"), {"w": 0.4e-6, "l": 0.1e-6, "ad": 0.1e-12, "as": 0.1e-12, "pd": 1.3e-6, "ps": 1.3e-6}),
        ],
        "nodes": ["out"],
    }


def chain(p, n, pg, ng, stages, vin):
    nodes = ["in"] + [f"s{k}" for k in range(1, stages + 1)]
    devices = []
    for k in range(stages):
        a, y = nodes[k], nodes[k + 1]
        devices.append((p, (y, a, "vdd", "vdd"), pg))
        devices.append((n, (y, a, "0", "0"), ng))
    return {"supplies": [("vdd", "0", 1.2), ("in", "0", vin)], "resistors": [], "devices": devices, "nodes": nodes[1:]}


def mirror(n, geometry, copies=1):
    """A current mirror; with `copies` above one the output device is that
    many in parallel through its `$mfactor` (ngspice's `m`)."""
    return {
        "supplies": [("vdd", "0", 1.2)],
        "resistors": [("vdd", "ref", 2e4), ("vdd", "copy", 1e4)],
        "devices": [(n, ("ref", "ref", "0", "0"), geometry), (n, ("copy", "ref", "0", "0"), geometry, copies)],
        "nodes": ["ref", "copy"],
    }


def pair(n, geometry):
    return {
        "supplies": [("vdd", "0", 1.2), ("inp", "0", 0.65), ("inn", "0", 0.6), ("bias", "0", 0.5)],
        "resistors": [("vdd", "outn", 1e4), ("vdd", "outp", 1e4)],
        "devices": [
            (n, ("outn", "inp", "tail", "0"), geometry),
            (n, ("outp", "inn", "tail", "0"), geometry),
            (n, ("tail", "bias", "0", "0"), geometry),
        ],
        "nodes": ["outn", "outp", "tail"],
    }


BSIM4_N = {"w": 0.4e-6, "l": 0.1e-6, "ad": 0.1e-12, "as": 0.1e-12, "pd": 1.3e-6, "ps": 1.3e-6}
BSIM4_P = {"w": 0.8e-6, "l": 0.1e-6, "ad": 0.2e-12, "as": 0.2e-12, "pd": 2.1e-6, "ps": 2.1e-6}
PSP_N = {"w": 1e-6, "l": 0.1e-6}
PSP_P = {"w": 2e-6, "l": 0.1e-6}

CIRCUITS = (
    [(f"bsim4_inverter_{int(v * 100):03d}", bsim4_inverter(v)) for v in (0.0, 0.3, 0.5, 0.55, 0.6, 0.7, 1.2)]
    + [
        ("bsim4_inverter_modes", dict(bsim4_inverter(0.6), modes={"rdsmod": 1, "rgatemod": 1, "rbodymod": 1})),
        ("bsim4_chain", chain("bsim4_pch", "bsim4_nch", BSIM4_P, BSIM4_N, 5, 0.55)),
        ("bsim4_mirror", mirror("bsim4_nch", BSIM4_N)),
        ("bsim4_mirror_m2", mirror("bsim4_nch", BSIM4_N, 2)),
        ("bsim4_pair", pair("bsim4_nch", BSIM4_N)),
        ("psp103_inverter_060", chain("psp103_p", "psp103_n", PSP_P, PSP_N, 1, 0.6)),
        ("psp103_chain", chain("psp103_p", "psp103_n", PSP_P, PSP_N, 5, 0.55)),
        ("psp103_mirror", mirror("psp103_n", PSP_N)),
        ("psp103_pair", pair("psp103_n", PSP_N)),
    ]
)


def deck(name, circuit, oracle, osdi):
    """The ngspice deck of `circuit` under `oracle`, and the cards it uses."""
    lines = [f"* {name}: written by {HERE}/generate.py ({oracle} oracle); do not edit"]
    used = sorted({d[0] for d in circuit["devices"]})
    modes = circuit.get("modes", {})
    extra = "".join(f" {n}={v!r}" for n, v in modes.items())
    for card_name in used:
        model, line, params = card(card_name)
        if oracle == "builtin":
            named = re.sub(r"^\.model\s+\S+", f".model {card_name}", line, flags=re.I)
            lines.append(named[:-1] + extra + ")" if named.endswith(")") else named + extra)
        else:
            module = {"bsim4va": "bsim4va", "psp103": "psp103va"}[model]
            lines.append(f".model {card_name} {module} " + " ".join(f"{n}={v!r}" for n, v in params) + extra)
    for k, (plus, minus, volts) in enumerate(circuit["supplies"]):
        lines.append(f"v{k} {plus} {minus} {volts!r}")
    for k, (a, b, ohms) in enumerate(circuit["resistors"]):
        lines.append(f"r{k} {a} {b} {ohms!r}")
    prefix = "m" if oracle == "builtin" else "n"
    for k, (card_name, terminals, geometry, *copies) in enumerate(circuit["devices"]):
        sizes = " ".join(f"{n}={v!r}" for n, v in geometry.items())
        multiple = f" m={copies[0]}" if copies else ""
        lines.append(f"{prefix}{k} {' '.join(terminals)} {card_name} {sizes}{multiple}")
    lines.append(".options reltol=1e-10 vntol=1e-13 abstol=1e-16")
    lines.append(".control")
    if oracle == "osdi":
        for path in osdi:
            lines.append(f"pre_osdi {path}")
    lines += ["set numdgt=17", "op", "print all", ".endc", ".end", ""]
    return "\n".join(lines), used


def run(ngspice, text):
    """ngspice's node voltages for the deck `text`, by lower-case name, and its log."""
    with tempfile.NamedTemporaryFile("w", suffix=".sp", delete=False) as handle:
        handle.write(text)
        path = handle.name
    out = subprocess.run([ngspice, "-b", path], capture_output=True, text=True, timeout=600)
    os.unlink(path)
    values = dict(re.findall(r"^\s*v?\(?([a-z0-9_#]+)\)?\s*=\s*([-+0-9.e]+)\s*$", out.stdout, re.M | re.I))
    if not values or "error" in out.stdout.lower() + out.stderr.lower():
        raise SystemExit(f"ngspice failed:\n{out.stdout}\n{out.stderr}")
    return {k.lower(): float(v) for k, v in values.items()}, out.stdout + out.stderr


def sha(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def osdi_libraries(vera, zig, work):
    """The OSDI libraries of the `.va` sources the circuits use, built by `vera`."""
    paths = []
    for model in ("bsim4va", "psp103"):
        out = os.path.join(work, model + ".osdi")
        subprocess.run([vera, "--emit-osdi", "--allow=W0650", "--allow=W0651", "--allow=W0850", "--color=never",
                        "--display=drop", "--zig", zig, "-I", "models", f"models/{model}.va", "-o", out], check=True,
                       capture_output=True)
        paths.append(out)
    return paths


def rung(log):
    """The rung of cktop.c's ladder ngspice's `log` shows it converged on."""
    if "source stepping" in log.lower():
        return "source"
    return "gmin" if "gmin stepping" in log.lower() else "plain"


def zon_circuit(name, oracle, circuit, values, deck_path, ladder):
    unknowns = sum(1 for key in values if key not in CONSTANTS)
    relative, absolute = OSDI_TOLERANCE if oracle == "osdi" else BUILTIN_TOLERANCE
    lines = [
        "        .{",
        f'            .name = "{name}",',
        f'            .oracle = "{oracle}",',
        f'            .deck = "{deck_path}",',
        f'            .deck_sha256 = "{sha(deck_path)}",',
        f"            .relative = {relative!r},",
        f"            .absolute = {absolute!r},",
        f'            .rung = "{ladder}",',
        f"            .unknowns = {unknowns},",
        "            .supplies = .{",
    ]
    lines += [f'                .{{ .plus = "{p}", .minus = "{m}", .volts = {v!r} }},' for p, m, v in circuit["supplies"]]
    lines += ["            },", "            .resistors = .{"]
    lines += [f'                .{{ .a = "{a}", .b = "{b}", .ohms = {o!r} }},' for a, b, o in circuit["resistors"]]
    lines += ["            },", "            .devices = .{"]
    for card_name, terminals, geometry, *copies in circuit["devices"]:
        terms = ", ".join(f'"{t}"' for t in terminals)
        settings = dict(geometry, **circuit.get("modes", {}))
        sizes = ", ".join(f'.{{ .name = "{n}", .value = {v!r} }}' for n, v in settings.items())
        mfactor = float(copies[0]) if copies else 1.0
        lines.append(f'                .{{ .card = "{card_name}", .terminals = .{{ {terms} }}, .geometry = .{{ {sizes} }}, .mfactor = {mfactor!r} }},')
    lines += ["            },", "            .expected = .{"]
    lines += [f'                .{{ .node = "{n}", .volts = {values[n]!r} }},' for n in circuit["nodes"]]
    lines += ["            },", "        },"]
    return lines


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    ngspice, vera, zig = sys.argv[1:]
    version = subprocess.run([ngspice, "-v"], capture_output=True, text=True).stdout
    ng_version = re.search(r"ngspice-[0-9.]+", version).group(0)
    vera_version = subprocess.run([vera, "--version"], capture_output=True, text=True).stdout.strip()
    with tempfile.TemporaryDirectory() as work:
        osdi = osdi_libraries(vera, zig, work)
        body = []
        for name, circuit in CIRCUITS:
            oracles = ["osdi", "builtin"] if name.startswith("bsim4") else ["osdi"]
            for oracle in oracles:
                text, _ = deck(name, circuit, oracle, [os.path.basename(p) for p in osdi])
                deck_path = os.path.join(HERE, f"{name}_{oracle}.sp")
                with open(deck_path, "w") as handle:
                    handle.write(text)
                runnable = text.replace("pre_osdi ", "pre_osdi " + work + "/")
                values, log = run(ngspice, runnable)
                body += zon_circuit(name, oracle, circuit, values, deck_path, rung(log))
    header = [
        f"// Written by {HERE}/generate.py; do not edit. The operating points of",
        "// tests/models.zig, by ngspice, with the decks beside this file.",
        ".{",
        f'    .ngspice = "{ng_version} with OSDI",',
        f'    .vera = "{vera_version}",',
        "    .sources = .{",
    ]
    header += [f'        .{{ .path = "models/{m}.va", .sha256 = "{sha("models/" + m + ".va")}" }},' for m in ("bsim4va", "psp103")]
    header += ["    },", "    .circuits = .{"]
    with open("tests/fixtures/models.zon", "w") as handle:
        handle.write("\n".join(header + body + ["    },", "}", ""]))


if __name__ == "__main__":
    main()
