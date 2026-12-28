"""What the huge page of a small run costs: the same command with huge pages as the kernel has them, and with none for this process (`prctl(PR_SET_THP_DISABLE)`, which a child inherits). In turns, bare, on a quiet core.

    python3 -B huge.py <turns> <deck>...      least, lower quartile and median of each side in us, and the pages touched"""
import ctypes, os, statistics, sys, tempfile
sys.argv, asked = sys.argv[:1], sys.argv[1:]
import race  # noqa: E402

libc = ctypes.CDLL(None)
with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="small.") as folder:
    env, took = {"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"}, {}
    for turn in range(int(asked[0])):
        os.sched_setaffinity(0, {race.quiet_core()})
        for deck in asked[1:]:
            for off in (0, 1) if turn % 2 else (1, 0):
                assert libc.prctl(41, off, 0, 0, 0) == 0
                took.setdefault((deck, off), []).append(race.once([os.environ.get("OURS", race.OURS), deck, "out=o.raw", "format=raw", "threads=1"], folder, env))
        os.sched_setaffinity(0, range(os.cpu_count()))
    for (deck, off), runs in took.items():
        t = sorted(r[0] for r in runs)
        print(f"{os.path.basename(deck):28s} {'none' if off else 'huge':5s} least {t[0]:7.0f} quarter {t[len(t) // 4]:7.0f} median {statistics.median(t):7.0f} pages {runs[-1][1]} exit {runs[-1][2]}")
