#!/usr/bin/env python3
"""The accuracy that batch `combined` disputes: its circuits, its rule (`testbed.accuracy` as main has it, and `own` false as in
combined.py's NGSPICE_RULE), the relaxation as it was judged there and as it is meant.

    dispute.py [case ...]       PROGRAM: the testbed with the fix; OLD: one without caa4318 (left out if not set)
"""
import json, os, subprocess, sys
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import testbed  # noqa: E402
DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
PROGRAM, OLD = os.environ.get("PROGRAM", os.path.join(DATA, "build", "testbed")), os.environ.get("OLD")
CASES = ("opamp_loop opamp_open chain_analog sleeper latch crossing snap crowd ring_100 logic_100 sram_100 sampler_100 mesh_100 logic_100_rc pulse_train "
         "tran_post_200_shuffled logic_1k logic_1k_t50 ring_10k logic_10k sram_10k tran_chain_10k tran_post_2k").split()
MEANT = ["settle=0.01", "still=0.001", "enough=1", "budget=1"]
ROWS = {"ci-relax, no options": (PROGRAM, ["ideas=ci-relax"]), "ci-relax, strict": (PROGRAM, ["ideas=ci-relax", *MEANT]), "strict, jump": (PROGRAM, ["ideas=ci-relax", *MEANT, "mode=1"]),
        "timed, fixed": (PROGRAM, ["ideas=ci-relax-timed"]), "packed, fixed": (PROGRAM, ["ideas=ci-relax-packed"])}
if OLD: ROWS["timed, without the fix"] = (OLD, ["ideas=ci-relax-timed"])


def run(program, case, *options):
    done = subprocess.run([program, "tran", case, f"data={DATA}", "added=1", *options], capture_output=True, text=True)
    return json.loads(done.stdout) if done.returncode == 0 and done.stdout else {"refused": (done.stderr.strip() or "ended")[-60:]}


if __name__ == "__main__":
    over = {k: [] for k in ROWS}
    for case in sys.argv[1:] or CASES:
        base = run(PROGRAM, case)
        print(f"{case}: ngspice {base['counts']['steps']} steps, {base['counts']['rejected']} rejected; its total error against the fine run {base['error_at_fine']['worst']:.3g}, {base['error_at_fine']['rms']:.3g} V")
        for name, (program, options) in ROWS.items():
            r = run(program, case, *options)
            if "refused" in r: print(f"    {name:24s} refused: {r['refused']}"); continue
            a = testbed.accuracy(base, r)
            if a["share"] > 1: over[name].append(case)
            print(f"    {name:24s} steps {r['counts']['steps']:4d} rej {r['counts']['rejected']:3d} | grid {a['grid']:5s} {a['share']:8.3f} of its limit{' OVER' if a['share'] > 1 else ''} | added worst {r['added']['worst']:.2g}, total {a['total']:.4f}", flush=True)
    for name, cases in over.items(): print(f"{name:24s} over on {len(cases)}: {' '.join(cases)}")
