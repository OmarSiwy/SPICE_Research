"""Phases of a balance, the least of several runs: python3 -I ticks.py <runs> <threads> <deck> <program>..."""
import re, subprocess, sys
runs, threads, deck, programs = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
least = [{} for _ in programs]
order = []
for _ in range(runs):
    for which, program in enumerate(programs):
        text = subprocess.run([program, deck, "out=/dev/null", "format=raw", "threads=" + threads], capture_output=True, text=True).stderr
        got = re.findall(r"TICK (.{24})\s+(\d+) calls\s+([\d.]+) Minstr\s+([\d.]+) ms", text)
        rows = {name.strip(): (float(i), float(ms)) for name, _, i, ms in got}
        rows["whole"] = tuple(sum(row[k] for row in rows.values()) for k in (0, 1))
        for name, row in rows.items():
            if name not in order: order.append(name)
            had = least[which].get(name, (1e99, 1e99))
            least[which][name] = (min(had[0], row[0]), min(had[1], row[1]))
print(f"{deck.split('/')[-1]} threads {threads}, the least of {runs}")
for name in order:
    print(f"{name:20}" + "".join("%11.1f Mi %9.2f ms" % side[name] if name in side else " " * 26 for side in least))
