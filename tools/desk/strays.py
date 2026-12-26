"""strays.py <session>...: the numbers of our own programs that run outside these sessions, one a line. `timed.sh all` halts them beside
the jobs of the queue; what is no build and no simulation of ours (shells, claude, the desktop, other projects) is never named."""
import os, sys
names, ours = {"zig", "maker", "vs-driver", "circuit-spice", "ngspice", "bench", "hotpath", "suites"}, ("/spice-work/", "/SPICE_Research/", "/dev/shm/espice-try/", "/tmp/claude-1000/")
for p in filter(str.isdigit, os.listdir("/proc")):
    try:
        text = open(f"/proc/{p}/stat").read(); name = text[text.index("(") + 1:text.rindex(")")]; state, _, _, session = text[text.rindex(")") + 2:].split()[:4]
        at = os.readlink(f"/proc/{p}/cwd") + "/"
        # And a script of ours, for it would start the next run while the clock goes; not the clock's own and not the watch.
        if state != "T" and session not in sys.argv[1:] and (name in names and any(o in at for o in ours) or name.startswith("python") and any(o in at for o in ours) and not any(k in open(f"/proc/{p}/cmdline").read() for k in ("calm.py", "watch.py", "timed", "who.py"))): print(p)
    except OSError: pass
