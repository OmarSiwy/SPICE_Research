"""cost.py <circuit-spice> [calibration.zon] [deck]...: what a deck that names no thread count pays for its forecast (`advise.ask`), in millions of user instructions.

On one core, so that both ways run on one thread: `check` (read, one build), `threads=1` (read, two builds, the run) and nothing named (the same and `ask`). Instructions repeat to a
millionth at any load; cycles on a machine at work did not (a second `threads=1` was 0.83 to 1.12 of the first). A long transient is cut, for `ask` does not hang on its length.
With a calibration it lies in the data folder, as `circuit-core calibrate` leaves it. Decks: $DECKS, those of research/coverage and of research/final. Needs perf."""
import os, re, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path[:0] = [os.path.join(HERE, "../../final"), os.path.join(HERE, "../../audit")]
import final, ledger  # noqa: E402
A, C = final.A, final.C
LADDER = [(A + "ring_1k.cir", 1), (A + "logic_1k.cir", 1), (A + "sky_1k.cir", 1), (A + "drawn_1k.cir", 1), (C + "mesh_600.tran.cir", 1), (C + "digital_pll.tran.cir", 0.1), (A + "logic_10k.cir", 1), (A + "logic_10k_awake.cir", 1),
          (A + "sky_10k.cir", 1), (A + "drawn_10k.cir", 1), (C + "sram_10k.tran.cir", 0.3), (C + "smult20.tran.cir", 0.1), (C + "chip2.tran.cir", 0.1), (C + "layout_100k.tran.cir", 0.02),
          (C + "op_chain_10k.op.cir", 1), (C + "grid_1m.op.cir", 1), (C + "power_grid_ibm.op.cir", 1)]
program, own, wanted = os.path.abspath(sys.argv[1]), next((w for w in sys.argv[2:] if w.endswith(".zon")), None), [w for w in sys.argv[2:] if not w.endswith(".zon")]
perf, taskset = ledger.tool("perf"), ledger.tool("taskset")


def cut(text, part):
    if part == 1:
        return text
    m = re.search(r"(?m)^\.tran +(\S+) +(\S+)(.*)$", text); v = re.match(r"([\d.eE+-]+)([a-z]?)", m[2])
    end = float(v[1]) * {"f": 1e-15, "p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3}.get(v[2], 1.0)
    return text.replace(m[0], f".tran {m[1]} {end * part:.6g}{m[3]}")


def count(words, where):
    done = subprocess.run([taskset, "-c", os.environ.get("CORE", "9"), perf, "stat", "-x,", "-o", "stat", "-e", "instructions:u", program, *words], cwd=where, capture_output=True, text=True, errors="replace",
                          env={"HOME": where, "XDG_DATA_HOME": where, "PATH": "/usr/bin"})
    if done.returncode:
        sys.exit(f"{words}: exit {done.returncode}: {(done.stdout + done.stderr)[-300:]}")
    return float(re.search(r"(?m)^(\d+),,instructions", open(where + "/stat").read())[1]) / 1e6, done.stdout


print(f"{'deck':24}{'elements':>9}{'read, build':>13}{'one thread':>12}{'again':>9}{'ask':>9}{'of the run':>12}")
for path, part in LADDER:
    if not os.path.exists(path) or wanted and os.path.basename(path)[:-4] not in wanted:
        continue
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        if own:
            os.makedirs(folder + "/circuit-core"); shutil.copy(own, folder + "/circuit-core/calibration.zon")
        open(folder + "/deck.cir", "w").write(cut(final.deck_of(path), part)); run = ["deck.cir", "out=o", "format=raw"]
        read, said = count(["check", "deck.cir"], folder); (one, _), (again, _), (typed, _) = (count(run + more, folder) for more in (["threads=1"], ["threads=1"], []))
        print(f"{os.path.basename(path)[:23]:24}{re.search(r'(\d+) elements?', said)[1]:>9}{read:13.1f}{one:12.1f}{again / one:9.4f}{typed - one:9.1f}{100 * (typed - one) / one:11.1f}%", flush=True)
