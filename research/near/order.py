"""order.py <folder> <deck>...   is what `samples.py` calls the first order one. Eight samples, each at 1/100, 1/50, 1/10, 1/3 and all of its mismatch: the deviation from the
nominal run over the share, held against that of 1/100, root mean square over all nodes and points, as a part of the sample's own deviation. A miss of the second order
falls with the share; what stays at 1/50 is noise of the time grid, magnified."""
import os, re, sys
import numpy as np
from samples import onto, run
from vary import vary
SHARES = (0.01, 0.02, 0.1, 1 / 3, 1.0)
if __name__ == "__main__":
    folder = sys.argv[1]; os.makedirs(folder, exist_ok=True)
    print(f"{'deck':20} apart from the slope at 1/100, at a share of: " + " ".join(f"{s:7.3g}" for s in SHARES[1:]))
    for deck in sys.argv[2:]:
        text = open(deck).read(); name = os.path.basename(deck)[:-4]; _, grid, base = run(folder, name + ".n", text, True); sums = np.zeros(len(SHARES)); own = 0.0
        for k in range(8):
            slopes = [(onto(grid, run(folder, f"{name}.{k}.o", vary(text, w=0.02, vth=0.005, seed=100 + k, scale=s), True)) - base) / s for s in SHARES]
            own += (slopes[-1] ** 2).sum(); sums += [((s - slopes[0]) ** 2).sum() for s in slopes]
        print(f"{name:20} {'':46} " + " ".join(f"{x:7.1%}" for x in np.sqrt(sums[1:] / own)), flush=True)
