#!/usr/bin/env python3
"""The time loop of a window solved at once, priced on a card from counts (couple-*.txt) and measured rows (docs/research/08-gpu.md).

    python3 price.py

Each round: gather, limit, evaluate, reduce, assemble, right side, bounds, regrid, then one word to the host. Each
application: blocks through time, two products with the time chain, two passes of Gram-Schmidt, then one word to the host.
Nothing else is read back. Set-up, the operating point and the waveform's way home are left out and listed below.
"""
ROWS = {  # measured: r4 gpu T1, T3, T5, T8; r4 gpu2 sections 3 and 5; calibration (sum2 on 2^18 elements: 2.8 to 4 us a queued launch)
    "H100": dict(queued=2.13, wait=7.44, kernel=1.5, step=0.106, copy=2.96e6, eval_standin=[(1, 23.9), (4096, 26.95), (16384, 29.59), (65536, 49.4), (262144, 150), (1048576, 531.2)], eval_real=(90, 0.0150)),
    "A100": dict(queued=2.57, wait=7.10, kernel=1.5, step=0.141, copy=1.66e6, eval_standin=[(1, 34.94), (4096, 38.5), (16384, 67.64), (65536, 141.7), (262144, 471.9), (1048576, 1806)], eval_real=(106, 0.0206)),
}
# case: devices, unknowns, entries of the pattern, allowed ms (50x over ngspice: CAMPAIGN.md)
SIZE = {'tran_chain_10k': (10000, 5000, 35007, '80 (over its 16 threads)'), 'logic_10k': (10444, 5222, 45484, '315 (over its one thread)'), 'sram_10k': (10216, 3444, 40748, 'not recorded')}  # the program's own


def standin(table, n):
    for (a, x), (b, y) in zip(table, table[1:]):
        if n <= b:
            return x + (y - x) * (n - a) / (b - a)
    return table[-1][1] * n / table[-1][0]


def price(card, case, width, rounds, evals_per_device, applied, chain):
    r, (devices, n, entries, _) = ROWS[card], SIZE[case]
    lanes = evals_per_device / rounds
    launch = r["queued"] + r["kernel"]
    real = rounds * (r["eval_real"][0] + r["eval_real"][1] * devices * lanes)
    ideal = rounds * standin(r["eval_standin"], devices * lanes)
    around = rounds * (9 * launch + r["wait"] + (40 * devices * 8 * 3 + 2 * entries * 8 * 2) * lanes / r["copy"])
    per, vector = applied / rounds, n * lanes * 8
    chains = applied * 2 * chain * lanes * r["step"]                    # through time: blocks, then the products
    memory = applied * ((2 * entries * 12 + 3 * n * 8) * lanes + 4 * (per / 2 + 1) * vector) / r["copy"]
    launches = applied * (7 * launch + r["wait"])
    return dict(real=real, ideal=ideal, around=around, launches=launches, chains=chains, memory=memory)


if __name__ == "__main__":
    import os, re
    here = os.path.dirname(os.path.abspath(__file__))
    seen = {}
    for name in sorted(f for f in os.listdir(here) if re.match(r"couple-\d+\.txt", f)):
        for line in open(os.path.join(here, name)):
            w = line.split()
            if len(w) > 10 and w[0] in SIZE and w[1].isdigit() and w[2] in ("block:1e-3!!", "net:1e-3!!"):
                seen[w[0], int(w[1]), w[2]] = (int(w[5]), float(w[6]), int(w[7]))
    print("ms; `real` is ESpice's BSIM4 kernel, `stand-in` round 4's straight-line one")
    for (case, width, variant), (rounds, evals, applied) in sorted(seen.items()):
        for card in ROWS:
            p = {k: v / 1e3 for k, v in price(card, case, width, rounds, evals, applied, 2).items()}
            rest = p["around"] + p["launches"] + p["chains"] + p["memory"]
            print(f"{case:15} W {width:3} {variant:13} {card}: evaluation {p['real']:6.1f} real, {p['ideal']:5.1f} stand-in; around it {p['around']:5.1f}; applications: launches {p['launches']:5.1f}, chains {p['chains']:5.1f}, memory {p['memory']:4.1f}; ALL {rest + p['real']:6.1f} real, {rest + p['ideal']:6.1f} stand-in; allowed {SIZE[case][3]}")
