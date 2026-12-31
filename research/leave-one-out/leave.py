"""Leave one piece out of the final engine: the runs. README.md has the pieces, the circuits and the rule; table.py draws the table from what this writes.

    python3 -B leave.py meets [circuit]...   untimed, beside other work: every variant once on one core and on four; bytes, instructions, error -> meets.jsonl
    python3 -B leave.py plan                 the turns and the length of the timed run, from meets.jsonl
    python3 -B leave.py run <until HHMM>     the timed run, by night.sh alone: singles in two passes, then the pairs -> runs.jsonl
    python3 -B leave.py test                 the arithmetic below, without a simulator

The program is `work/bin/leave-2` (switches.patch on 7040abab); a piece is named to it in the variable LEAVE. `lanes` is `work/bin/leave-lanes-2` (lanes.patch on top).
What is run and how it is judged is the final measurement's (`research/final/final.py`): the decks, the careful runs, others' work beside a run."""
import hashlib
import json
import os
import resource
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.append(os.path.join(HERE, "../final"))
import final  # noqa: E402

W = final.W
OUT = os.environ.get("LEAVE_OUT", W + "/leave-one-out")
PERF = "/nix/store/vc6vmrbd28j9hwq4gqr6f9dbz9nyv0w5-perf-linux-7.3.9/bin/perf"
PIECES = ("start", "reductions", "order", "guess", "replay", "budget", "kernels", "lanes", "groups", "held", "thinned", "choice", "crew", "publish")
CIRCUITS = ("logic_10k", "drawn_10k_2ns", "logic_10k_awake", "asap7_1000", "pll_settled", "grid_1m",
            "filter_bank_1k.tran", "ring_10k.tran", "ecl_chain_1k.tran", "grid_ac_1k.ac", "sram_10k.tran", "tran_chain_10k.tran")
CORES = (1, 4)
ASIDE = {"grid_ac_1k.ac": ("torn",)}  # no piece of the list, and in no pair: the trial that says whether to tear the supply mesh out, which this circuit alone meets
# Seconds of the full design on one core and on four, `research/final/results.md`: with the instructions of a variant they foretell its time, which the untimed pass, on a crowded machine, does not.
TOOK = dict(zip(CIRCUITS, ((0.333, 0.155), (5.6, 2.44), (0.52, 0.162), (0.432, 0.139), (0.526, 0.231), (11.3, 7.95), (0.211, 0.111), (0.302, 0.11), (0.606, 0.311), (0.0224, 0.0182), (0.493, 0.178), (0.224, 0.104))))
CONTROL, CONTROL_TURNS = ("logic_10k", "sram_10k.tran"), 15
QUICK = 0.9  # seconds
SAME = 5e-4  # of the instructions: a piece that the circuit does not meet
TURNS = (5, 25)  # the fewest and the most
SHARE = 600  # seconds for the singles of one circuit on one count of cores, where the fewest turns leave the choice


def program(variant):
    return f"{W}/bin/{'final' if variant == 'final' else 'leave-lanes-2' if 'lanes' in variant.split('+') else 'leave-2'}/bin/circuit-spice"


def path_of(circuit):
    """The deck the judge knows the circuit by; ours lies beside it where the two differ."""
    return final.ROWS[circuit][1] if circuit in final.ROWS else final.deck_path(circuit)


