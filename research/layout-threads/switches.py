"""How often the threads of a run give up their core of themselves (they slept), and are put off it."""
import resource, subprocess, sys, re
for w in sys.argv[3].split(","):
    for name in sys.argv[2].split(","):
        a = resource.getrusage(resource.RUSAGE_CHILDREN)
        done = subprocess.run([f"{sys.argv[1]}/{name}/bin/vs-driver", sys.argv[4], f"{sys.argv[1]}/out/sw.txt", f"workers={w}", "repeats=1"], capture_output=True, text=True)
        b = resource.getrusage(resource.RUSAGE_CHILDREN); d = dict(re.findall(r"^phase (own|held) enter: directions (\d+)", done.stderr, re.M))
        print(f"{name} w{w}: slept {b.ru_nvcsw - a.ru_nvcsw}, put off {b.ru_nivcsw - a.ru_nivcsw}, processor {b.ru_utime - a.ru_utime:.0f} s; directions {d}", flush=True)
