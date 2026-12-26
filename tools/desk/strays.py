"""strays.py <session>...: the numbers of our own programs that run outside these sessions, one a line, each behind the script that starts it again.
`timed.sh all` halts them beside the jobs of the queue.
strays.py repin <cores, as 0-3,8-15>: moves ours onto these cores, the scripts too, or the next run they start has all cores again; a timed run is bound
to its own and stays (cores.sh).
What is ours: it works in a folder of the project, or it, a parent of it or the head of its session was started by a session of Claude's in this project,
wherever it works. The environment says so (CLAUDE_CODE_SESSION_ID) and is inherited by a detached run; each project keeps its own sessions. The desktop,
claude itself and other projects, their sessions too, are never named, nor is what stands above the caller."""
import os, sys
PROGRAMS = {"zig", "maker", "vs-driver", "circuit-spice", "circuit-core", "ngspice", "bench", "hotpath", "suites"}
SCRIPTS = {"bash", "sh", "zsh", "timeout", "env", "time", "make"}
FOLDERS = ("/spice-work/", "/SPICE_Research/", "/tmp/spice-tree/", "/tmp/claude-1000/-home-omare-Documents-Projects-Ongoing-SPICE-Research/")
SESSIONS = os.path.expanduser("~/.claude/projects/-home-omare-Documents-Projects-Ongoing-SPICE-Research/")
# The clock's own, and watches that take no time.
SPARED = ("calm.py", "watch.py", "timed", "who.py", "strays.py")
known = {}


def look(p):
    """Name, state, parent and session of `p`, or None where it is gone."""
    try: text = open(f"/proc/{p}/stat").read()
    except OSError: return None
    rest = text[text.rindex(")") + 2:].split()
    return text[text.index("(") + 1:text.rindex(")")], rest[0], rest[1], rest[3]


def marked(p):
    """Whether a session of this project started `p`."""
    try: words = open(f"/proc/{p}/environ", "rb").read().split(b"\0")
    except OSError: return False
    for word in words:
        if word.startswith(b"CLAUDE_CODE_SESSION_ID="):
            name = word.split(b"=", 1)[1].decode()
            if name not in known: known[name] = bool(name) and os.path.exists(SESSIONS + name + ".jsonl")
            return known[name]
    return False


def above(p):
    """The parents of `p`, the nearest first."""
    for _ in range(40):
        seen = look(p)
        if not seen or seen[2] in ("0", "1"): return
        p = seen[2]
        yield p


def ours(p, session):
    try:
        if any(f in os.readlink(f"/proc/{p}/cwd") + "/" for f in FOLDERS): return True
    except OSError: return False
    return marked(p) or marked(session) or any(marked(q) for q in above(p))


def spared(p):
    try: return any(k in open(f"/proc/{p}/cmdline").read() for k in SPARED)
    except OSError: return True


mine = {str(os.getpid()), *above(str(os.getpid()))}
table = {p: seen for p in filter(str.isdigit, os.listdir("/proc")) if (seen := look(p)) and p not in mine and "claude" not in seen[0]}
runs = [p for p, (name, _, _, session) in table.items() if (name in PROGRAMS or name.startswith("python")) and not (name.startswith("python") and spared(p)) and ours(p, session)]
# The scripts above a run, as far as they are of its own session: they would start the next.
scripts = {p: [q for q in above(p) if q in table and table[q][0] in SCRIPTS and table[q][3] == table[p][3] and not spared(q)] for p in runs}

if sys.argv[1:2] == ["repin"]:
    spread = lambda text: {n for part in text.split(",") for n in range(int(part.split("-")[0]), int(part.split("-")[-1]) + 1)}
    free, whole = spread(sys.argv[2]), set(range(32))
    groups = [set(range(k, k + 4)) | set(range(k + 16, k + 20)) for k in (0, 4)]
    # Whatever its name is; of the scripts those that a session started, for one between two runs has no program that would show it, and a shell of the
    # desktop may stand in our folders.
    for p in [q for q, (name, _, _, session) in table.items() if name != "node" and (marked(q) or marked(session) if name in SCRIPTS else ours(q, session))]:
        try:
            # On every core, or on what an earlier call left it; what a timed run bound to its cores stays there.
            if os.sched_getaffinity(int(p)) in (whole, whole - groups[0], whole - groups[1], whole - groups[0] - groups[1]):
                for thread in os.listdir(f"/proc/{p}/task"): os.sched_setaffinity(int(thread), free)
        except OSError: pass
else:
    named = dict.fromkeys(q for r in runs if table[r][3] not in sys.argv[1:] for q in (*reversed(scripts[r]), r))
    for p in named:
        if table[p][1] != "T": print(p)
