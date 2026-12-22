#!/usr/bin/env python3
"""The evaluation of one circuit on a card, by the formula of docs/research/CAMPAIGN.md: launches first, work second.

H100 rows of docs/research/08-gpu.md and prices.json: a launch that is waited for 7.5 us, one queued behind another 2.1 us, the
BSIM4-sized kernel 27 us up to 4,096 devices, 29.6 at 16,384, 49 at 65,536, 150 at 262,144. Data stay on the card. Three ways:
  all      one launch evaluates every device of every lane
  masked   the same launch; the devices that replay do nothing: the same time
  packed   a launch that tests all, one that packs the list (scan), one that evaluates it: two more queued launches, their work
           at the card's copy rate (100 bytes a device, 3 TB/s)
Host: 16 cores, 80.5 ns a device in blocks of eight, 2 barriers of 0.92 us, 10 ns a device tested.
Counts: rounds and evaluations left by r5t-R1, from logs/window_big.txt (W = 8) and logs/big_counts*.txt (W = 1).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import price  # noqa: E402

p = price.Prices()
LAUNCH, QUEUED = p.card["launch"], 2.1
kernel = lambda n: price.kernel(p.card["kernel"], n)
CASES = {"tran_chain_10k": (10000, 589, 16902, 85, 672, 20192), "sram_10k": (10216, 341, 2421994, 58, 453, 3302044), "ring_10k": (10044, 268, 1300481, 40, 310, 1659647)}

print(f"{'case':16s}{'W':>3s}{'devices a launch':>17s} | card, ms a run: all, packed | 16 cores, ms: all, r5t-R1 | least devices a launch for packing to pay")
for case, (devices, r1, e1, r8, s8, e8) in CASES.items():
    for width, rounds, asked, left in ((1, r1, r1 * devices, e1), (8, r8, s8 * devices, e8)):
        a = asked / rounds
        extra = lambda n: 2 * QUEUED + n * 100 / 3e6
        everything = rounds * (LAUNCH + kernel(a)) / 1e3
        packed = rounds * (LAUNCH + kernel(left / rounds) + extra(a)) / 1e3
        cores = (asked * p.evaluation / 16 + rounds * 2 * .92) / 1e3
        replay = ((left * p.evaluation + asked * .01) / 16 + rounds * 2 * .92) / 1e3
        share = left / asked
        n = next((n for n in range(1000, 10 ** 6, 1000) if kernel(n) > kernel(n * share) + extra(n)), None)
        print(f"{case:16s}{width:3d}{a:17.0f} | {everything:9.2f} {packed:9.2f} | {cores:9.2f} {replay:9.2f} | {n} at {share:.1%} awake")
