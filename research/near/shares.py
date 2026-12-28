"""shares.py <program> <deck>...   where a run's instructions go on one core, by class of function, and what of the matrix is the held factor's making.

`perf record` on user instructions, one core; functions into classes by their names in the program of 230f9ee8."""
import os, re, subprocess, sys, tempfile
PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
CLASSES = (("evaluate", r"bsim|Kernel\(|^mos|made\.|math\.|exp|log|limit"), ("replay", r"replay\.|replayed|budget|Pass\.look"),
    ("factor", r"replayPlanes|sparse_lu\.pivot|sparse_lu\.tile|sparse_lu\.front|dense"), ("held made", r"held\.(nodes|branches|tree|root|structure|factor|slices\.lay)|passive|sort\.pdq"),
    ("solve", r"held\.(gcr|slices|sweeps|crew)|solveWith|torn|gmres"), ("order", r"symbolic|minimum_degree|nested|matching|pattern|ordering"),
    ("assemble", r"pull\.|grouping|gather|contributions|charge_flux|stamp|reduction|assembly|pool\.Pool\.run"), ("read, write", r"frontend|parse|token|deck|runs\.|output|format|print|spice\."))
def main():
    program = sys.argv[1]
    print(f"{'deck':28} {'M':>7} " + " ".join(f"{n:>11}" for n, _ in CLASSES) + f" {'other':>7}   largest of the others")
    for deck in sys.argv[2:]:
        with tempfile.TemporaryDirectory(dir=os.environ.get("TMPDIR")) as t:
            data, out = os.path.join(t, "p"), os.path.join(t, "o")
            count = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", program, deck, "threads=1", "out=" + out], capture_output=True, text=True)
            total = next(float(l.split(",")[0]) for l in count.stderr.split("\n") if "instructions" in l)
            subprocess.run([PERF, "record", "-e", "instructions:u", "-c", str(max(20011, int(total / 8000) | 1)), "-o", data, program, deck, "threads=1", "out=" + out], capture_output=True)
            text = subprocess.run([PERF, "report", "-i", data, "--stdio", "--no-children", "-g", "none"], capture_output=True, text=True).stdout
        sums, rest = {}, []
        for line in text.split("\n"):
            found = re.match(r"\s+([\d.]+)%\s+\S+\s+\S+\s+\[.\]\s+(.*)", line)
            if not found: continue
            name = next((n for n, rule in CLASSES if re.search(rule, found[2])), "other"); sums[name] = sums.get(name, 0) + float(found[1])
            if name == "other": rest.append(found[2].strip()[:34] + " " + found[1])
        print(f"{os.path.basename(deck)[:-4]:28} {total / 1e6:7.0f} " + " ".join(f"{sums.get(n, 0):11.1f}" for n, _ in CLASSES) + f" {sums.get('other', 0):7.1f}   " + ", ".join(rest[:3]), flush=True)
if __name__ == "__main__": main()
