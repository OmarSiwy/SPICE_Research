"""Two programs of ours in turns with ngspice, bare, on a quiet core: small runs of milliseconds.

    python3 -B pair.py <turns> <a> <b> <deck folder> <name>...      least, lower quartile and median in us; pages; b over a in the median; whether the answers are the same bytes"""
import os, shutil, statistics, sys, tempfile
sys.argv, asked = sys.argv[:1], sys.argv[1:]
import race  # noqa: E402
from race import final

turns, a, b, decks, names = int(asked[0]), asked[1], asked[2], asked[3], asked[4:]
known = race.record()
with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="small.") as folder:
    env, took, ways = {"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"}, {}, []
    for who, program in (("a", a), ("b", b)):
        os.mkdir(f"{folder}/{who}"); shutil.copy(program, f"{folder}/{who}/circuit-spice")
    for name in names:
        shutil.copy(f"{decks}/{name}.cir", folder)
        ways += [(name, who, [f"{folder}/{who}/circuit-spice", f"{name}.cir", f"out={who}.{name}.raw", "format=raw", "threads=1"]) for who in "ab"]
        if name in known:
            open(f"{folder}/{name}.n.cir", "w").write(final.deck_of(final.deck_path(name), final.SETTINGS[known[name][2]][1]))
            ways.append((name, "ngspice", [final.NG, "-b", "-r", f"n.{name}.raw", f"{name}.n.cir"]))
    for turn in range(turns):
        os.sched_setaffinity(0, {race.quiet_core()})
        for name, who, words in ways if turn % 2 else ways[::-1]:
            took.setdefault((name, who), []).append(race.once(words, folder, env))
        os.sched_setaffinity(0, range(os.cpu_count()))
    for name in names:
        row = [name.ljust(26)]
        middle = {}
        for who in ("a", "b", "ngspice"):
            if (name, who) in took:
                t = sorted(r[0] for r in took[name, who]); middle[who] = statistics.median(t); low = t[len(t) // 4]
                row.append(f"{who} {t[0]:6.0f} {low:6.0f} {middle[who]:6.0f} ({took[name, who][-1][1]}p, exit {took[name, who][-1][2]})"); middle[who + "q"] = low; middle[who + "l"] = t[0]
        same = open(f"{folder}/a.{name}.raw", "rb").read() == open(f"{folder}/b.{name}.raw", "rb").read()
        row.append(f"b/a {middle['bl'] / middle['al']:.3f} {middle['bq'] / middle['aq']:.3f} {middle['b'] / middle['a']:.3f}")
        if "ngspice" in middle:
            row.append("times ngspice " + " ".join(f"{who} {middle['ngspicel'] / middle[who + 'l']:.2f} {middle['ngspiceq'] / middle[who + 'q']:.2f} {middle['ngspice'] / middle[who]:.2f}" for who in "ab"))
        print(" | ".join(row), "| same" if same else "| OTHER BYTES", flush=True)
