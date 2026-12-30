"""apart.py <rows of today's run> <rows of another>...: how far two runs of one circuit lie apart at the saved nodes, at today's points, by straight lines."""
import sys, os
import numpy as np
def rows(p): return np.array([[float(v) for v in l.split()[1:]] for l in open(p) if l.startswith("row")])
a = rows(sys.argv[1])
for p in sys.argv[2:]:
    b = rows(p); off = np.array([np.interp(a[:, 0], b[:, 0], b[:, k]) for k in range(1, a.shape[1])]).T - a[:, 1:]
    worst = np.abs(off).max(axis=0); k = int(worst.argmax())
    print(f"{os.path.basename(p):46s} points {len(a)} {len(b)} rms {1e6*np.sqrt((off**2).mean()):8.3f} uV  worst {1e6*worst[k]:9.2f} uV at node {k + 1}; nodes over 0.1 mV: {(worst > 1e-4).sum()}")
