#!/usr/bin/env python3
"""A `.model` line of a SPICE deck in, one production-model card as ZON out.

The card is what `device.model(kind, parameters)` takes: the parameters of the
`.model` line by name, in lower case, for the Verilog-A model the core runs.
Each card records the deck it came from (path and sha256) and the line, so the
card is never retyped. The mapping of a SPICE model type onto a Verilog-A
model, and the unit conversions both simulators make, are the rules below,
each with its source.

Rules for `NMOS`/`PMOS` with `LEVEL=54` (BSIM4) onto `bsim4va`:
- `type` is 1 for NMOS and -1 for PMOS; `LEVEL` selects the model and is dropped,
  as is `VERSION`, which picks a release of ngspice's C and names no parameter
  of `bsim4va.va`.
- `u0` above 1 is in cm^2/Vs and is divided by 1e4: ngspice `b4temp.c` (the
  `BSIM4u0 > 1.0` rule) and `bsim4va.va` apply it to the binned value, and
  `bsim4va.va` declares a range of 0 to 1 for the card's. Equal to theirs only for
  a card without `lu0`, `wu0` or `pu0`; a card with them and a `u0` above 1 is refused here.
Rules for `NMOS`/`PMOS` with `LEVEL=72` (BSIM-CMG) onto `bsimcmg`:
- `type` is 1 for NMOS and -1 for PMOS; `LEVEL` and `VERSION` are dropped.
- a name that `models/bsimcmg.va` does not declare is dropped, as the reader
  does with a word: ASAP7 is written for release 107 and has four such.
Rules for `.model <name> psp103 ...` (a deck written for ngspice with OSDI):
- the parameters pass through unchanged.

Usage: cards.py <deck.sp> <model name in the deck> <production model> <out.zon>
"""

import hashlib
import os
import re
import sys


def model_lines(text):
    """Each `.model` statement of `text`, continuation lines joined, as (name, type, params)."""
    statements = []
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("*"):
            continue  # a blank or comment line does not end a statement
        if stripped.startswith("+") and statements:
            statements[-1] += " " + stripped[1:]
        else:
            statements.append(stripped)
    for statement in statements:
        if not statement.lower().startswith(".model"):
            continue
        body = statement.replace("(", " ").replace(")", " ").replace("=", " = ")
        words = body.split()
        name, kind = words[1], words[2]
        params = []
        rest = words[3:]
        index = 0
        while index < len(rest):
            if index + 2 < len(rest) and rest[index + 1] == "=":
                params.append((rest[index].lower(), rest[index + 2]))
                index += 3
            else:
                raise SystemExit(f"cards.py: cannot read `{rest[index]}` in .model {name}")
        yield name, kind, params, " ".join(statement.split())


def number(text):
    """A SPICE number: float syntax with an optional scale suffix."""
    scale = {"t": 1e12, "g": 1e9, "meg": 1e6, "k": 1e3, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15}
    lowered = text.lower()
    for suffix in ("meg", "t", "g", "k", "m", "u", "n", "p", "f"):
        if lowered.endswith(suffix):
            try:
                return float(lowered[: -len(suffix)]) * scale[suffix]
            except ValueError:
                break
    return float(lowered)


def bsim4(kind, params):
    """`LEVEL=54` parameters as `bsim4va` parameters, by the rules above."""
    given = dict(params)
    if set(given) & {"lu0", "wu0", "pu0"} and number(given.get("u0", "0")) > 1.0:
        raise SystemExit("cards.py: a binned u0 (lu0, wu0, pu0) is not converted")
    out = [("type", 1.0 if kind.lower() == "nmos" else -1.0)]
    for name, value in params:
        if name == "level":
            if number(value) not in (14, 54):
                raise SystemExit(f"cards.py: LEVEL={value} is not BSIM4")
            continue
        if name == "version":
            continue
        converted = number(value)
        if name == "u0" and converted > 1.0:
            converted /= 1e4
        out.append((name, converted))
    return out


def bsimcmg(kind, params):
    """`LEVEL=72` parameters as `bsimcmg` parameters, by the rules above."""
    with open(os.path.join(os.path.dirname(__file__), "..", "models", "bsimcmg.va")) as handle:
        declared = {word.lower() for word in re.findall(r"`(?:MP|BP|IP)\w*\(\s*(\w+)", handle.read())}
    given = [(name, number(value)) for name, value in params if name in declared and name not in ("level", "version")]
    print("left out:", " ".join(name for name, _ in params if name not in declared), file=sys.stderr)
    return [("type", 1.0 if kind.lower() == "nmos" else -1.0)] + given


def card(deck, wanted, production):
    """The card of `.model wanted` in `deck` for `production`, and the line it came from."""
    with open(deck, "rb") as handle:
        raw = handle.read()
    for name, kind, params, statement in model_lines(raw.decode()):
        if name.lower() != wanted.lower():
            continue
        if production == "bsim4va" and kind.lower() in ("nmos", "pmos"):
            return bsim4(kind, params), statement, hashlib.sha256(raw).hexdigest()
        if production == "bsimcmg" and kind.lower() in ("nmos", "pmos"):
            return bsimcmg(kind, params), statement, hashlib.sha256(raw).hexdigest()
        if production == kind.lower():
            return [(n, number(v)) for n, v in params], statement, hashlib.sha256(raw).hexdigest()
        raise SystemExit(f"cards.py: .model {name} {kind} has no rule onto {production}")
    raise SystemExit(f"cards.py: no .model {wanted} in {deck}")


def zon(production, deck, statement, digest, parameters):
    """The card as ZON text, in the shape `tests/cards/*.zon` has."""
    lines = [
        f"// Generated by tools/cards.py from {os.path.basename(deck)}; do not edit.",
        ".{",
        f'    .model = "{production}",',
        f'    .deck = "{deck}",',
        f'    .deck_sha256 = "{digest}",',
        f'    .line = "{statement}",',
        "    .parameters = .{",
    ]
    for name, value in parameters:
        lines.append(f'        .{{ .name = "{name}", .value = {value!r} }},')
    lines += ["    },", "}", ""]
    return "\n".join(lines)


def main():
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    deck, wanted, production, out = sys.argv[1:]
    parameters, statement, digest = card(deck, wanted, production)
    with open(out, "w") as handle:
        handle.write(zon(production, deck, statement, digest, parameters))


if __name__ == "__main__":
    main()