def once(circuit, variant, cores, folder, limit=None, count=False):
    """One run of a variant ("" is the full design) by a fresh copy of its program: seconds, others' work beside it, the answer's hash, and where it lies.
    `count` runs it under perf for its instructions, and then its seconds are no time."""
    here = f"{folder}/{circuit}"
    os.makedirs(here + "/data", exist_ok=True)
    if not os.path.exists(here + "/deck.cir"):
        open(here + "/deck.cir", "w").write(final.deck_of(final.beside(path_of(circuit))))
    copy, answer = final.fresh(program(variant), here + "/circuit-spice"), here + "/o.raw"
    if os.path.exists(answer):
        os.remove(answer)
    on = "0" if cores == 1 else f"0-{cores - 1}"
    words = [copy, "deck.cir", "out=o.raw", "format=raw", f"threads={cores}"]
    words = [PERF, "stat", "-x,", "-o", here + "/stat", "-e", "instructions:u", *words] if count else ["taskset", "-c", on, *words]
    env = {"HOME": here + "/data", "XDG_DATA_HOME": here + "/data", "PATH": "/usr/bin"} | ({"LEAVE": variant.replace("+", ",")} if variant not in ("", "final") else {})
    before, work, began = os.times(), final.busy(on), time.perf_counter()
    try:
        done = subprocess.run(words, cwd=here, capture_output=True, text=True, errors="replace", timeout=limit, env=env,
                              preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_AS, (24 << 30, 24 << 30)))
    except subprocess.TimeoutExpired:
        return {"seconds": None, "failed": f"over {limit:.0f} s"}
    took, after = time.perf_counter() - began, os.times()
    spent = after.children_user + after.children_system - before.children_user - before.children_system
    if done.returncode or not os.path.exists(answer):
        return {"seconds": None, "failed": f"exit {done.returncode}: {(done.stdout + done.stderr)[-300:]}"}
    found = {"seconds": took, "others": max(0.0, final.busy(on) - work - spent) / took, "spent": spent, "hash": hashlib.sha256(open(answer, "rb").read()).hexdigest()[:16]}
    if count:
        found["instructions"] = int(next(line for line in open(here + "/stat") if "instructions" in line).split(",")[0])
    return found


def judged(circuit, folder):
    """The answer that lies in `folder` against the careful run, and its rows."""
    values = final.raw(f"{folder}/{circuit}/o.raw")
    final.whole(circuit, open(f"{folder}/{circuit}/deck.cir").read(), values)
    return final.judged(circuit, path_of(circuit), values), final.rows_of(path_of(circuit), values)


def keep(name, line):
    os.makedirs(OUT, exist_ok=True)
    open(f"{OUT}/{name}.jsonl", "a").write(json.dumps(line) + "\n")


def kept(name):
    path = f"{OUT}/{name}.jsonl"
    return [json.loads(line) for line in open(path)] if os.path.exists(path) else []


def meets(circuits):
    for circuit in circuits:
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="leave.") as folder:
            full, slowest = {}, 60
            for variant in ("", "final", *PIECES, *ASIDE.get(circuit, ())):
                line = {"circuit": circuit, "variant": variant}
                for cores in CORES:
                    began = time.time()
                    found = once(circuit, variant, cores, folder, limit=40 * slowest, count=cores == 1)
                    line[str(cores)] = found
                    if found["seconds"] is None:
                        continue
                    if cores == 1:
                        line["judged"], rows = judged(circuit, folder)
                        if not variant:
                            full, slowest = {"rows": rows, "instructions": found["instructions"]}, max(30, time.time() - began)
                        line["from the full"] = final.coverage.apart(final.asked_of(path_of(circuit)).split()[0], rows, full["rows"])
                keep("meets", line | {"at": time.strftime("%T")})
                one, four = line["1"], line["4"]
                print(f"{circuit:20} {variant or 'full':11}", one.get("failed") or f"{one['seconds']:7.2f} s, {one['instructions'] / full['instructions']:.4f} of the instructions, {one['hash']}, "
                      f"error {line['judged'] and line['judged']['error']}, from the full {line['from the full']}", "| four:", four.get("failed") or f"{four['seconds']:.2f} s{'' if four['hash'] == one.get('hash') else ' OTHER BYTES'}", flush=True)


def touches(line, full):
    """Whether a circuit meets what the variant of `line` leaves out: other bytes or other instructions."""
    return line["1"].get("hash") != full["1"]["hash"] or abs(line["1"]["instructions"] / full["1"]["instructions"] - 1) > SAME


