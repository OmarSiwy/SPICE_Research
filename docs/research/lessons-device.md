# Lessons from the device and CPU sources

Each: the rule, what happened, how to avoid it. Ids point into [ideas.tsv](ideas.tsv).

1. **Bound what a change enables, not only what it removes.** ESpice closed branch-free models because all branch misses were 2.5% of cycles ([ESpice 12, Closed leads](sources/espice/12-math-and-contract.md#closed-leads)). Branches cost lanes, not misses: removing them gave over 10x (r5-eval-K1). Before closing, ask what the obstacle prevents.

2. **When a dependency holds most of the time, it is the project.** Evaluation was 62 to 92% of every run and filed as "VerA's limit, not a shortcut" ([fidelity audit, 1. The fidelity](sources/lead/FIDELITY.md#1-the-fidelity-table)). The gain came when the model compiler was changed.

3. **Date a discard with its prices.** Verdicts taken at 900 ns an evaluation and 20 µs a wake-up lived on after both fell tenfold (r5-run-R6, r5-S6, r5-run-R13, lay-tiles). Write the prices beside the verdict and reread when one moves.

4. **Check survivors against each other.** Replay makes the work of an iterate unpredictable, which voids the reason for closing work stealing. It needs `C` alone, which `G + αC` in the kernel destroys (r5-eval-GaC). The one check of pairs in round 5 also found that replay and lanes combine, against two reports ([r5 check, 7. Interactions](sources/r5/check/REPORT.md#7-interactions)).

5. **A threshold keeps its unit.** "One worker under 1,000 devices" was measured in devices awake: 29 (adm-awake).

6. **Constants multiply.** 8,192 outputs a chunk fitted 142 outputs and a sleeping pool. With 24 outputs it leaves 1,000 devices in 3 chunks (r5-run-R2). Derive such numbers from measured times.

7. **One size does not close an idea.** Whole cache lines gave 0% at 1,000 transistors and doubled the speed-up at 100 on one CPU; the plan recorded only the first (r5-run-R10). The 13 cases are quiet: 218x fewer evaluations there is 1.4x to 2x on logic.

8. **Tune on the machine you target.** A spinning pool was reverted because the test host's two CPUs share a core (r5-run-R9). An assertion costing up to 25% of a Zen 4 run did not show on Sapphire Rapids (r5-F1).

9. **Release builds evaluate assertion arguments in Zig.** `std.debug.assert(slice comparison)` runs in ReleaseFast. Guard with `std.debug.runtime_safety`.

10. **Pair timings and interleave.** A prefetch showed 1.35x unpaired and nothing paired; it was load ([r5 solver, 4. Prefetch](sources/r5/solver/REPORT.md#4-prefetch-m-prefetchc-logs_prefetchtxt)). PSP103's round-4 ratios were taken under load and did not reproduce ([r4 audit, 1. Rerun](sources/lead/round4-AUDIT.md#1-rerun)).

11. **An emulator must reproduce today before it predicts.** The phased loop's figures do not count because its model of the present was wrong by half (r5-run-R1). The line was set beforehand and honoured: keep doing that.

12. **A stand-in's cost can decide the result.** 740 ns a device hid the cost of a barrier (r5-S6).

13. **Best cases are not plans.** Sorted batches: 1.9 to 2.7x with a perfect sort of synthetic points, planned at 2.2x, built at 0.75 to 1.24x (r5-W11).

14. **Flop ratios are not time ratios.** Values-only was 0.37 by count and 0.56 to 0.62 by time (r3-P3). Code size misled the same way: 34% of the code, 90% of the time (r4-evalQ).

15. **Bits are the wrong key for a solver's output.** Exact bypass skipped at most 4.7%; at 1 µV it skips 71 to 99.5% (r3-P1).

16. **Reimplement from the text.** A second author, working from the written algorithm, found that replay's description lacked the rule its code had (r5-kink).

17. **Test the poisonous inputs.** The straight-line kernel turned NaN into a finite current; its author's tests held no NaN (r5-check-NaN).

18. **Port the whole method.** Limiting came without the junction start, and Newton gave up after 2 to 3 iterations (V21).

19. **Read discarded reports.** Round 3's equality saturation was filed as "1%". Its table showed 2.6x from sharing and 1.57x from one reciprocal, half of the later kernel's gain (r3-X10).

20. **A reference can be wrong.** ngspice 44.2 loses the source resistor's heat and has no thermal pole in AC ([ESpice 17, VDMOS](sources/espice/17-self-heating.md#vdmos)). Test conservation before parity.

21. **Give the reason in the commit.** "PSP103 keeps VerA's evaluation" has none, so the question must be asked again (r5-eval-PSP).

22. **Do not trust a guest's topology.** `lscpu`'s L3 map contradicted latency, and pinned threads moved (r5-place).

23. **Regions timed apart do not add up to a run.** The best count of each region, summed, promised 4 to 5% over four workers on one L3; the built mix was slower on every deck to 10,000 transistors, since one region's output lies in a cache the next one cannot reach. *Do:* call such a sum a bound, and build before believing it. (place-region)

24. **Bound a placement by the data that moves.** L3 groups were shelved as worth under 2%, the barrier's share; they gave 13% over 15 decks. *Do:* count the lines workers read from each other. (r5-place)

36. **Run a transistor backwards too.** Every bench of both kits' makers drives the drain above the source, so 6,541 cards stood wrong the other way round, by up to 8.3%, while all checks passed. *Do:* exchange drain and source in every comparison (DECISIONS M14).

37. **A smoothed maximum behind an exponential has a right value and a wrong slope.** In 0.5 (x + sqrt(x x + d)) with x far below zero the derivative a compiler writes is two terms of the size of x' that cancel; with x' of e^30 what is left is a rounding of that, 1.1e-8 A for 5e-10 through a body at 1 MHz. C written by hand has one factor and rounds to nothing. *Do:* write it as 0.5 d / (sqrt(x x + d) - x), and search for the shape: `research/models/cancelling.py` (DECISIONS M14).
