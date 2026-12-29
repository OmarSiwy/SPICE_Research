"""short.py: what indices of two bytes save in the held solve, from how far apart the indices of a step lie (logs/reach.txt)."""
import re, sys
sys.argv = sys.argv[:2]; sys.path.insert(0, __file__.rsplit("/", 1)[0])
steps = {}
for l in open(sys.argv[1]):
    w = l.split()
    d = {w[i]: int(w[i + 1]) for i in range(2 + (w[1] == "side"), len(w) - 1, 2)}
    if w[1] == "matrix": steps["matrix"] = (d["steps"] * 16, d["steps"], d["far"], d["covers"])
    elif d["rows"] > 1e5: steps[("held " if d["rows"] < 150000 else "own ") + w[2]] = (d["places"], d["steps"], d["far"], d["covers"])
for name, (places, s, far, covers) in steps.items():
    now = places * 8; cut = places * covers / s * 6 + covers * 4; mixed = places * ((s - far) / s * 6 + far / s * 8) + s * 4
    print(f"{name:10s} {places:8d} places, {far/s:4.0%} of the steps reach over 65,536; MB {now/1e6:5.2f}, such steps cut in two {cut/1e6:5.2f} ({cut/now:.2f}), such steps left at four bytes behind a branch {mixed/1e6:5.2f} ({mixed/now:.2f})")
