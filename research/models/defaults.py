#!/usr/bin/env python3
"""What a card leaves out: every default of a model file beside ngspice's own.

Usage: python3 -I research/models/defaults.py <ngspice's src/spicelib/devices> [<model>...]

A model that is right with every parameter given can be wrong with few (docs/DECISIONS.md M14: thirteen of BSIM4's 835). This reads
the parameters of `models/<model>.va` and, of ngspice's device, the table of names (`IOP`), the field each is kept in (`*par*.c`) and what
the field gets where the card is silent (`*set*.c`, `*temp*.c`). Four kinds of line, of model and instance parameters:
  DIFFERS   a number here and another there
  WORKED    ngspice works it out from others or chooses, most often by polarity (n | p); behind it what the file has: its number, and its own rule where it asks `$param_given`
  SILENT    ngspice gives the field no default, so it is zero there, or it asks whether the card gave it; here another number
  UNITS     ngspice changes the number as it reads the card, so its default is in other units: to be read by eye
What is equal is counted. A line is a question and no verdict: a default may be read only where it is given, or beside a switch."""
import glob
import math
import os
import re
import sys

COUNTERPART = {"bsim4va": "bsim4", "bsim3": "bsim3", "b3soidd": "bsim3soi_dd", "b3soifd": "bsim3soi_fd", "bsim1": "bsim1", "bsim2": "bsim2",
               "mos1": "mos1", "mos2": "mos2", "mos3": "mos3", "mos6": "mos6", "mos9": "mos9", "gummel_poon": "bjt", "vbic13_4t": "vbic", "jfet": "jfet", "jfet2": "jfet2",
               "mes": "mes", "mesa": "mesa", "hfet1": "hfet1", "hfet2": "hfet2", "diode": "dio", "vdmos": "vdmos"}
SUFFIX = {"T": 1e12, "G": 1e9, "M": 1e6, "K": 1e3, "k": 1e3, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15, "a": 1e-18}
KNOWN = {"CONSTCtoK": "273.15", "REFTEMP": "300.15", "M_PI": repr(math.pi), "M_LN2": repr(math.log(2))}


def number(text):
    """The value of `text` where it is arithmetic on numbers alone, else None."""
    text = re.sub(r"\((?:double|int|float)\)", "", text.strip())
    for name, value in KNOWN.items():
        text = re.sub(rf"\b{name}\b", value, text)
    scaled = re.fullmatch(r"([-+]?[\d.]+(?:[eE][-+]?\d+)?)([TGMKkmunpfa])", text)
    if scaled:
        return float(scaled[1]) * SUFFIX[scaled[2]]
    if not re.fullmatch(r"[-+*/().\d\seE]+", text) or not re.search(r"\d", text):
        return None
    try:
        return float(eval(text, {"__builtins__": {}}))
    except (SyntaxError, ZeroDivisionError, TypeError, NameError):
        return None


def read(paths, comment=r"/\*.*?\*/|//[^\n]*"):
    return "\n".join(re.sub(comment, " ", open(path, errors="replace").read(), flags=re.S) for path in sorted(paths))


def statement(text, at):
    """Where the statement that begins at `at` ends: a block, an `if` with its `else`, or up to its semicolon."""
    at = re.compile(r"\s*").match(text, at).end()
    if text[at] == "{":
        depth = 0
        for k in range(at, len(text)):
            depth += (text[k] == "{") - (text[k] == "}")
            if depth == 0:
                return k + 1
    condition = re.compile(r"if\s*(?=\()").match(text, at)
    if not condition:
        return text.index(";", at) + 1
    end = statement(text, closing(text, condition.end()))
    other = re.compile(r"\s*else\b").match(text, end)
    return statement(text, other.end()) if other else end


def closing(text, at):
    """The place behind the parenthesis that closes the one at `at`."""
    depth = 0
    for k in range(at, len(text)):
        depth += (text[k] == "(") - (text[k] == ")")
        if depth == 0:
            return k + 1
    return len(text)


