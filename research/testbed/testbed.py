"""What run.py and bound.py share: the headers of the ideas, one run of the program, curves of work against error."""
import glob
import json
import math
import os
import re
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor

import cases
import price

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = cases.DATA
PROGRAM = os.path.join(DATA, "build", "testbed")
# Loosest to tightest. The knob scales reltol, vntol, abstol and chgtol together, and the longest step by its root.
SCALES = (8, 4, 2, 1.4, 1, 0.7, 0.5, 0.35, 0.25, 0.125, 0.06, 0.03)
FULL_SCALES = (4, 2, 1, 0.5, 0.25, 0.125)   # the full cases: the tight end costs the most and decides the least
COUNTS = ("steps", "rounds", "iterations", "evaluations", "value_evaluations", "assembled", "factors", "factor_pairs", "factor_entries", "solves", "solve_entries", "bytes")


class Refused(Exception):
    """The program will not run this: two ideas in one hook, a singular matrix, no convergence."""


def headers():
    """Idea id -> the fields of its header (README.md lists them)."""
    found = {}
    for path in sorted(glob.glob(os.path.join(HERE, "ideas", "*.cpp"))):
        fields, last = {"file": os.path.relpath(path, HERE)}, None
        for line in open(path):
            if not line.startswith("//"):
                break
            field = re.match(r"// ([a-z-]+): (.*)", line)
            if field:
                last = field.group(1)
                fields[last] = field.group(2).strip()
            elif last:
                fields[last] += " " + line[2:].strip()
        missing = {"idea", "name", "changes", "class", "bench", "hooks", "term", "kill"} - set(fields)
        if missing:
            raise SystemExit(f"{path}: the header lacks {', '.join(sorted(missing))}")
        found[fields["idea"]] = fields
    return found


def build():
    done = subprocess.run(["make", "-s", "-C", HERE, f"DATA={DATA}"] + ([f"MODEL={os.environ['TESTBED_MODEL']}"] if "TESTBED_MODEL" in os.environ else []), capture_output=True, text=True)
    if done.returncode != 0:
        raise SystemExit(done.stdout + done.stderr)


def run(bench, case, ideas=(), prices=None, keep_rounds=False, **options):
    """One run; with `prices` its modelled times too (`modelled`, in ms)."""
    with tempfile.TemporaryDirectory() as work:
        command = [PROGRAM, bench, case, f"ideas={','.join(ideas)}", f"data={DATA}"] + [f"{k}={v}" for k, v in options.items()]
        log = os.path.join(work, "rounds")
        if prices and bench != "matrix":
            command.append(f"rounds={log}")
        done = subprocess.run(command, capture_output=True, text=True)
        if done.returncode == 3:
            raise Refused(done.stderr.strip().removeprefix("refused: "))
        if done.returncode != 0:
            raise SystemExit(f"{' '.join(command)}\n{done.stderr[-2000:]}")
        result = json.loads(done.stdout)
        if prices and bench != "matrix":
            counts = result["counts"]
            result["rounds"] = price.read_log(log)
            result["modelled"] = {k: v / 1e3 for k, v in price.modelled(prices, result["rounds"], result["size"], counts["steps"] + counts["rejected"]).items()}
            if not keep_rounds:
                del result["rounds"]
        return result


BASELINES = {}   # a batch asks for the same baseline once an idea


def many(jobs):
    """Runs several at once; counts do not depend on load. A refusal comes back in place of its result."""
    def one(job):
        (_, _, ideas, _), key = job[0], repr(job)
        if key in BASELINES:
            return BASELINES[key]
        try:
            result = run(*job[0], **job[1])
        except Refused as why:
            result = {"refused": str(why)}
        if not ideas:
            BASELINES[key] = result
        return result
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        return list(pool.map(one, jobs))


def work_of(result):
    """Every number a saving can be quoted on."""
    out = {k: result["counts"][k] for k in COUNTS}
    out["evaluation_work"] = out["evaluations"] + 0.75 * out["value_evaluations"]
    out.update({f"time_{k}": v for k, v in result["modelled"].items()})
    return out