def met():
    """Per circuit the variants of one piece that it meets, on one core and on four, and what each will take, by the last line of each in the untimed pass."""
    last = {(line["circuit"], line["variant"]): line for line in kept("meets")}
    out = {}
    for (circuit, variant), line in last.items():
        full = last[circuit, ""]
        for cores in CORES if variant != "final" else ():
            found = line[str(cores)]
            if found["seconds"] is None:
                continue
            if not variant or (cores > 1 if variant == "crew" else touches(line, full)):
                out.setdefault((circuit, cores), {})[variant] = TOOK[circuit][cores > 1 and variant != "crew"] * line["1"]["instructions"] / full["1"]["instructions"]
    return {key: out[key] for circuit in CIRCUITS for key in ((circuit, 1), (circuit, 4)) if key in out}


def brackets(variants, turn):
    """The order of one turn: the full design before and behind every two variants, turned round each turn."""
    order = list(variants) if turn % 2 == 0 else list(variants)[::-1]
    return [order[k:k + 2] for k in range(0, len(order), 2)]


def length(took):
    """Seconds of one turn: every variant, the full design once more than there are brackets, and a fresh copy of the program for each."""
    variants = [v for v in took if v]
    runs = [took[v] for v in variants] + [took[""]] * (len(brackets(variants, 0)) + 1)
    return sum(runs) + 0.25 * len(runs)


def turns_of(took):
    return max(TURNS[0], min(TURNS[1], int(SHARE / length(took))))


def turn_of(circuit, cores, variants, turn, phase, folder, hashes, limits):
    """One turn; a line a run. A run beside others' work is asked again, up to three times."""
    def run(variant, at):
        for attempt in range(4):
            found = once(circuit, variant, cores, folder, limit=limits.get(variant, 1800))
            if found["seconds"] is not None:
                known = hashes.setdefault(variant, None)
                if known is None:
                    hashes[variant] = found["hash"]
                    if "+" in variant and cores == 1:
                        found["judged"] = judged(circuit, folder)[0]
                found["same"] = found["hash"] == hashes[variant]
            keep("runs", {"phase": phase, "circuit": circuit, "cores": cores, "turn": turn, "bracket": at, "variant": variant, "attempt": attempt} | found)
            if found["seconds"] is None or final.quiet(found):
                return
    run("", 0)
    for at, pair in enumerate(brackets(variants, turn)):
        for variant in pair:
            run(variant, at)
        run("", at + 1)


def ratios(lines):
    """Of the lines of one circuit on one count of cores: per variant its ratio a turn, and per variant that of the copy around it. A run that was disturbed, or gave other bytes, counts in none."""
    good = {}
    for line in lines:
        if line["seconds"] is not None and final.quiet(line) and line["same"]:
            good[line["phase"], line["turn"], line["bracket"], line["variant"]] = line["seconds"]
    out = {}
    for (phase, turn, at, variant), seconds in good.items():
        ends = [good.get((phase, turn, at + k, "")) for k in (0, 1)]
        if variant and None not in ends:
            out.setdefault(variant, []).append((seconds / statistics.mean(ends), ends[1] / ends[0], seconds))
    return out


def level(lines, cores):
    """The median of `ratios` once more without the runs that began on a processor still quick from the one before, found after the run (README, "What the night taught"): on one core a run straight behind one
    of 0.9 s and more is 5 to 8% quicker. Such a run counts for nothing here, and a variant is held to the full run on its other side where one of the two is such. Circuits that take longer
    than that themselves run on such a processor throughout, and four cores do not show it: there the runs are left as they are. A variant none of whose runs is left is not in it."""
    if cores > 1 or statistics.median(line["seconds"] for line in lines if not line["variant"]) >= QUICK:
        return {variant: statistics.median(r for r, _, _ in of) for variant, of in ratios(lines).items()}
    good, before, out = {}, None, {}
    for line in lines:
        if line["seconds"] is not None and final.quiet(line) and line["same"] and not (before and before["turn"] == line["turn"] and before["phase"] == line["phase"] and before["seconds"] >= QUICK):
            good[line["phase"], line["turn"], line["bracket"], line["variant"]] = line["seconds"]
        before = line
    for (phase, turn, at, variant), seconds in good.items():
        ends = [good[key] for key in ((phase, turn, at + k, "") for k in (0, 1)) if key in good]
        if variant and ends:
            out.setdefault(variant, []).append(seconds / statistics.mean(ends))
    return {variant: statistics.median(of) for variant, of in out.items()}


