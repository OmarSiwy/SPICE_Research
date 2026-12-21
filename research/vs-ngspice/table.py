#!/usr/bin/env python3
"""The report's tables from `logs/<case>.json` (written by `compare.py`).

Usage: python3 -I table.py [case...]      # every case in logs/ by default

Prints, as Markdown: the headline (ngspice's analysis time against the core's
build plus run, medians of the runs with their range), the counts each ratio
rests on, the cost of one BSIM4 evaluation on each side, and the extra rows
(the continuation ladder pinned, the development path, ngspice through OSDI).
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ORDER = ["op_chain_100", "op_chain_1k", "op_chain_10k", "tran_chain_100", "tran_chain_1k", "tran_chain_10k",
         "tran_post_200", "tran_post_2k", "dc_sweep_64", "dc_sweep_1024", "ac_cs_1001", "ac_amp_100", "op_mesh_1k"]


def ms(spread):
    return f"{spread['median'] * 1e3:,.1f} ({spread['min'] * 1e3:,.1f}-{spread['max'] * 1e3:,.1f})" if spread['median'] >= 0.01 \
        else f"{spread['median'] * 1e3:.2f} ({spread['min'] * 1e3:.2f}-{spread['max'] * 1e3:.2f})"


def ratio(record, key):
    return record["ngspice"]["analysis_s"]["median"] / record[key]["build_run_s"]["median"]


def size(record):
    s = record["size"]
    text = f"{s['transistors']:,} M"
    if s["resistors"]:
        text += f", {s['resistors']:,} R"
    return text + f"; {record['core_1']['unknowns']:,} unknowns"


def answers(record):
    agreement = record["agreement"]["core_1"]
    kind = record["analysis"][0]
    if kind == "op":
        return f"{agreement['max_volts']:.1e} V over {agreement['nodes']:,} nodes"
    if kind == "ac":
        return f"{agreement['max_relative']:.1e} rel. over {agreement['frequencies']:,} f"
    grid = "same grid" if agreement["same_grid"] else "interpolated"
    return f"{agreement['max_volts']:.1e} V, {grid}"


def counts(record):
    ng, core = record["ngspice"], record["core_1"]
    kind = record["analysis"][0]
    if kind == "tran":
        points = f"{int(ng['accepted'])}/{core['points']}"
        rejected = f"{int(ng['rejected'])}/{core['steps']['rejected']}"
        iterations = f"{int(ng['transient_iterations'])}/{core['steps']['iterations']}"
        same = int(ng["accepted"]) == core["points"] and int(ng["rejected"]) == core["steps"]["rejected"] \
            and int(ng["transient_iterations"]) == core["steps"]["iterations"]
        return f"points {points}, rejected {rejected}, iterations {iterations}: {'same' if same else 'differ'}"
    if kind == "op":
        rung = core["continuation"][0].split()[0] if core["continuation"] else "?"
        pinned = record.get("core_1_continuation")
        extra = f"; ladder pinned {pinned['iterations'][0]} ({pinned['continuation'][0].split()[0]})" if pinned else ""
        return f"iterations {int(ng['iterations'])} ({ng['ladder']}) / {core['iterations'][0]} (wave order, {rung}){extra}: differ"
    if kind == "dc":
        return f"iterations {int(ng['iterations'])} (warm, all points) / at most {core['iterations'][0]} a lane (cold): differ"
    return f"OP iterations {int(ng['iterations'])} / AC none: n/a"


def headline(records):
    print("| Case | Size | ngspice, ms | core 1 worker, ms | core 2 workers, ms | ngspice / core (1w, 2w) | Answers | Counts (ngspice / core) |")
    print("|---|---|---|---|---|---|---|---|")
    for r in records:
        print(f"| `{r['case']}` | {size(r)} | {ms(r['ngspice']['analysis_s'])} | {ms(r['core_1']['build_run_s'])} | "
              f"{ms(r['core_2']['build_run_s'])} | {ratio(r, 'core_1'):.2f}, {ratio(r, 'core_2'):.2f} | {answers(r)} | {counts(r)} |")


def evaluations(records):
    print("| Case | Evaluations per transistor (ngspice / core) | ns per evaluation (ngspice C BSIM4 with its stamps / core VerA BSIM4, evaluate region) | Core's evaluate share of its run |")
    print("|---|---|---|---|")
    for r in records:
        transistors = r["size"]["transistors"]
        modes = r["ngspice_bsim4"]
        ng_instances = sum(m["instances"] for m in modes.values())
        ng_seconds = sum(m["seconds"] for m in modes.values())
        regions = r["profile"]["regions"]
        evaluate = regions.get("evaluate", [0, 0, 0])
        total = sum(v[2] for v in regions.values())
        print(f"| `{r['case']}` | {ng_instances / transistors:,.0f} / {evaluate[1] / transistors:,.0f} | "
              f"{1e9 * ng_seconds / max(ng_instances, 1):,.0f} / {evaluate[2] / max(evaluate[1], 1):,.0f} | "
              f"{100 * evaluate[2] / max(total, 1):.0f}% |")


def extras(records):
    print("| Case | Row | Time, ms | Against ngspice | Counts |")
    print("|---|---|---|---|---|")
    for r in records:
        for key, label in (("core_1_continuation", "core, ladder pinned (ngspice's algorithm), 1 worker"),
                           ("core_1_development", "core, development path (model library), 1 worker")):
            if key in r:
                print(f"| `{r['case']}` | {label} | {ms(r[key]['build_run_s'])} | {ratio(r, key):.2f} | "
                      f"iterations {r[key]['iterations'][0]} |")
        if "ngspice_osdi" in r:
            o = r["ngspice_osdi"]
            state = "aborted: " + "; ".join(m for m in o["messages"] if "Timestep" in m) if o["aborted"] else "completed"
            agreement = r["agreement"].get("ngspice_osdi", {})
            print(f"| `{r['case']}` | ngspice through OSDI (the same .va) | {ms(o['analysis_s'])} | "
                  f"{r['ngspice']['analysis_s']['median'] / o['analysis_s']['median']:.3f} | iterations {int(o['iterations'])}, "
                  f"{state}; {agreement} |")


def main():
    names = sys.argv[1:] or [n for n in ORDER if os.path.exists(os.path.join(HERE, "logs", n + ".json"))]
    records = [json.load(open(os.path.join(HERE, "logs", n + ".json"))) for n in names]
    headline(records)
    print()
    evaluations(records)
    print()
    extras(records)
    print()
    for r in records:
        print(f"- `{r['case']}`: load {' '.join(r['load_before'])} before, {' '.join(r['load_after'])} after; "
              f"{r['runs']} runs; ngspice parse {ms(r['ngspice']['parse_s'])} ms, core parse {ms(r['core_1']['parse_s'])} ms, "
              f"core build {ms(r['core_1']['build_s'])} ms; process walls ngspice {ms(r['ngspice']['process_wall_s'])}, "
              f"core {ms(r['core_1']['process_wall_s'])} ms; bitwise 1 = 2 workers: {r['bitwise_one_two_workers']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
