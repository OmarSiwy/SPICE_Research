"""alone.py <command>: run it, then say how much processor time everybody else used meanwhile, and who (timed.sh calls this)."""
import os, resource, subprocess, sys, threading, time
TICK = os.sysconf("SC_CLK_TCK")
def busy():
    f = [int(x) for x in open("/proc/stat").readline().split()[1:]]
    return (f[0] + f[1] + f[2] + f[5] + f[6]) / TICK
def table():
    t = {}
    for p in os.listdir("/proc"):
        if p.isdigit():
            try:
                s = open(f"/proc/{p}/stat").read(); r = s[s.rindex(")") + 2:].split()
                t[int(p)] = (int(r[1]), (int(r[11]) + int(r[12])) / TICK, open(f"/proc/{p}/cmdline").read().replace("\0", " ").strip()[:110], os.readlink(f"/proc/{p}/cwd"))
            except (OSError, ValueError): pass
    return t
def ours(p, t, me):
    while p in t and p > 1:
        if p == me: return True
        p = t[p][0]
    return False
used, last, stop = {}, table(), threading.Event()
def watch():
    global last
    while not stop.wait(2):
        now = table()
        for p, (_, cpu, line, cwd) in now.items():
            if not ours(p, now, os.getpid()):
                d = cpu - (last[p][1] if p in last else 0)
                if d > 0.05: used[(line[:80], cwd)] = used.get((line[:80], cwd), 0) + d
        last = now
threading.Thread(target=watch, daemon=True).start()
a, t = busy(), time.time()
code = subprocess.call(sys.argv[1:])
stop.set(); u = resource.getrusage(resource.RUSAGE_CHILDREN); wall = time.time() - t
other = max(0.0, busy() - a - u.ru_utime - u.ru_stime) / max(wall, 1e-9)
line = f"{'ALONE' if other < 0.2 else 'DISTURBED'}: others used {100 * other:.0f}% of a core over {wall:.0f} s"
who = "; ".join(f"{s:.0f} s {n} in {c}" for (n, c), s in sorted(used.items(), key=lambda q: -q[1])[:4] if s >= 1) if other >= 0.2 else ""
print(line + (f" | {who}" if who else ""), file=sys.stderr, flush=True)
with open("/home/claude/work/build/alone.log", "a") as f: f.write(f"{time.strftime('%H:%M:%S')} {line} | {' '.join(sys.argv[1:])[:140]}{' | BY ' + who if who else ''}\n")
sys.exit(code if code >= 0 else 128 - code)
