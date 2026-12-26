"""theirs.py: programs at work that `timed.sh all` will not halt, ours or not, by processor time over two seconds: neither a job of the queue nor named by
strays.py. Prints each over a fifth of a core, and ends with 1 where there is one."""
import contextlib, io, os, sys, time
sys.path.insert(0, "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/build")
with contextlib.redirect_stdout(io.StringIO()): import strays  # it prints its list
BUSY = set(os.listdir(os.path.dirname(strays.__file__) + "/busy"))
def look():
    seen = {}
    for p in filter(str.isdigit, os.listdir("/proc")):
        try:
            text = open(f"/proc/{p}/stat").read(); a = text[text.rindex(")") + 2:].split()
            seen[p] = (int(a[11]) + int(a[12]), text[text.index("(") + 1:text.rindex(")")])
        except (OSError, ValueError): pass
    return seen
a = look(); time.sleep(2); b = look(); bad = 0; tick = os.sysconf("SC_CLK_TCK")
for p, (t, name) in b.items():
    share = (t - a.get(p, (t,))[0]) / tick / 2
    if share < 0.2: continue
    try: word = open(f"/proc/{p}/cmdline").read().replace("\0", " ")
    except OSError: continue  # gone since
    if not word: continue  # the kernel's own, or ending
    try: where = os.readlink(f"/proc/{p}/cwd")
    except OSError: where = "?"  # another account's
    seen = strays.look(p)
    if not seen or "claude" in name or seen[1] == "T" or seen[3] in BUSY or p in strays.named: continue
    print(f"not halted: {name} ({p}) {share:.0%} of a core in {where}: {word[:90]}"); bad = 1
sys.exit(int(bad))
