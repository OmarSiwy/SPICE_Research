"""How much of a small run's time in the final measurement was the harness: the same run as `final.once` makes it (a fresh copy of the program, taskset, Python's subprocess), then without the copy, then bare.

    python3 -B harness.py <turns> [name]..."""
import os, statistics, subprocess, sys, tempfile, time
sys.argv, asked = sys.argv[:1], sys.argv[1:]
import race  # noqa: E402
from race import final

known, names = race.record(), asked[1:] or ["rc.tran", "bandgap.dc", "colpitts.tran"]
with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="small.") as folder:
    took = {}
    env = {"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"}
    for turn in range(int(asked[0])):
        core = race.quiet_core()
        for name in names:
            deck, way = final.deck_path(name), known[name][2]
            for who, program, words, options in (("ours", race.OURS, ["o.cir", "out=o.raw", "format=raw", "threads=1"], ""), ("ngspice", final.NG, ["-b", "-r", "n.raw", "n.cir"], final.SETTINGS[way][1])):
                here = f"{folder}/{name}.{who}"; os.makedirs(here, exist_ok=True)
                open(f"{here}/{who[0]}.cir", "w").write(final.deck_of(deck, options))
                path = f"{here}/{os.path.basename(program)}"
                for how in ("copied", "kept", "bare"):
                    if how == "copied" or not os.path.exists(path):
                        final.fresh(program, path)
                    if how == "bare":
                        os.sched_setaffinity(0, {core}); took.setdefault((name, who, how), []).append(race.once([path, *words], here, env)[0]); os.sched_setaffinity(0, range(os.cpu_count()))
                        continue
                    began = time.perf_counter()
                    subprocess.run(["taskset", "-c", str(core), path, *words], cwd=here, capture_output=True, text=True, errors="replace", env=env | {"PATH": "/run/current-system/sw/bin"})
                    took.setdefault((name, who, how), []).append((time.perf_counter() - began) * 1e6)
    for name in names:
        line = {(who, how): statistics.median(took[name, who, how]) for who in ("ours", "ngspice") for how in ("copied", "kept", "bare")}
        print(name, f"final.jsonl {known[name][0] * 1e6:.0f} {known[name][1] * 1e6:.0f} {known[name][1] / known[name][0]:.2f}", *(f"{how} {line['ours', how]:.0f} {line['ngspice', how]:.0f} {line['ngspice', how] / line['ours', how]:.2f}" for how in ("copied", "kept", "bare")), sep="\t")
