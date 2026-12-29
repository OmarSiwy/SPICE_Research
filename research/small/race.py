"""What a small run costs from outside: the wall of whole processes, started bare (posix_spawn, no shell, no taskset), in turns, on one core that is quiet now.

    python3 -B race.py <out.tsv> <turns> [name]...     names of the coverage table; none: all whose ngspice took under `SMALL` seconds in final.jsonl

Rows a circuit: ours whole, `check` (read and built, nothing run), ngspice at the one-core setting that was fastest; beside them the bare starts:
an empty program, ours with a name it does not know (it ends in `main`), ngspice with one resistor and `.op`. The least and the median of the turns, in us, and the pages touched.
EMPTY names the empty program: `int main(){return 0;}` by `zig cc -O2 -static -target x86_64-linux-musl`.
"""
import json, lzma, os, statistics, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.argv, asked = sys.argv[:1], sys.argv[1:]
sys.path.insert(0, HERE + "/../final")
import final  # noqa: E402
SMALL = 0.05
OURS, NG = os.environ.get("OURS", final.W + "/bin/main-230f9ee8/circuit-spice"), final.NG


def record():
    """Every circuit's one-core medians in the final run: ours, ngspice's fastest right setting and its name."""
    import statistics as s
    took = {}
    for line in lzma.open(HERE + "/../final/final.jsonl.xz", "rt"):
        r = json.loads(line)
        if r["row"].startswith("all ") and r.get("seconds") and not r.get("over") and final.quiet(r) and not r.get("wrong"):
            took.setdefault(r["row"][4:], {}).setdefault(r["way"], []).append(r["seconds"])
    found = {}
    for name, ways in took.items():
        rivals = {w: s.median(t) for w, t in ways.items() if w in ("n1", "n1b", "s1")}
        if "t1" in ways and rivals:
            best = min(rivals, key=rivals.get)
            found[name] = (s.median(ways["t1"]), rivals[best], best)
    return found


def quiet_core():
    """The allowed core whose two threads did least in the last fifth of a second."""
    def busy():
        return {int(l.split()[0][3:]): sum(map(int, l.split()[1:4])) + sum(map(int, l.split()[6:8])) for l in open("/proc/stat") if l[:3] == "cpu" and l[3].isdigit()}
    a = busy(); time.sleep(0.2); b = busy()
    return min((c for c in os.sched_getaffinity(0) if c < 16), key=lambda c: b[c] - a[c] + b[c + 16] - a[c + 16])


def once(words, where, env):
    null = os.open("/dev/null", os.O_RDWR)
    os.chdir(where)
    began = time.perf_counter_ns()
    pid = os.posix_spawn(words[0], words, env, file_actions=[(os.POSIX_SPAWN_DUP2, null, 0), (os.POSIX_SPAWN_DUP2, null, 1), (os.POSIX_SPAWN_DUP2, null, 2)])
    _, status, used = os.wait4(pid, 0)
    took = time.perf_counter_ns() - began
    os.close(null)
    return took / 1000, used.ru_minflt, os.waitstatus_to_exitcode(status)


def main():
    out, turns, names = open(asked[0], "w"), int(asked[1]), asked[2:]
    known = record()
    names = names or sorted((n for n in known if known[n][1] < SMALL), key=lambda n: known[n][1])
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="small.") as folder:
        import shutil
        ours, empty = shutil.copy(OURS, folder + "/circuit-spice"), folder + "/unknown"
        os.symlink("circuit-spice", empty)
        env = {"HOME": folder + "/data", "XDG_DATA_HOME": folder + "/data", "PATH": "/usr/bin"}; os.mkdir(folder + "/data")
        open(folder + "/one.cir", "w").write("one resistor\nv1 a 0 1\nr1 a 0 1k\n.op\n.save v(a)\n.end\n")
        ways = {("start", "nothing"): ([os.environ["EMPTY"]], folder), ("start", "ours"): ([empty], folder),
                ("start", "ours_one"): ([ours, folder + "/one.cir", "out=o.raw", "format=raw", "threads=1"], folder), ("start", "ngspice_one"): ([NG, "-b", "-r", "n.raw", folder + "/one.cir"], folder)}
        for name in names:
            here = f"{folder}/{name}"; os.mkdir(here)
            deck, way = final.deck_path(name), known[name][2]
            open(here + "/o.cir", "w").write(final.deck_of(deck)); open(here + "/n.cir", "w").write(final.deck_of(deck, final.SETTINGS[way][1]))
            start = "".join(f"osdi {p}\n" for p in final.compiled(deck))
            if start:
                open(here + "/.spiceinit", "w").write(start)
            ways[name, "ours"] = ([ours, "o.cir", "out=o.raw", "format=raw", "threads=1"], here)
            ways[name, "check"] = ([ours, "check", "o.cir"], here)
            ways[name, "ngspice"] = ([NG, "-b", "-r", "n.raw", "n.cir"], here)
        took = {}
        for turn in range(turns):
            os.sched_setaffinity(0, {quiet_core()})
            for way in ways:
                took.setdefault(way, []).append(once(*ways[way], env))
            os.sched_setaffinity(0, range(os.cpu_count()))
        for (name, way), runs in took.items():
            walls = [r[0] for r in runs]
            print(name, way, f"{min(walls):.0f}", f"{statistics.median(walls):.0f}", runs[-1][1], runs[-1][2], *([f"{known[name][0] * 1e6:.0f}", f"{known[name][1] * 1e6:.0f}", known[name][2]] if name in known else []), sep="\t", file=out)


if __name__ == "__main__":
    main()
