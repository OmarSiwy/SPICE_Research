"""night.py <n1|n1b> <core>   ngspice 47's whole run of layout_rw, once, on one core: KLU as it comes (n1) or with bypass=1 (n1b). Nobody has ever seen it end; projected 3.6 hours.
The deck and the program are final.py's own (branch final-judge, 1fd90153). The second time, by night, with nothing of ours beside it; `others` says how many cores were at work besides: so the
processor's seconds count, and the wall's stand beside them. The answer stays here for its waveforms."""
import glob
import json
import os
import re
import resource
import shutil
import subprocess
import sys
import time

sys.dont_write_bytecode = True
WORK = "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work"
sys.path.insert(0, WORK + "/cc-dump/research/final")
import final  # noqa: E402

way, core = sys.argv[1:3]
here = f"{WORK}/final/night-alone/{way}"
os.makedirs(here, exist_ok=True)
open(here + "/deck.cir", "w").write(final.deck_of(final.ROWS["layout_rw_night"][1], final.SETTINGS[way][1]))
program = shutil.copy(final.NG, here + "/ngspice")
began = time.time()
busy = lambda: sum(sum(int(x) for x in l.split()[1:4]) for l in open("/proc/stat") if l.startswith("cpu "))
before = busy()
with open(here + "/said.txt", "w") as said:
    done = subprocess.run(["taskset", "-c", core, program, "-b", "-r", "n.raw", "deck.cir"], cwd=here, stdout=said, stderr=subprocess.STDOUT, env={"HOME": here, "PATH": "/usr/bin"})
used = resource.getrusage(resource.RUSAGE_CHILDREN)
others = ((busy() - before) / os.sysconf("SC_CLK_TCK") - used.ru_utime - used.ru_stime) / (time.time() - began)  # cores at work beside it
text = open(here + "/said.txt", errors="replace").read()
own = re.search(r"Total analysis time \(seconds\) = *([\d.eE+-]+)", text)
found = {"way": way, "exit": done.returncode, "wall": time.time() - began, "user": used.ru_utime, "system": used.ru_stime, "peak_gb": used.ru_maxrss / 1e6, "own": own and float(own[1]),
         "klu": "Using KLU" in text, "raw_bytes": sum(os.path.getsize(f) for f in glob.glob(here + "/n.raw")), "began": time.strftime("%d %H:%M:%S", time.localtime(began)), "core": core, "others": others}
open(f"{WORK}/final/night-alone/{way}.json", "w").write(json.dumps(found, indent=1) + "\n")
print(found)