class Curve:
    """Work against error over the scales. The error of a tolerance is the worst at it or at any tighter one, so that one
    lucky run cannot win; the same rule reads the baseline."""

    def __init__(self, results, norm):
        self.points, worst = [], 0.0
        for result in reversed([r for r in results if "refused" not in r]):   # from the tightest
            worst = max(worst, result["error"][norm])
            self.points.append((worst, work_of(result)))

    def at(self, error):
        """The work at `error`, and how it was found: `=` read between two runs, `<` no run was that bad (the true work
        is less still), `>` no run was that good."""
        if not self.points or self.points[0][0] > error:
            return None, ">"
        inside = [p for p in self.points if p[0] <= error]
        if len(inside) == len(self.points):
            return inside[-1][1], "<"
        (e0, w0), (e1, w1) = inside[-1], self.points[len(inside)]
        u = math.log(error / e0) / math.log(e1 / e0)
        between = lambda a, b: math.exp(math.log(a) * (1 - u) + math.log(b) * u) if a > 0 and b > 0 else a * (1 - u) + b * u
        return {k: between(w0[k], w1[k]) for k in w0}, "="


CLOSE = 0.05


RESOLUTION = 0.005   # of a comparison of total errors, for an idea that moves the grid
EQUAL = 0.001        # two distances this near are one: the converged run stops at 1e-9 V or below, the smallest distances are 5e-7 V
SHARE = 0.01         # of ngspice's total error, that an idea which keeps the grid may add
STEP_RULE = {"propose", "judge", "bound", "formula", "transient"}   # an idea on one of these hooks steps by a rule of its own


def own_steps(headers):
    """Does an idea among these headers change how steps are chosen, judged or integrated?"""
    return any(STEP_RULE & set(re.findall(r"[a-z_]+", h["hooks"])) for h in headers)


def accuracy(base, idea, own=False):
    """How much of its accuracy limit an idea uses on one case at the default tolerances (CAMPAIGN.md, "Added error"): the
    larger of worst node and rms. An idea that leaves the step rule alone (not `own`) and accepts and rejects as many steps
    as ngspice keeps the grid, however little its points moved: its distance from the converged solution on its own grid, over the larger of
    ngspice's own distance there and 1% of ngspice's total error. Any other: the total against the fine run at the fine
    run's times, over ngspice's plus the resolution."""
    total = max(idea["error_at_fine"][n] / base["error_at_fine"][n] for n in ("worst", "rms"))
    same = all(idea["counts"][c] == base["counts"][c] for c in ("steps", "rejected"))
    if "added" in idea and "added" in base and same and not own:
        share = max(idea["added"][n] / max(base["added"][n], SHARE * base["error"][n]) for n in ("worst", "rms"))
        return {"grid": "kept", "share": 1.0 if 1 < share <= 1 + EQUAL else share, "total": total}
    return {"grid": "moved", "share": total / (1 + RESOLUTION), "total": total}


def ratio(before, after):
    return before / after if after else (math.inf if before else 1.0)


def equal_error(base, idea, scales):
    """The saving on every kind of work at the error the baseline reaches at its defaults, the smaller of two norms
    (worst node and time; root mean square over nodes and time). An idea whose error at the defaults is within `CLOSE`
    of the baseline's is compared there: error is a noisy function of tolerance, and a curve that is flat turns a
    thousandth of error into a fifth of the work."""
    out, marks = None, ""
    at = scales.index(1)
    for norm in ("worst", "rms"):
        if "refused" not in idea[at] and abs(idea[at]["error"][norm] / base[at]["error"][norm] - 1) <= CLOSE:
            b, i = work_of(base[at]), work_of(idea[at])
            saving = {k: ratio(b[k], i[k]) for k in b}
            out, marks = saving if out is None else {k: min(out[k], saving[k]) for k in out}, marks + "="
            continue
        ours, theirs = Curve(base, norm), Curve(idea, norm)
        target = max(r["error"][norm] for r, s in zip(base, scales) if s <= 1 and "refused" not in r)
        (b, _), (i, mark) = ours.at(target), theirs.at(target)
        marks += mark
        if i is None:
            return None, marks
        saving = {k: ratio(b[k], i[k]) for k in b}
        out = saving if out is None else {k: min(out[k], saving[k]) for k in out}
    return out, marks
