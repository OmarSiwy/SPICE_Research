"""orders.py <folder of start.py's shuffles> <name> <seed>...   does a circuit's operating point depend on the order of its elements. For each way the points of all orders are laid
over each other by the nodes' names: the most any node differs between two orders, how many do by over 1 mV, and which stand outside the supply's range by over 50 mV."""
import os, sys
import numpy as np
folder, name = sys.argv[1:3]
for way in ("today", "start"):
    points = []
    for seed in sys.argv[3:]:
        at = os.path.join(folder, f"{name}.{seed}"); order = [l.split()[1] for l in open(os.path.join(at, "whole.txt")) if l.startswith("node ")]
        points.append(dict(zip(order, np.fromfile(os.path.join(at, way, "point.bin")))))
    nodes = sorted(points[0]); table = np.array([[p[n] for n in nodes] for p in points]); middle = np.median(table, axis=0)
    print(f"{name} {way}: between orders at most {np.ptp(table, axis=0).max():.3g} V")
    for seed, row in zip(sys.argv[3:], table):
        far = np.abs(row - middle); out = [f"{nodes[i]} {row[i]:.3f}" for i in np.flatnonzero((row < -.05) | (row > 1.25))]
        print(f"  order {seed}: {int((far > 1e-3).sum())} nodes over 1 mV from the middle one, most {far.max():.3g} V at {nodes[int(far.argmax())]}; outside the supply: {', '.join(out[:6]) or 'none'}")
