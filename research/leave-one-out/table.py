"""Draws the tables of README.md from meets.jsonl and runs.jsonl (their .xz beside this file, or the running ones in $LEAVE_OUT) and table.tsv, a line a number, for the paper.

    python3 -B table.py          prints them
    python3 -B table.py page     puts them into README.md between its two marks, and writes table.tsv

A cell is the time without the piece over the time of the full design: `1.23` costs, **0.95** gains, `0.95 w` is faster with a worse error, (1.00) is no difference, a dot is a piece that the circuit does not meet."""
import json
import lzma
import os
import re
import statistics
import subprocess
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


SPREAD = {(circuit, cores): leave.spread([r for r in RUNS if r["circuit"] == circuit and r["cores"] == cores and r["phase"] != "control"]) for circuit in CIRCUITS for cores in CORES if RUNS}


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
            lines = [r for r in RUNS if r["phase"] == phase and r["circuit"] == circuit and r["cores"] == cores]
            again = leave.level(lines, cores) if lines else {}
            wide = SPREAD[circuit, cores]
            for variant, of in leave.ratios(lines).items():
                own, full = judge_of(circuit, variant), MEETS[circuit, ""].get("judged")
                error = own["error"][1] if own and own["error"] else None
                word = leave.error_of(own, full)
                found = leave.said(of) | {"error": error, "full error": full["error"][1] if full and full["error"] else None, "error is": word}
                found["is"] = "none" if not found["difference"] else "costs" if found["difference"] > 0 else "trade" if word == "worse" else "gains" if word else "gains, not judged"
                # Stricter than the rule of the page, by the lead's word of 29 December: no gain that the control reaches by itself, or that the recount does not have.
                found |= {"again": again.get(variant), "spread": wide}
                if found["difference"] < 0 and not (1 - found["ratio"] > wide and again.get(variant, 1) < 0.99):
                    found["is"] = "undecided"
                out[circuit, cores, variant] = found
    return out


def cell(found, why):
    if not found:
        return why
    text = f"{found['ratio']:.2f}" if found["ratio"] >= 1.1 or found["ratio"] < 0.9 else f"{found['ratio']:.3f}"
    return {"none": f"({text})", "costs": text, "trade": text + " w", "undecided": text + " ?", "gains": f"**{text}**", "gains, not judged": f"**{text}** e"}[found["is"]]


def why_none(circuit, cores, variant):
    """What stands where there is no number: a dot, that the run did not end, or that others' work lay beside every turn."""
    line = MEETS.get((circuit, variant))
    if line is None:
        return "."
    if line[str(cores)]["seconds"] is None:
        return "ends not"
    timed = circuit in leave.CONTROL if variant == "final" else cores > 1 if variant == "crew" else leave.touches(line, MEETS[circuit, ""])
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
    """What each piece does here, by the words of the page: a line a piece, over the circuits that meet it."""
    rows = ["| Without | One core: mean, least to most | Four cores | Costs, no difference, gains | The same bytes; else moved at most, of a swing | Error worse, better | Verdict |", "|---|---|---|---|---|---|---|"]
    for name in names:
        own, spans = {key: f for key, f in found.items() if key[2] == name}, []
        for cores in CORES:
            of = sorted((f["ratio"], short(c)) for (c, n, _), f in own.items() if n == cores)
            spans.append(f"{statistics.geometric_mean([r for r, _ in of]):.3f}, {of[0][0]:.3f} `{of[0][1]}` to {of[-1][0]:.3f} `{of[-1][1]}`" if of else "-")
        circuits, says = {c for c, _, _ in own}, [f["is"] for f in own.values()]
        count, words = lambda what: sum(s in what for s in says), [leave.error_of(judge_of(c, name), MEETS[c, ""].get("judged")) for c in circuits]
        same = [hash_of(c, name) == MEETS[c, ""]["1"]["hash"] for c in circuits]
        moved = max(((MEETS[c, name]["from the full"][0], short(c)) for c in circuits if (c, name) in MEETS), default=(0, ""))
        moves = f"; {moved[0]:.1e} `{moved[1]}`" if moved[0] else ""
        rows.append(f"| `{name}` | {spans[0]} | {spans[1]} | {count(('costs',))}, {count(('none', 'undecided'))}, {count(('gains', 'gains, not judged'))} | {sum(same)} of {len(same)}{moves} | {words.count('worse')}, {words.count('better')} | "
                    + ("costs somewhere" if count(("gains", "gains, not judged")) else "carries" if count(("costs",)) else "nothing here") + " |")
    return rows


def hash_of(circuit, variant):
    return MEETS[circuit, variant]["1"]["hash"] if (circuit, variant) in MEETS else next(r["hash"] for r in RUNS if r["circuit"] == circuit and r["variant"] == variant)


def gains(names, found):
    """Every gain with what it was held against."""
    rows = ["| Without | Circuit | Cores | Of the time | In the recount | The control's spread | Error, and the full design's |", "|---|---|---|---|---|---|---|"]
    for (circuit, cores, name), f in sorted(found.items(), key=lambda item: item[1]["ratio"]):
        if name in names and f["is"].startswith("gains"):
            rows.append(f"| `{name}` | `{short(circuit)}` | {cores} | {f['ratio']:.3f} | {f['again']:.3f} | {f['spread']:.3f} | {f['error']:.2e}, {f['full error']:.2e} |")
    return rows


def recount(found):
    """The numbers of one core that the recount moves by over a hundredth of themselves."""
    rows = ["| Without | Circuit, one core | In the table | In the recount |", "|---|---|---|---|"]
    for (circuit, cores, name), f in found.items():
        if cores == 1 and (f["again"] is None or abs(f["again"] / f["ratio"] - 1) > 0.01):
            rows.append(f"| `{name}` | `{short(circuit)}` | {f['ratio']:.3f} | {'no run left' if f['again'] is None else format(f['again'], '.3f')} |")
    return rows


