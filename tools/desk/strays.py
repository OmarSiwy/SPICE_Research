"""strays.py <session>...: the numbers of our own programs that run outside these sessions, one a line. `timed.sh all` halts them beside
the jobs of the queue; what is no build and no simulation of ours (shells, claude, the desktop, other projects) is never named."""
import os, sys
names, ours = {"zig", "maker", "vs-driver", "circuit-spice", "ngspice", "bench", "hotpath", "suites"}, ("/spice-work/", "/SPICE_Research/", "/dev/shm/espice-try/", "/tmp/claude-1000/")
for p in filter(str.isdigit, os.listdir("/proc")):
    try:
        text = open(f"/proc/{p}/stat").read(); name = text[text.index("(") + 1:text.rindex(")")]; session = text[text.rindex(")") + 2:].split()[3]
        if name in names and session not in sys.argv[1:] and any(o in os.readlink(f"/proc/{p}/cwd") + "/" for o in ours): print(p)
    except OSError: pass
