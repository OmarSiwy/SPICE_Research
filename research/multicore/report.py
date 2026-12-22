#!/usr/bin/env python3
"""The tables of REPORT.md from one run's outputs (a copy of the volume's
out/<run>/): every case at every core count, the ratios against stock
ngspice with OpenMP and against ngspice built without it, the scaling per
worker count, the pool's latencies and FIDELITY.md section 2's 16-core
estimates beside the measurement. Markdown on standard output.

Ratio = ngspice's analysis time / the core's build + run (above 1: the core
is faster), as research/vs-ngspice/compare.py defines it; medians of the
runs, ranges in brackets where asked.

Usage: python3 -I report.py <run dir> [<second run dir>]
With a second run (the same cases with the drivers built on another
machine file), a last table sets the core's times of the two side by side.
"""
import json
import os
import sys

# FIDELITY.md section 2, the 3x plan's table: the 2-vCPU host's ngspice and
# 1-worker core medians, the 16-core estimate with the core fixes W0 to W10
# (ms and ratio against single-threaded ngspice), and the ratio with VerA's
# W11 added.
ESTIMATES = {
    "op_chain_100": (2.02, 2.21, 0.95, 2.1, 2.7),
    "op_chain_1k": (63.5, 20.8, 7.8, 8.1, 12.9),
    "op_chain_10k": (2423, 249, 90, 27, 41),
    "tran_chain_100": (40.2, 75.0, 9.6, 4.2, 5.7),
    "tran_chain_1k": (520, 773, 62, 8.4, 12.0),
    "tran_chain_10k": (7638, 9657, 827, 9.2, 12.5),
    "tran_post_200": (121, 151, 32, 3.7, 4.3),
    "tran_post_2k": (2308, 1656, 176, 13.1, 15.8),
    "dc_sweep_64": (14.6, 68.6, 3.4, 4.3, 7.2),
    "dc_sweep_1024": (134, 1386, 40, 3.4, 4.9),
    "ac_cs_1001": (0.88, 0.40, 0.12, 7, 7.8),
    "ac_amp_100": (17.9, 24.4, 4.3, 4.1, 4.8),
    "op_mesh_1k": (183, 681, 25, 7.4, 7.9),
}
ORDER = list(ESTIMATES)


def load(run):
    cases = {}
    folder = os.path.join(run, "cases")
    for name in ORDER:
        path = os.path.join(folder, f"{name}.json")
        if os.path.exists(path):
            with open(path) as handle:
                cases[name] = json.load(handle)
    return cases


def ms(seconds):
    value = seconds * 1e3
    if value >= 100:
        return f"{value:,.0f}"
    if value >= 10:
        return f"{value:.1f}"
    return f"{value:.2f}"


def core_s(record, k):
    return record["core"][str(k)]["build_run_s"]["median"]


def omp_s(record, k):
    return record["ngspice_omp"][str(k)]["analysis_s"]["median"]


def serial_s(record):
    return record["ngspice_serial"]["analysis_s"]["median"]


def evaluate_ns(record, k):
    regions = record["probe"][str(k)]["regions"]
    return regions.get("evaluate", [0, 0, 0])[2]


def times_table(cases, counts):
    out = ["| Case | ngspice serial | " + " | ".join(f"core {k}w; OMP {k}t" for k in counts) + " |",
           "|---|---|" + "---|" * len(counts)]
    for name, record in cases.items():
        cells = []
        for k in counts:
            if str(k) in record["core"]:
                cells.append(f"{ms(core_s(record, k))}; {ms(omp_s(record, k))}")
            else:
                cells.append("n/a")
        out.append(f"| `{name}` | {ms(serial_s(record))} | " + " | ".join(cells) + " |")
    return "\n".join(out)


