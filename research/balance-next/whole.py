"""Whole runs in turns: python3 -I whole.py <runs> <deck> <threads,threads> <name=program[+SWITCH=1...]>...   wall, the first thread's and all instructions, peak MB; the least of each."""
import os, resource, subprocess, sys, time
PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
runs, deck, threads = int(sys.argv[1]), sys.argv[2], sys.argv[3].split(",")
sides = [(word.split("=", 1)[0], word.split("=", 1)[1].split("+")) for word in sys.argv[4:]]
best = {}
for _ in range(runs):
    for count in threads:
        for name, (program, *switches) in sides:
            read, write = os.pipe()
            pid = os.fork()
            began = time.perf_counter()
            if pid == 0:
                null = os.open("/dev/null", os.O_WRONLY)
                os.dup2(null, 1); os.dup2(null, 2)
                os.execve(program, [program, deck, "out=/dev/null", "format=raw", "threads=" + count], os.environ | dict(word.split("=") for word in switches))
            _, status, used = os.wait4(pid, 0)
            took = time.perf_counter() - began
            os.close(read); os.close(write)
            row = (took * 1e3, (used.ru_utime + used.ru_stime) * 1e3, used.ru_maxrss / 1024) if status == 0 else (float("nan"),) * 3
            had = best.get((name, count), (1e99,) * 3)
            best[name, count] = tuple(min(a, b) for a, b in zip(had, row))
print(f"{deck.split('/')[-1]}, the least of {runs} in turns: wall ms, processor ms, peak MB")
for name, _ in sides:
    print(f"{name:14}" + "".join(f"  {count:>2}: {best[name, count][0]:8.1f} {best[name, count][1]:9.1f} {best[name, count][2]:6.0f}" for count in threads))
