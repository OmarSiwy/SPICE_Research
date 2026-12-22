#!/usr/bin/env python3
"""The time loop of a window solved at once, priced on a card from counts (couple-*.txt) and measured rows (docs/research/08-gpu.md).

    python3 price.py

Each round: gather, limit, evaluate, reduce, assemble, right side, bounds, regrid, then one word to the host. Each
application: blocks through time, two products with the time chain, two passes of Gram-Schmidt, then one word to the host.
Nothing else is read back. Set-up, the operating point and the waveform's way home are left out and listed below.
"""
ROWS = {  # launches and evaluation: run 1 (kernel/run1.txt), launch and wait included; step and copy: r4 gpu T3, T5
    "H100": dict(launch=3.33, wait=6.9, step=0.106, copy=2.96e6, own=[(1, 24.5), (4096, 26.5), (16384, 26.8), (65536, 45.9), (163840, 91.0), (327680, 163.4), (655360, 309.6), (1048576, 483.2)], espice=(90, 0.0150)),
    "A100": dict(launch=3.95, wait=5.9, step=0.141, copy=1.66e6, own=[(1, 27.2), (4096, 29.5), (16384, 32.8), (65536, 73.6), (163840, 149.5), (327680, 276.0), (655360, 525.7), (1048576, 822.3)], espice=(106, 0.0206)),
}
# case: devices, unknowns, entries of the pattern, allowed ms (50x over ngspice: CAMPAIGN.md)
SIZE = {'tran_chain_10k': (10000, 5000, 35007, '80 (over its 16 threads)'), 'logic_10k': (10444, 5222, 45484, '315 (over its one thread)'), 'sram_10k': (10216, 3444, 40748, 'not recorded')}  # the program's own


def between(table, n):
    for (a, x), (b, y) in zip(table, table[1:]):
        if n <= b:
            return x + (y - x) * (n - a) / (b - a)
    return table[-1][1] * n / table[-1][0]


def price(card, case, width, rounds, evals_per_device, applied, chain):
    r, (devices, n, entries, _) = ROWS[card], SIZE[case]
    lanes = evals_per_device / rounds
    launch = r["launch"]
    espice = rounds * (r["espice"][0] + r["espice"][1] * devices * lanes)
    own = rounds * between(r["own"], devices * lanes)
    around = rounds * (9 * launch + r["wait"] + (40 * devices * 8 * 3 + 2 * entries * 8 * 2) * lanes / r["copy"])
    per, vector = applied / rounds, n * lanes * 8
    chains = applied * 2 * chain * lanes * r["step"]                    # through time: blocks, then the products
    memory = applied * ((2 * entries * 12 + 3 * n * 8) * lanes + 4 * (per / 2 + 1) * vector) / r["copy"]
    launches = applied * (7 * launch + r["wait"])
    return dict(espice=espice, own=own, around=around, launches=launches, chains=chains, memory=memory)


if __name__ == "__main__":
    import os, re
    here = os.path.dirname(os.path.abspath(__file__))
    seen = {}
    for name in sorted(f for f in os.listdir(here) if re.match(r"couple-\d+\.txt", f)):
        for line in open(os.path.join(here, name)):
            w = line.split()
            if len(w) > 10 and w[0] in SIZE and w[1].isdigit() and w[2] in ("block:1e-3!!", "net:1e-3!!"):
                seen[w[0], int(w[1]), w[2]] = (int(w[5]), float(w[6]), int(w[7]))
    print("ms; evaluation by the straight-line kernel as measured in run 1; ESpice's kernel beside it")
    for (case, width, variant), (rounds, evals, applied) in sorted(seen.items()):
        for card in ROWS:
            p = {k: v / 1e3 for k, v in price(card, case, width, rounds, evals, applied, 2).items()}
            rest = p["around"] + p["launches"] + p["chains"] + p["memory"]
            print(f"{case:15} W {width:3} {variant:13} {card}: evaluation {p['own']:5.1f} (ESpice's {p['espice']:6.1f}); around it {p['around']:5.1f}; applications: launches {p['launches']:6.1f}, chains {p['chains']:4.1f}, memory {p['memory']:4.1f}; ALL {rest + p['own']:6.1f}; allowed {SIZE[case][3]}")
