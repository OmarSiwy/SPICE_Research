"""ours.py <before|after>   our own run of layout_rw on one core beside ngspice's lone one, as final.py times it: 195.5 s on a quiet machine (28 December, 03:21), so its time says what others' work costs tonight."""
import json
import sys
import time

sys.dont_write_bytecode = True
WORK = "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work"
sys.path.insert(0, WORK + "/cc-final/research/final")
import final  # noqa: E402

found = final.once("layout_rw", "t1", WORK + "/final/night-alone/ours")[0]
found["when"] = sys.argv[1] + time.strftime(" %d %H:%M:%S")
open(WORK + "/final/night-alone/ours.jsonl", "a").write(json.dumps(found) + "\n")
print({k: found.get(k) for k in ("when", "seconds", "spent", "others")})
