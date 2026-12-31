"""A run's first block of memory in so many small pages (0: a huge one, as it is), in turns on a core that is quiet: times and pages by circuit, and the mean over them.

    python3 -B first_block.py <turns> <program> <deck folder> <pages,pages,...> <name>...

The program is a trial build: `Memory.cut` of src/session/run/memory.zig reads the pages of its first block from the word SMALL of the surroundings, and `cover` leaves a block under 2 MB alone. Out (docs/DECISIONS.md KM9)."""
import os, shutil, statistics as st, sys, tempfile
sys.argv, asked = sys.argv[:1], sys.argv[1:]
import race
turns, program, decks, sizes, names = int(asked[0]), asked[1], asked[2], asked[3].split(","), asked[4:]
took={}
with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="small.") as f:
    shutil.copy(program, f+"/circuit-spice")
    for n in names: shutil.copy(f"{decks}/{n}.cir", f)
    for turn in range(turns):
        os.sched_setaffinity(0,{race.quiet_core()})
        for n in names:
            order = sizes if turn%2 else sizes[::-1]
            for s in order:
                env={"HOME":f,"XDG_DATA_HOME":f,"PATH":"/usr/bin","SMALL":s}
                took.setdefault((n,s),[]).append(race.once([f+"/circuit-spice",n+".cir","out=o.raw","format=raw","threads=1"],f,env))
        os.sched_setaffinity(0,range(os.cpu_count()))
def q(n,s,k):
    t=sorted(r[0] for r in took[n,s]); return (t[0],t[len(t)//4],st.median(t))[k]
print("name".ljust(26),*(f"{s:>22}" for s in sizes))
for n in names: print(n.ljust(26),*(f"{q(n,s,0):7.0f} {q(n,s,1):6.0f} {took[n,s][-1][1]:5d}p " for s in sizes))
for k,w in enumerate(("least","quarter","median")):
    print(w, "us beside huge, sum over circuits / count:", *(f"{s}: {st.mean(q(n,s,k)-q(n,sizes[0],k) for n in names):+.0f} (ratio {st.geometric_mean(q(n,s,k)/q(n,sizes[0],k) for n in names):.3f})" for s in sizes[1:]))
