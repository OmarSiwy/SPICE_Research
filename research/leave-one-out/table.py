"""Draws the tables of README.md from meets.jsonl and runs.jsonl (their .xz beside this file, or the running ones in $LEAVE_OUT) and table.tsv, a line a number, for the paper.

    python3 -B table.py          prints them
    python3 -B table.py page     puts them into README.md between its two marks, and writes table.tsv

A cell is the time without the piece over the time of the full design: `1.23` costs, **0.95** gains, `0.95 w` is faster with a worse error, (1.00) is no difference, a dot is a piece that the circuit does not meet."""
import json
import lzma
import os
import statistics
import sys

import leave
from leave import CIRCUITS, CORES, PIECES

HERE = os.path.dirname(os.path.abspath(__file__))
MARKS = "<!-- table.py: from here -->", "<!-- table.py: to here -->"


def record(name):
    path = f"{HERE}/{name}.jsonl.xz"
    return [json.loads(line) for line in lzma.open(path, "rt")] if os.path.exists(path) else leave.kept(name)


MEETS = {(line["circuit"], line["variant"]): line for line in record("meets")}
RUNS = record("runs")


def short(circuit):
    return circuit.rsplit(".", 1)[0]


def judge_of(circuit, variant):
    """The error of a variant: of one piece from the untimed pass, of a pair from its first timed run."""
    if "+" not in variant:
        return MEETS[circuit, variant].get("judged")
    return next((r["judged"] for r in RUNS if r["circuit"] == circuit and r["variant"] == variant and r.get("judged")), None)


def numbers(phase):
    """(circuit, cores, variant) to what `leave.said` makes of the runs, with its error and the word for it."""
    out = {}
    for circuit in CIRCUITS:
        for cores in CORES:
            for variant, of in leave.ratios([r for r in RUNS if r["phase"] == phase and r["circuit"] == circuit and r["cores"] == cores]).items():
                own, full = judge_of(circuit, variant), MEETS[circuit, ""].get("judged")
                error = own["error"][1] if own and own["error"] else None
                word = leave.error_of(own, full)
                found = leave.said(of) | {"error": error, "full error": full["error"][1] if full and full["error"] else None, "error is": word}
                found["is"] = "none" if not found["difference"] else "costs" if found["difference"] > 0 else "trade" if word == "worse" else "gains" if word else "gains, not judged"
                out[circuit, cores, variant] = found
    return out


def cell(found, why):
    if not found:
        return why
    text = f"{found['ratio']:.2f}" if found["ratio"] >= 1.1 or found["ratio"] < 0.9 else f"{found['ratio']:.3f}"
    return {"none": f"({text})", "costs": text, "trade": text + " w", "gains": f"**{text}**", "gains, not judged": f"**{text}** ?"}[found["is"]]


def why_none(circuit, cores, variant):
    """What stands where there is no number: a dot, that the run did not end, or that others' work lay beside every turn."""
    line = MEETS.get((circuit, variant))
    if line is None:
        return "."
    if line[str(cores)]["seconds"] is None:
        return "ends not"
    timed = cores > 1 if variant == "crew" else leave.touches(line, MEETS[circuit, ""]) and variant != "final"
    return "no turn counts" if timed else "."


def grid(names, found, cores):
    circuits = [c for c in CIRCUITS if (c, "") in MEETS]
    rows = [f"| Without, {cores} core{'s' if cores > 1 else ''} | " + " | ".join(f"`{short(c)}`" for c in circuits) + " | Mean |", "|---" * (len(circuits) + 2) + "|"]
    for name in names:
        own = [found.get((c, cores, name)) for c in circuits]
        ratios = [f["ratio"] for f in own if f]
        label = f"`{name}`" + (" (and `replay` with it)" if "kernels" in name.split("+") else "")
        rows.append(f"| {label} | " + " | ".join(cell(f, why_none(c, cores, name) if "+" not in name else ".") for c, f in zip(circuits, own)) + f" | {f'{statistics.geometric_mean(ratios):.2f}' if ratios else ''} |")
    return rows


