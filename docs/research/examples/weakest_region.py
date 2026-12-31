"""Which stage to work on next: a large share that is far from its ceiling.

Shows the bench's score, share * (1 - ceiling / measured), and why the ceiling
must come from outside the program: priced against our own calibrated rate the
BSIM4 evaluation reads "at its ceiling"; priced against ngspice's C model or a
straight-line prototype it is the weakest region by far.
Topic: docs/research/12-planner-scheduler-and-tests.md
Source: bench/bottleneck/report.zig; docs/BENCH.md section 14 (regions of
tran_prelayout_bsim4_single, ms); ngspice 668 ns and the 76 ns kernel from
research/vs-ngspice and PLAN 1A.
Run: python3 -I weakest_region.py
"""

REGIONS = {"evaluate": 744.9, "assemble": 53.2, "converge": 20.6, "step_control": 7.7, "factor": 6.1}
WALL = 851.0
EVALUATIONS = 831_000


def weakest(ceilings, floor=0.1):
    """The region holding at least a tenth of the wall with the most time
    above its ceiling, and its reading."""
    best, score = None, -1.0
    for name, milliseconds in REGIONS.items():
        share = milliseconds / WALL
        above = max(0.0, 1 - ceilings.get(name, 0.0) / milliseconds)
        if share >= floor and share * above > score:
            best, score = name, share * above
    distance = REGIONS[best] / ceilings[best] if best in ceilings else None
    reading = "no ceiling: measure it" if distance is None else (
        "at its ceiling: change the algorithm" if distance <= 1.5 else "far from its ceiling: fix the code")
    return best, score, reading


def ceiling(ns):
    return {"evaluate": ns * EVALUATIONS / 1e6}


def main():
    ours = weakest(ceiling(909))   # our own machine file's rate
    theirs = weakest(ceiling(668))  # ngspice's C BSIM4, stamps included
    kernel = weakest(ceiling(76))   # the straight-line prototype, 8 wide
    assert ours[0] == theirs[0] == kernel[0] == "evaluate"
    assert ours[2].startswith("at its ceiling")
    assert theirs[2].startswith("at its ceiling")  # within 1.5x: still not alarming
    assert kernel[2].startswith("far")
    assert kernel[1] > 0.7 > theirs[1] > ours[1]
    # Without any ceiling the bench can only ask for a measurement.
    assert weakest({})[2].startswith("no ceiling")
    for label, result in (("our rate", ours), ("ngspice", theirs), ("prototype", kernel)):
        print(f"{label:9s} score {result[1]:.2f}  {result[2]}")


main()