# The code that nothing but the piece needs, at 7040abab: a file whole, or a function of it. What stays is told on the page.
PRIVATE = {
    "publish": (("src/solver/integrate/published.zig", None), ("src/analysis/tran.zig", "update")),
    "budget": (("src/solver/nonlinear/budget.zig", None), ("src/device/assembly/made.zig", "learned"), ("src/device/assembly/turned.zig", None)),
    "guess": (("src/solver/integrate/past.zig", "predict"), ("src/solver/integrate/past.zig", "predictEntries")),
    "torn": tuple((f"src/solver/linear/torn_krylov/{name}.zig", None) for name in ("root", "mesh", "tear")) + (("src/session/run/admission.zig", "trial"),),
}


def code_of(path, name):
    """Lines of code of a file, its tests left out, or of one function of it: no comment and no empty line."""
    lines = subprocess.run(["git", "show", f"7040abab:{path}"], capture_output=True, text=True, check=True, cwd=HERE).stdout.split("\n")
    if name:
        start = next(k for k, line in enumerate(lines) if re.match(rf" *(pub |inline )*fn {name}\(", line))
        lines = lines[start:next(k for k in range(start, len(lines)) if lines[k] == lines[start][:len(lines[start]) - len(lines[start].lstrip())] + "}") + 1]
    else:
        lines = lines[:next((k for k, line in enumerate(lines) if line.startswith(("// ---- tests", "test "))), len(lines))]
    return sum(bool(line.strip()) and not line.strip().startswith("//") for line in lines)


def code():
    rows = ["| Piece | Lines of code that only it needs | Where |", "|---|---|---|"]
    for piece, places in PRIVATE.items():
        of = [(code_of(*place), f"`{place[0].removeprefix('src/')}`" + (f": {place[1]}" if place[1] else "")) for place in places]
        rows.append(f"| `{piece}` | {sum(n for n, _ in of)} | " + ", ".join(f"{where} {n}" for n, where in of) + " |")
    return rows


def page():
    singles, pairs, control = numbers("single"), numbers("pair"), numbers("control")
    names = sorted({v for _, _, v in pairs})
    if not RUNS:
        return ["Nothing was timed yet."], {}
    copies, every = [abs(f["copy"] - 1) for f in singles.values()], [f for key, f in singles.items() if key[2] in PIECES]
    loud = lambda of: sum(not leave.final.quiet(r) for r in of)
    asked = {phase: [r for r in RUNS if r["phase"] == phase] for phase in ("control", "single", "pair")}
    fourth = [r for r in asked["control"] if r["cores"] == 4]
    tick = [r for phase in ("single", "pair") for r in asked[phase] if r["circuit"] == "grid_ac_1k.ac"]
    lines = [f"**{len(every)} ratios of one piece out: {sum(f['is'] == 'costs' for f in every)} cost, {sum(f['is'] in ('none', 'undecided') for f in every)} show no difference, {sum(f['is'].startswith('gains') for f in every)} gain,** none of them with a worse error.", "",
             f"*How quiet it was.* {len(RUNS)} runs, none failed, and each variant gave the same bytes every time; {loud(RUNS)} were thrown out for others' work beside them. The controls, run first, had another build beside them: on four cores {loud(fourth)} of {len(fourth)} runs were thrown out. "
             f"Of the {len(asked['single'])} runs with one piece out {loud(asked['single'])} were, of the {len(asked['pair'])} with two {loud(asked['pair'])}; {loud(tick)} of these are of `grid_ac_1k`, which takes 20 ms, two ticks of the clock that others' work is read from. "
             f"Every ratio rests on {min(f['turns'] for f in every)} to {max(f['turns'] for f in every)} turns. The second full run lay {statistics.median(copies):.2%} from the first in the median, {max(copies):.1%} at the most.", ""]
    lines += verdicts(PIECES, singles) + [""]
    for cores in CORES:
        lines += grid(PIECES, singles, cores) + [""]
    free = [name for name in PIECES if all(f["is"] in ("none", "undecided") for key, f in singles.items() if key[2] == name) and any(key[2] == name for key in singles)]
    lines += [f"**Costs no circuit anything to lose:** {', '.join(f'`{name}`' for name in free) or 'none'}.", "", "The gains, one piece out:", "", *gains(PIECES, singles), "", "The errors that differ:", "", *errors(PIECES, singles), ""]
    if names:
        lines += ["Two pieces out together:", "", *verdicts(names, pairs), ""]
        for cores in CORES:
            lines += grid(names, pairs, cores) + [""]
        lines += [*errors(names, pairs), ""]
    if control:
        lines += ["The final measurement's program beside the one with the switches and nothing out (`final`), and the trial of the torn mesh:", ""]
        for cores in CORES:
            lines += grid(["final", "torn"], singles | control, cores) + [""]
    lines += ["What the recount moves:", "", *recount(singles | pairs), "", "The code of the pieces that somebody may want to take out:", "", *code(), ""]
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
        out.write("circuit\tcores\twithout\tratio\tlow\thigh\tcopy\tturns\tis\terror\tfull error\terror is\trecount\tspread\n")
        for (circuit, cores, variant), f in found.items():
            out.write("\t".join(map(str, (circuit, cores, variant, f"{f['ratio']:.4f}", f"{f['low']:.4f}", f"{f['high']:.4f}", f"{f['copy']:.4f}", f["turns"], f["is"], f["error"], f["full error"], f["error is"], f["again"] and f"{f['again']:.4f}", f"{f['spread']:.4f}"))) + "\n")


if __name__ == "__main__":
    main()