def errors(names, found):
    """The errors that are not equal, one line each."""
    rows = []
    for name in names:
        for circuit in CIRCUITS:
            own = MEETS.get((circuit, name), {}).get("judged") if "+" not in name else judge_of(circuit, name)
            full = MEETS.get((circuit, ""), {}).get("judged")
            word = leave.error_of(own, full)
            if word in ("worse", "better"):
                rows.append(f"| `{name}` | `{short(circuit)}` | {word} | {own['error'][1]:.2e} | {full['error'][1]:.2e} |" if own["error"] else f"| `{name}` | `{short(circuit)}` | worse | no answer to lay over it | {full['error'][1]:.2e} |")
    return ["| Without | Circuit | Its error is | rms | The full design's |", "|---|---|---|---|---|"] + rows if rows else ["Every error is equal."]


def verdicts(names, found):
    """What each piece does here, by the words of the page."""
    rows = ["| Piece | Verdict | Costs without it | Gains without it | Faster but worse |", "|---|---|---|---|---|"]
    for name in names:
        own = {key: f for key, f in found.items() if key[2] == name}
        tell = lambda what: ", ".join(f"`{short(c)}` {n}: {f['ratio']:.3f}" for (c, n, _), f in own.items() if f["is"].startswith(what))
        costs = [f["ratio"] for f in own.values() if f["is"] == "costs"]
        verdict = "costs here" if tell("gains") else "carries" if costs else "nothing here"
        rows.append(f"| `{name}` | {verdict} | {f'{len(costs)} of {len(own)}, up to {max(costs):.2f}' if costs else f'0 of {len(own)}'} | {tell('gains') or '-'} | {tell('trade') or '-'} |")
    return rows


def page():
    singles, pairs, control = numbers("single"), numbers("pair"), numbers("control")
    names = sorted({v for _, _, v in pairs})
    copies = [abs(f["copy"] - 1) for f in (singles | pairs | control).values()]
    thrown = [r for r in RUNS if r["seconds"] is not None and not leave.final.quiet(r)]
    lines = [f"{len(RUNS)} runs, {len(thrown)} of them thrown out for others' work beside them; the copy lay {statistics.median(copies):.1%} from 1 in the median and {max(copies):.1%} at the most." if copies else "Nothing was timed yet.", ""]
    for cores in CORES:
        lines += grid(PIECES, singles, cores) + [""]
    lines += verdicts(PIECES, singles) + ["", *errors(PIECES, singles), ""]
    if names:
        for cores in CORES:
            lines += grid(names, pairs, cores) + [""]
        lines += verdicts(names, pairs) + ["", *errors(names, pairs), ""]
    if control:
        lines += ["The program with the switches, nothing out, beside the final measurement's (`final`), and the trial of the torn mesh:", ""]
        for cores in CORES:
            lines += grid(["final", "torn"], singles | control, cores) + [""]
    return lines, singles | pairs | control


def main():
    lines, found = page()
    if sys.argv[1:] != ["page"]:
        return print("\n".join(lines))
    text = open(HERE + "/README.md").read()
    before, _, rest = text.partition(MARKS[0])
    _, _, after = rest.partition(MARKS[1])
    assert after, "README.md lacks the marks"
    open(HERE + "/README.md", "w").write(before + MARKS[0] + "\n\n" + "\n".join(lines) + "\n" + MARKS[1] + after)
    with open(HERE + "/table.tsv", "w") as out:
        out.write("circuit\tcores\twithout\tratio\tlow\thigh\tcopy\tturns\tis\terror\tfull error\terror is\n")
        for (circuit, cores, variant), f in found.items():
            out.write("\t".join(map(str, (circuit, cores, variant, f"{f['ratio']:.4f}", f"{f['low']:.4f}", f"{f['high']:.4f}", f"{f['copy']:.4f}", f["turns"], f["is"], f["error"], f["full error"], f["error is"]))) + "\n")


if __name__ == "__main__":
    main()
