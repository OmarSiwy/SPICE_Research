"""who.py <cores, as 4-7> <session>: until it is ended, looks twice a second which processes run on these cores and their twins that are
not the session's, and then prints the three seen most. timed.sh runs it beside a clock, on other cores, so that a void run says by whom."""
import collections, os, signal, sys, time
low, high = map(int, sys.argv[1].split("-")); cores = {c + twin for c in range(low, high + 1) for twin in ((0, 16) if high < 16 else (0,))}
seen, looks, open_ = collections.Counter(), 0, [True]
signal.signal(signal.SIGTERM, lambda *_: open_.clear())
os.sched_setaffinity(0, set(range(32)) - cores or set(range(32)))
while open_:
    looks += 1
    for p in filter(str.isdigit, os.listdir("/proc")):
        try:
            text = open(f"/proc/{p}/stat").read(); name = text[text.index("(") + 1:text.rindex(")")]; field = text[text.rindex(")") + 2:].split()
            if field[0] == "R" and int(field[36]) in cores and field[3] != sys.argv[2] and int(p) != os.getpid():
                seen[name, os.readlink(f"/proc/{p}/cwd")[-60:]] += 1
        except OSError: pass
    time.sleep(0.5)
print("; ".join(f"{name} in {where}: {100 * n // looks}%" for (name, where), n in seen.most_common(3)))
