"""Where a batch runs, decided by price alone: the three rules of the planner.

Shows: (1) the host-ceiling gate, which refuses a card with no card number;
(2) an affine lane price max(floor, W * per-lane) and its crossover, with the
1.3 margin; (3) rent or buy, which moves a factor without knowing how long its
pivot order lives and never pays more than 1 + margin times the best choice plus one refactor.
Topic: docs/research/12-planner-scheduler-and-tests.md
Source: src/session/plan/place.zig, src/session/plan/cost.zig; ESpice 15-design-sweeps.md
section 5 (F = 2.54 s, m = 0.844 ms, c = 1.78 ms, measured on an RTX 4060).
Run: python3 -I place_by_price.py
"""
import math

MARGIN = 1.3


def ceiling_gate(cpu_total, stays_on_host):
    """The best any card could do is the time of what stays on the host."""
    return cpu_total / stays_on_host >= MARGIN


def crossover(floor, per_lane_card, per_lane_host, margin):
    """Lanes from which margin * (floor + R m) < R c; None when never."""
    slope = per_lane_host - margin * per_lane_card
    return margin * floor / slope if slope > 0 else None


def rent_or_buy(host, card, build, epoch):
    """Total time of an epoch of refactors when the move happens after the
    saving that was missed reaches margin * build."""
    missed = spent = 0.0
    bought = False
    for _ in range(epoch):
        if not bought and missed >= MARGIN * build:
            spent, bought = spent + build, True
        spent += card if bought else host
        missed += 0 if bought else host - card
    return spent


def main():
    # 1. 80% of the run stays on the host: no card can give 1.3x.
    assert not ceiling_gate(cpu_total=10.0, stays_on_host=8.0)
    assert ceiling_gate(cpu_total=10.0, stays_on_host=2.0)

    # 2. ESpice's own figures: about 2,700 lanes, 4,800 with the margin, and
    #    never with the old margin of 3.3.
    floor, card, host = 2.54, 0.844e-3, 1.78e-3
    assert abs(crossover(floor, card, host, 1.0) - 2700) < 30
    assert abs(crossover(floor, card, host, MARGIN) - 4840) < 50
    assert crossover(floor, card, host, 3.3) is None

    # 3. Whatever the epoch, rent-or-buy stays within 1 + margin of the best
    #    choice made with foresight, and one refactor.
    host, card, build = 11.5e-3, 1.4e-3, 0.2
    worst = 0.0
    for epoch in range(1, 2000):
        best = min(epoch * host, build + epoch * card)
        worst = max(worst, (rent_or_buy(host, card, build, epoch) - host) / best)
    assert worst <= 1 + MARGIN, worst
    after = math.ceil(MARGIN * build / (host - card))
    print(f"gate, crossover and rent-or-buy hold; buys after {after} refactors, worst case {worst:.2f}x the best")


main()