def spread(lines):
    """What the control shows of one circuit on one count of cores: every full run between two others is a variant that leaves nothing out. The furthest from 1 of its medians, a place in the turn each;
    where a turn has no such place the median of its last full run over its first."""
    good = {(r["phase"], r["turn"], r["bracket"]): r["seconds"] for r in lines if not r["variant"] and r["seconds"] is not None and final.quiet(r)}
    out = {}
    for (phase, turn, at), seconds in good.items():
        ends = [good.get((phase, turn, at + k)) for k in (-1, 1)]
        if None not in ends:
            out.setdefault((phase, at), []).append(seconds / statistics.mean(ends))
    out = out or {"ends": [good[phase, turn, 1] / good[phase, turn, 0] for phase, turn, at in good if at == 0 and (phase, turn, 1) in good]}
    return max(abs(statistics.median(of) - 1) for of in out.values())


def said(of):
    """The number of a variant: its median ratio, the copy's, the middle half of the turns, and whether it is a difference: -1 faster without, 1 slower, 0 none."""
    values, copies = sorted(r for r, _, _ in of), [c for _, c, _ in of]
    ratio, copy = statistics.median(values), statistics.median(copies)
    low, high = (statistics.quantiles(values, n=4)[::2] if len(values) >= 5 else (values[0], values[-1])) if len(values) > 1 else (ratio, ratio)
    bar = 0.01 + abs(copy - 1)
    return {"ratio": ratio, "copy": copy, "low": low, "high": high, "turns": len(values), "difference": 1 if ratio > 1 + bar and low > 1 else -1 if ratio < 1 - bar and high < 1 else 0}


def error_of(own, full):
    """"worse", "better" or "equal" beside the full design's error, by the rule of the page; None where nobody judged it."""
    if not own or not full or not own["error"] or not full["error"]:
        return "worse" if full and full["error"] and own and not own["error"] else None
    a, b = own["error"][1], full["error"][1]
    return "equal" if max(a, b) < 1e-6 or 0.95 * b <= a <= 1.05 * b else "worse" if a > b else "better"


def cheap(lines):
    """The pairs of the page's rule: of the pieces that cost under 2% on one core or on four, or gain somewhere at an equal or better error, the four cheapest to lose, two at a time."""
    last = {(line["circuit"], line["variant"]): line for line in kept("meets")}
    found = {}
    for circuit in CIRCUITS:
        for cores in CORES:
            for variant, of in ratios([r for r in lines if r["circuit"] == circuit and r["cores"] == cores]).items():
                own = said(of)
                gains = own["difference"] < 0 and error_of(last[circuit, variant]["judged"], last[circuit, ""]["judged"]) != "worse"
                found.setdefault(variant, []).append((cores, own["ratio"], gains))
    means = {}
    for variant, of in found.items():
        by = [statistics.geometric_mean([r for c, r, _ in of if c == cores]) for cores in CORES if any(c == cores for c, _, _ in of)]
        if variant in PIECES and (min(by) < 1.02 or any(g for _, _, g in of)):
            means[variant] = min(by)
    four = sorted(means, key=means.get)[:4]
    return [f"{a}+{b}" for k, a in enumerate(four) for b in four[k + 1:]]


def say(text):
    print(time.strftime("%d %T"), text, flush=True)


