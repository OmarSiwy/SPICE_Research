"""show.py <log> [deck]: per deck and count, the regions by their counts: alone, critical path, work, in millions; and what a deck would take on p cores by them."""
import collections, sys
runs = collections.OrderedDict(); key = None
for line in open(sys.argv[1]):
    if line.startswith("== "): key = tuple(line.split()[1:3]); runs.setdefault(key, []).append({}); continue
    if line.startswith("clock "):
        w = line.split(); d = dict(zip(w[2::2], w[3::2])); runs[key][-1][w[1]] = {k: int(v) for k, v in d.items() if v.isdigit()}
    elif key: runs[key][-1].setdefault("_", []).append(line.strip())
for key, all_ in runs.items():
    if len(sys.argv) > 2 and key[0] not in sys.argv[2:]: continue
    r = all_[0]
    print(f"== {key[0]} {key[1]}   " + "  ".join(r.get("_", []))[:260])
    total = [0, 0, 0]; wall = 0
    for name, d in r.items():
        if name == "_": continue
        if name == "whole": continue
        path = d["alone"] + d["critical"]; work = d["alone"] + d["work"]
        piece = "." in name
        if not piece: total = [total[0] + d["alone"], total[1] + path, total[2] + work]; wall += d["wall"]
        if work > 2e6: print(f"  {'    ' if piece else ''}{name:22s} calls {d['calls']:6d} items {d['items']:11d}  alone {d['alone']/1e6:10.1f}  path {path/1e6:10.1f}  work {work/1e6:10.1f}  at work {work/max(path,1):5.2f}  wall {d['wall']/3.5e6:9.1f} ms")
    print(f"  {'sum of regions':26s} alone {total[0]/1e6:10.1f}  path {total[1]/1e6:10.1f}  work {total[2]/1e6:10.1f}  at work {total[2]/max(total[1],1):5.2f}  wall {wall/3.5e6:9.1f} ms")