def paired(record, k, against):
    """The median over runs of ngspice's time over the core's in the same
    run (the runs interleave, so each pair is minutes apart at most): less
    moved by the host's drift than a ratio of two medians."""
    cores = record["core"][str(k)]["build_run_s"].get("values", [])
    if against == "serial":
        others = record["ngspice_serial"]["analysis_s"].get("values", [])
    else:
        others = record["ngspice_omp"][str(k)]["analysis_s"].get("values", [])
    ratios = sorted(o / c for o, c in zip(others, cores) if c)
    return ratios[len(ratios) // 2] if len(ratios) % 2 else sum(ratios[len(ratios) // 2 - 1:len(ratios) // 2 + 1]) / 2


def ratio_table(cases, counts):
    out = ["| Case | Best core count; core ms [range] | ngspice OMP at that count; best OMP (threads) | Ratio vs OMP same count (paired); vs best OMP | Ratio vs serial (paired) | 3x vs OMP? | Answers; bitwise 1 against N |",
           "|---|---|---|---|---|---|---|"]
    for name, record in cases.items():
        present = [k for k in counts if str(k) in record["core"]]
        best = min(present, key=lambda k: core_s(record, k))
        best_omp = min(present, key=lambda k: omp_s(record, k))
        spread = record["core"][str(best)]["build_run_s"]
        core = core_s(record, best)
        same = omp_s(record, best) / core
        against_best = omp_s(record, best_omp) / core
        agree = all(record["agreement"][str(k)].get("agree") for k in present)
        bitwise = all(record["bitwise_across_workers"][str(k)] for k in present)
        out.append(
            f"| `{name}` | {best}; {ms(core)} [{ms(spread['min'])}, {ms(spread['max'])}] | "
            f"{ms(omp_s(record, best))}; {ms(omp_s(record, best_omp))} ({best_omp}) | {same:.2f} ({paired(record, best, 'omp'):.2f}); {against_best:.2f} | "
            f"{serial_s(record) / core:.2f} ({paired(record, best, 'serial'):.2f}) | {'yes' if against_best >= 3 else 'no'} | "
            f"{'agree' if agree else 'DIFFER'} at every count; {'yes' if bitwise else 'NO'} |")
    return "\n".join(out)


def ratio_by_count(cases, counts):
    out = ["| Case | " + " | ".join(f"{k}" for k in counts) + " |", "|---|" + "---|" * len(counts)]
    for name, record in cases.items():
        cells = []
        for k in counts:
            if str(k) in record["core"]:
                cells.append(f"{omp_s(record, k) / core_s(record, k):.2f}; {serial_s(record) / core_s(record, k):.2f}")
            else:
                cells.append("n/a")
        out.append(f"| `{name}` | " + " | ".join(cells) + " |")
    return "\n".join(out)


def scaling_table(cases, counts):
    out = ["| Case | " + " | ".join(f"{k}: core; evaluate; OMP" for k in counts[1:]) + " |",
           "|---|" + "---|" * (len(counts) - 1)]
    for name, record in cases.items():
        cells = []
        base_core, base_eval, base_omp = core_s(record, counts[0]), evaluate_ns(record, counts[0]), omp_s(record, counts[0])
        for k in counts[1:]:
            if str(k) not in record["core"]:
                cells.append("n/a")
                continue
            evaluate = evaluate_ns(record, k)
            eval_cell = f"{base_eval / evaluate:.1f}" if evaluate and base_eval else "-"
            cells.append(f"{base_core / core_s(record, k):.2f}; {eval_cell}; {base_omp / omp_s(record, k):.2f}")
        out.append(f"| `{name}` | " + " | ".join(cells) + " |")
    return "\n".join(out)


def region_table(cases, k):
    names = ["evaluate", "assemble", "factor", "solve", "symbolic", "converge", "step_control", "commit_snapshot", "output"]
    out = [f"| Case | probe run ms at {k}w | " + " | ".join(names) + " |", "|---|---|" + "---|" * len(names)]
    for name, record in cases.items():
        probe = record["probe"].get(str(k))
        if not probe:
            continue
        cells = [ms(probe["regions"].get(n, [0, 0, 0])[2] * 1e-9) for n in names]
        out.append(f"| `{name}` | {ms(probe['run_s'])} | " + " | ".join(cells) + " |")
    return "\n".join(out)


def batch_table(cases, k):
    """The evaluate region's calls (one per device batch, each a fork and
    join of the pool), instances per call, and the time a call takes at one
    worker and at k: what limits evaluation's scaling."""
    out = [f"| Case | Evaluate calls | Instances a call | us a call at 1w | at {k}w | Evaluate share of the 1w run |",
           "|---|---|---|---|---|---|"]
    for name, record in cases.items():
        one = record["probe"]["1"]["regions"].get("evaluate", [0, 0, 0])
        many = record["probe"].get(str(k), {}).get("regions", {}).get("evaluate", [0, 0, 0])
        if not one[0]:
            continue
        share = one[2] * 1e-9 / record["probe"]["1"]["run_s"]
        out.append(f"| `{name}` | {one[0]:,} | {one[1] / one[0]:.0f} | {one[2] / one[0] / 1e3:.1f} | "
                   f"{many[2] / max(many[0], 1) / 1e3:.1f} | {share:.2f} |")
    return "\n".join(out)


def estimate_table(cases, k):
    """FIDELITY.md's 16-core estimates (ratios against single-threaded
    ngspice) beside the measurement, and the estimates moved onto the owner's
    comparator: divided by the speedup ngspice's OpenMP build measured here
    at k threads, which assumes the estimate's ratio carries over as the plan
    assumed the 2-vCPU host's did."""
    out = [f"| Case | Estimate vs serial: core fixes; + W11 | Measured today at {k}w: core ms; vs serial; vs OMP {k}t | OMP {k}t speedup here | Estimate vs OMP {k}t: core fixes; + W11 | Evaluate {k}w over 1w: measured; W1 assumed |",
           "|---|---|---|---|---|---|"]
    for name, record in cases.items():
        _, _, _, est_ratio, est_vera = ESTIMATES[name]
        if str(k) not in record["core"]:
            continue
        core = core_s(record, k)
        speedup = serial_s(record) / omp_s(record, k)
        e1, ek = evaluate_ns(record, 1), evaluate_ns(record, k)
        transistors = record["size"].get("transistors", 0) if isinstance(record["size"], dict) else 0
        assumed = "14" if transistors >= 1000 else "10"
        evaluate = f"{e1 / ek:.1f}" if e1 and ek else "-"
        rebased, rebased_vera = est_ratio / speedup, est_vera / speedup
        mark = lambda value: f"**{value:.1f}**" if value < 3 else f"{value:.1f}"
        out.append(f"| `{name}` | {est_ratio:g}; {est_vera:g} | {ms(core)}; {serial_s(record) / core:.2f}; {omp_s(record, k) / core:.2f} | "
                   f"{speedup:.2f} | {mark(rebased)}; {mark(rebased_vera)} | {evaluate}; {assumed} |")
    return "\n".join(out)


def omp_table(cases, counts):
    out = ["| Case | serial | " + " | ".join(f"OMP {k}t" for k in counts) + " | OMP answers vs serial |", "|---|---|" + "---|" * (len(counts) + 1)]
    for name, record in cases.items():
        cells = [f"{serial_s(record) / omp_s(record, k):.2f}" if str(k) in record["ngspice_omp"] else "n/a" for k in counts]
        worst = max((v.get("max_volts", 0.0) or 0.0) for v in record["omp_against_serial"].values()) if record["omp_against_serial"] else 0.0
        out.append(f"| `{name}` | {ms(serial_s(record))} ms | " + " | ".join(cells) + f" | {worst:.1e} V |")
    return "\n".join(out)


def pool_table(run):
    path = os.path.join(run, "pool.tsv")
    if not os.path.exists(path):
        return "(no pool.tsv)"
    with open(path) as handle:
        rows = [line.split("\t") for line in handle.read().splitlines() if line.strip()]
    head, body = rows[0], rows[1:]
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    out += ["| " + " | ".join(row) + " |" for row in body]
    return "\n".join(out)


def plan_choice(record, k, field):
    for line in record["core"][str(k)].get("plan", []):
        words = line.split()
        if words and words[0] == field:
            return words[1]
    return "?"


def two_runs_table(first, second, counts):
    """Two runs side by side by their ratios, since two containers of one
    CPU model ran at different speeds (serial ngspice's time shows by how
    much): per case, the core's best count and its ratios there, and the
    plan's lane width and thread count at the top count."""
    out = ["| Case | Serial ngspice ms: first; second | Best count: first; second | Ratio vs serial at best: first; second | vs OMP same count | vs best OMP | Lane width; threads in the plan: first / second |",
           "|---|---|---|---|---|---|---|"]
    for name, a in first.items():
        b = second.get(name)
        if not b:
            continue
        cells = {"serial": [], "best": [], "ratio_serial": [], "ratio_omp": [], "ratio_best": []}
        for record in (a, b):
            present = [k for k in counts if str(k) in record["core"]]
            k = min(present, key=lambda c: core_s(record, c))
            core = core_s(record, k)
            cells["serial"].append(ms(serial_s(record)))
            cells["best"].append(f"{k}w")
            cells["ratio_serial"].append(f"{serial_s(record) / core:.2f}")
            cells["ratio_omp"].append(f"{omp_s(record, k) / core:.2f}")
            cells["ratio_best"].append(f"{min(omp_s(record, c) for c in present) / core:.2f}")
        top = max(k for k in counts if str(k) in a["core"] and str(k) in b["core"])
        choice = (f"{plan_choice(a, top, 'lane_width')}; {plan_choice(a, top, 'threads')} / "
                  f"{plan_choice(b, top, 'lane_width')}; {plan_choice(b, top, 'threads')}")
        out.append(f"| `{name}` | " + " | ".join("; ".join(cells[key]) for key in cells) + f" | {choice} |")
    return "\n".join(out)


def main():
    run = sys.argv[1]
    cases = load(run)
    if not cases:
        raise SystemExit(f"no cases under {run}/cases")
    counts = sorted({int(k) for record in cases.values() for k in record["counts"]})
    top = 16 if 16 in counts else counts[-1]
    print("## Times, ms (medians)\n")
    print(times_table(cases, counts))
    print("\n## Ratios at the best core count\n")
    print(ratio_table(cases, counts))
    print("\n## Ratio by core count: vs ngspice OMP at the same count; vs ngspice serial\n")
    print(ratio_by_count(cases, counts))
    print("\n## Scaling against 1 worker / 1 thread\n")
    print(scaling_table(cases, counts))
    print("\n## ngspice with OpenMP: serial / OMP at k threads\n")
    print(omp_table(cases, counts))
    print(f"\n## Regions at {top} workers (probe build, one run), ms\n")
    print(region_table(cases, top))
    print("\n## Regions at 1 worker (probe build, one run), ms\n")
    print(region_table(cases, 1))
    print(f"\n## Evaluation batches\n")
    print(batch_table(cases, top))
    print(f"\n## FIDELITY.md section 2 against the measurement\n")
    print(estimate_table(cases, top))
    print("\n## Pool\n")
    print(pool_table(run))
    if len(sys.argv) > 2:
        second = load(sys.argv[2])
        print(f"\n## Two runs: {os.path.basename(run)}; {os.path.basename(sys.argv[2])}\n")
        print(two_runs_table(cases, second, counts))
    return 0


if __name__ == "__main__":
    sys.exit(main())