def run(until):
    """The whole timed run: half of every row's turns, then the other half, then the pairs. No turn begins that would end after `until`."""
    plan = met()
    end = time.time() + (int(until[:2]) * 3600 + int(until[2:]) * 60 - (time.localtime().tm_hour * 3600 + time.localtime().tm_min * 60)) % 86400
    last = {(line["circuit"], line["variant"]): line for line in kept("meets")}
    hashes = {(circuit, cores): {v: last[circuit, v][str(cores)]["hash"] for v in took} for (circuit, cores), took in plan.items()}

    def row(circuit, cores, took, turns, phase):
        variants = [v for v in took if v]
        say(f"begin {phase} {circuit} on {cores}: {len(variants)} variants, turns {turns.start} to {turns.stop - 1}")
        done = 0
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="leave.") as folder:
            for turn in turns:
                if time.time() + length(took) > end:
                    say(f"no time left for turn {turn} of {circuit} on {cores}")
                    break
                turn_of(circuit, cores, variants, turn, phase, folder, hashes[circuit, cores], {v: 60 + 10 * t for v, t in took.items()})
                done += 1
        say(f"end {phase} {circuit} on {cores}: {done} turns, exit 0")

    for circuit in CONTROL:  # the program of the final measurement beside the one with the switches, nothing out
        for cores in CORES:
            hashes[circuit, cores]["final"] = hashes[circuit, cores][""]
            row(circuit, cores, {"": plan[circuit, cores][""], "final": plan[circuit, cores][""]}, range(CONTROL_TURNS), "control")
    for half in (0, 1):
        for (circuit, cores), took in plan.items():
            turns = turns_of(took)
            row(circuit, cores, took, range(0, (turns + 1) // 2) if half == 0 else range((turns + 1) // 2, turns), "single")
    pairs = cheap([r for r in kept("runs") if r["phase"] == "single"])
    say(f"pairs: {pairs}")
    for (circuit, cores), took in plan.items():
        # A pair is met where one of its two is; it takes what the slower of them does.
        both = {"": took[""]} | {p: max(took.get(v, took[""]) for v in p.split("+")) for p in pairs if any(v in took for v in p.split("+"))}
        if len(both) > 1:
            row(circuit, cores, both, range(turns_of({v: 2 * t for v, t in both.items()})), "pair")
    return 0


def test():
    """Oracle: by hand. Two variants between runs of 1.00 and 1.02 s: 1.111 and 2.02 over 1.01 are 1.1 and 2; the copy is 1.02."""
    line = lambda at, v, s, others=0.0, same=True, turn=0: {"phase": "single", "turn": turn, "bracket": at, "variant": v, "seconds": s, "others": others, "same": same}
    one = ratios([line(0, "", 1.0), line(0, "a", 1.111), line(0, "b", 2.02), line(1, "", 1.02), line(1, "c", 3.0, others=0.5), line(2, "", 1.0)])
    assert abs(one["a"][0][0] - 1.1) < 1e-12 and abs(one["b"][0][0] - 2) < 1e-12 and abs(one["a"][0][1] - 1.02) < 1e-12 and "c" not in one
    assert said([(1.02, 1.0, 1)] * 5)["difference"] == 1 and said([(1.02, 1.015, 1)] * 5)["difference"] == 0 and said([(0.98, 0.995, 1)] * 5)["difference"] == -1
    assert said([(r, 1.0, 1) for r in (0.97, 0.98, 0.985, 1.01, 1.02)])["difference"] == 0  # its upper quarter lies over 1
    assert said([(r, 1.0, 1) for r in (0.95, 0.96, 1.001)])["difference"] == 0  # three turns, one on the other side
    judge = lambda e: {"error": [e, e]}
    assert [error_of(judge(e), judge(1e-3)) for e in (1.04e-3, 1.06e-3, 0.94e-3)] == ["equal", "worse", "better"] and error_of(judge(9e-7), judge(1e-9)) == "equal"
    assert brackets("abc", 0) == [["a", "b"], ["c"]] and brackets("abc", 1) == [["c", "b"], ["a"]]
    print("right")


def main():
    what, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if what == "meets":
        meets(rest or CIRCUITS)
    elif what == "plan":
        total = 0
        for (circuit, cores), took in met().items():
            total += turns_of(took) * length(took)
            print(f"{circuit:20} {cores} core(s): {len(took) - 1:2} variants, {turns_of(took):2} turns of {length(took):6.1f} s; not met or not ended: {', '.join(v for v in PIECES if v not in took)}")
        print(f"singles {total / 3600:.2f} h; the pairs at most half of it again")
    elif what == "run" and rest:
        sys.exit(run(rest[0]))
    elif what == "test":
        test()
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
