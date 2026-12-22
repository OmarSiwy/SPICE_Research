"""When does a card repay one launch? Measured rows, the planner's arithmetic, and what a batch must be.

Shows   break-even by interpolating measured rows; the lane rule max(single, W F price);
        rent-or-buy for the card's factor; and the size a launch needs once the host
        evaluates in 76 ns on 16 cores, with and without copies over the bus.
Topic   ../08-gpu.md, ../verdicts/08a-gpu-runtime-and-evaluation.md (WIN, CORE-45)
Source  sources/r4/gpu2/REPORT.md section 3, sources/r4/gpu/REPORT.md T6 and T8,
        sources/espice/16-gpu-parity.md, sources/lead/PLAN.md step 1
Run     python3 -I card_batch_break_even.py
"""
import numpy as np

# ESpice's BSIM4 on an A100: instances, card us a call, one host core us (900 ns a transistor then)
SIZES = np.array([1, 64, 1024, 16384])
CARD = np.array([106, 123, 125, 357.0])
HOST = np.array([0.91, 55.8, 901, 14496.0])


def cross(card, host, sizes):
    """Smallest size where the host's line passes the card's, linear between measured sizes."""
    for a in range(len(sizes) - 1):
        d0, d1 = host[a] - card[a], host[a + 1] - card[a + 1]
        if d0 < 0 <= d1:
            return sizes[a] + (sizes[a + 1] - sizes[a]) * -d0 / (d1 - d0)
    return None


old = cross(CARD, HOST, SIZES)
new = cross(CARD, SIZES * 0.076, SIZES)
print(f"ESpice's kernel: {old:.0f} instances against 900 ns on one core, {new:.0f} against 76 ns")
assert 130 < old < 150 and 1500 < new < 2000

# A stand-in of BSIM4's size with data on the card, and with pinned copies both ways (us)
N = np.array([1, 1024, 4096, 16384, 65536, 262144, 1048576])
KERNEL = {"A100": [34.94, 38.42, 38.5, 67.64, 141.7, 471.9, 1806], "H100": [23.9, 27.05, 26.95, 29.59, 49.4, 150, 531.2]}
TRIP = {"A100": [53.19, 61.38, 95.17, 213.9, 665.5, 2505, 9905], "H100": [33.98, 51.17, 61.43, 105.4, 291.7, 1081, 4184]}
CORES, GAIN = 16, 0.8
host16 = N * 0.076 / (CORES * GAIN) + 0.9                      # 76 ns, 80% of 16 cores, one barrier
for card in KERNEL:
    k, t = (cross(np.array(x[card]), host16, N) for x in (KERNEL, TRIP))
    print(f"{card}: against 16 cores, resident data repays from {k:.0f} instances a launch, "
          + (f"copied data from {t:.0f}" if t else "copied data never"))
    print("   gain at 65,536 resident: %.1fx" % (host16[4] / KERNEL[card][4]))
k100 = cross(np.array(KERNEL["A100"]), host16, N)
assert 5000 < k100 < 12000 and cross(np.array(TRIP["A100"]), host16, N) is None

# One circuit of 1,000 transistors, W steps a launch, P passes of the window for 2 iterations a step
for W in (1, 8, 16, 64):
    n = 1000 * W
    for card in KERNEL:
        gain = np.interp(n, N, host16) / np.interp(n, N, KERNEL[card])
        print(f"1,000 transistors, window {W:2d}, {card}: one pass {gain:4.2f}x 16 cores; "
              f"pays while the window needs under {gain:4.2f}x the evaluations")

# The lane rule on the stand-in's SRAM replica: F pairs, one call, price a pair-lane
F, single, price = 47_230_597, 0.1621, 11.3e-12
for W, measured in ((256, 0.1973), (1024, 0.575), (4096, 2.192)):
    rule = max(single, W * F * price)
    print(f"lanes {W}: rule {rule:.3f} s, measured {measured} s")
    assert 0.65 < rule / measured < 1.5

# Rent or buy: age x (host - card) >= M x table build
age = 3.3 * 480 / (29 - 15.1)
print(f"the card's factor is bought after {age:.0f} refactors of one pivot sequence")
assert round(age) == 114
print("PASS")