def theirs(folder):
    """ngspice's side: per parameter its field, whether it is changed as it is read, and the field's default as text."""
    everything = glob.glob(folder + "/*.c")
    named = [path for path in everything if re.search(r"(set|setup|temp)\.c$", path)]
    taking = [path for path in everything if re.search(r"par(am)?\.c$", path)]
    headers = read(glob.glob(folder + "/*.h"))
    # `#define VTO model->HFET2vto`, as the later devices write their fields.
    short = dict(re.findall(r"#define\s+(\w+)\s+\(?(\w+->\w+)\)?", headers + "\n" + read(everything)))
    spelled = lambda text: re.sub(r"\b(" + "|".join(short) + r")\b(?!\s*\w*->)", lambda match: short[match[1]], text) if short else text
    whole, setting, given = spelled(read(everything)), spelled(read(named)), spelled(read(taking))
    codes = {}
    for match in re.finditer(r"\bI[A-Z]*P[A-Z]*\(\s*\"(\w+)\"\s*,\s*(\w+)\s*,", whole):
        codes.setdefault(match[2], []).append(match[1].lower())
    fields = {}
    for match in re.finditer(r"((?:case\s+\w+\s*:\s*)+)(.*?)\bbreak\s*;", given, re.S):
        assigned = re.search(r"->\s*(\w+)\s*=\s*([^;]*value->[ri]Value[^;]*);", match[2])
        if assigned:
            # `.options scale` is 1 for a card read alone.
            plain = re.fullmatch(r"\(?\s*(?:\(\w+\))?\s*value->[ri]Value\s*\)?(\s*\*\s*scale)*", assigned[2].strip()) is not None
            for code in re.findall(r"case\s+(\w+)", match[1]):
                for name in codes.get(code, []):
                    # A name of the model and of the instance both, as `m`: the card's.
                    if name not in fields or "_MOD_" in code and not fields[name][2]:
                        fields[name] = (assigned[1], plain, "_MOD_" in code)
    # The macros of the fourth JFET: name, code, flag, field, default.
    defaults = {}
    for match in re.finditer(r"PARAM[AR]?\(\s*\"(\w+)\"\s*,\s*\w+\s*,\s*\w+\s*,\s*(\w+)\s*,\s*([^,]+),", headers):
        fields.setdefault(match[1].lower(), (match[2], True, True))
        defaults.setdefault(match[2], []).append(match[3].strip())
    for match in re.finditer(r"\bif\s*(?=\()", setting):
        behind = closing(setting, match.end())
        condition = " ".join(setting[match.end() + 1:behind - 1].split())
        flags = re.findall(r"!\s*\(?\s*\w+->(\w+?)_?[gG]iven", condition)
        if not flags:
            continue
        alone = re.fullmatch(r"!\s*\(?\s*\w+->\w+\s*\)?|\(\s*!\s*\w+->\w+\s*\)", condition) is not None
        for field, value in re.findall(r"->\s*(\w+)\s*=(?!=)\s*([^;]+);", setting[behind:statement(setting, behind)]):
            if any(field.lower() == flag.lower() for flag in flags):
                defaults.setdefault(field, []).append(" ".join(value.split()) if alone else f"if {condition}: {' '.join(value.split())}")
    asked = {field for field in {f for f, _, _ in fields.values()} if len(re.findall(rf"\b{field}Given\b", whole)) > len(re.findall(rf"\b{field}Given\b", given + headers))}
    return fields, defaults, asked


def ours(path):
    """The file's side: per parameter its default, and the statement behind the first `!$param_given` of it."""
    text = re.sub(r"//[^\n]*|/\*.*?\*/", " ", open(path, errors="replace").read(), flags=re.S)
    found = {match[1].lower(): match[2].strip() for match in re.finditer(r"\bparameter\s+(?:real|integer)\s+(\w+)\s*=\s*([^;]+?)\s*(?:\bfrom\b|\bexclude\b|;)", text)}
    for match in re.finditer(r"`[MIB]P[A-Z]+[a-z]*\w*\(\s*(\w+)\s*,\s*([^,]+?)\s*,", text):
        found.setdefault(match[1].lower(), match[2])
    for match in re.finditer(r"\baliasparam\s+(\w+)\s*=\s*(\w+)", text):
        if match[2].lower() in found:
            found.setdefault(match[1].lower(), found[match[2].lower()])
    rules = {}
    for match in re.finditer(r"if\s*\(\s*!\s*\$param_given\((\w+)\)\s*\)\s*(?:begin\s*)?(\w+\s*=\s*[^;]+);", text):
        rules.setdefault(match[1].lower(), " ".join(match[2].split()))
    return found, rules, {name.lower() for name in re.findall(r"\$param_given\((\w+)\)", text)}


def compare(model, devices):
    fields, defaults, asked = theirs(os.path.join(devices, COUNTERPART[model]))
    found, rules, tested = ours(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "models", model + ".va"))
    equal, lines = 0, []
    both = sorted(set(fields) & set(found))
    for name in both:
        field, plain, of_model = fields[name]
        here, values = found[name], defaults.get(field, [])
        own = rules.get(name) or ("asks whether it is given" if name in tested else "")
        where = name if of_model else name + " (instance)"
        b = number(here)
        numbers = [number(value) for value in values]
        if len({value for value in numbers if value is not None}) > 1:
            numbers.append(None)
        if not values:
            if b == 0 and not (field in asked and not own):
                equal += 1
            elif b is not None and (b != 0 or field in asked):
                lines.append(("SILENT", where, "it asks whether it is given" if field in asked else "zero", here, own))
            else:
                lines.append(("SILENT", where, "it asks whether it is given" if field in asked else "zero", here, own))
        elif not plain:
            lines.append(("UNITS", where, " | ".join(values), here, own))
        elif None not in numbers and b is not None and not rules.get(name):
            if all(value == b or abs(value - b) <= 1e-12 * abs(b) for value in numbers):
                equal += 1
            else:
                lines.append(("DIFFERS", where, " | ".join(values), here, own))
        elif None not in numbers and rules.get(name) and [number(rules[name].split("=", 1)[1])] == numbers[:1]:
            equal += 1
        else:
            lines.append(("WORKED" if None in numbers else "DIFFERS", where, " | ".join(values), here, own))
    print(f"\n{model}.va beside {COUNTERPART[model]}: {len(both)} parameters in both, {equal} defaults equal, {len(lines)} to look at; {len(set(fields) - set(found))} of ngspice's not in the file")
    missing = [name for name in sorted(set(fields) - set(found)) if fields[name][2]]
    if missing:
        print("  not here: " + " ".join(missing[:40]) + (f" and {len(missing) - 40} more" if len(missing) > 40 else ""))
    for kind in ("DIFFERS", "SILENT", "WORKED", "UNITS"):
        for line in lines:
            if line[0] == kind:
                print(f"  {kind:8} {line[1]:20} ngspice: {line[2][:90]:50} here: {line[3]}{'; ' + line[4][:110] if line[4] else ''}")


def main():
    if len(sys.argv) < 2 or not os.path.isdir(sys.argv[1]) or any(model not in COUNTERPART for model in sys.argv[2:]):
        sys.exit(__doc__ + "\nModels: " + " ".join(COUNTERPART))
    for model in sys.argv[2:] or COUNTERPART:
        compare(model, sys.argv[1])


main()
