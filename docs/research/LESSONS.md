# Lessons

The mistakes that cost the most, each with the rule it gave. Longer lists, with sources: [solve](lessons-solve.md), [linear](lessons-linear.md), [gpu](lessons-gpu.md), [device](lessons-device.md), [machine](lessons-machine.md).

## Judging an idea

1. **A discard carries its prices, its circuits and its question.** Many verdicts were taken at 900 ns an evaluation and 20 us a thread wake-up, on quiet circuits under 2,000 unknowns, by total arithmetic. All three changed. Write them beside the verdict and reread when one changes.
2. **An argument is not a measurement.** Newton over a window of steps was closed for five rounds by its relatives' failure and never run. Mark such verdicts `closed: argued`.
3. **Do not close an idea because another will cover it.** The other one may be dropped.
4. **When a reopen condition is met, act.** Stale-factor Krylov was to reopen at 10 solves a factor; round 4 measured 93 to 555 and moved on.
5. **Compare at equal error.** Two methods looked 2 to 3.5 times better at twice the error. Read the error at every time, not only at the method's own points: a rule that steps over the hard place publishes no point there.
6. **Flops, rounds and levels are not time.** Each is a ceiling until something runs.

## Testing it

7. **Test on busy circuits, real layouts and shuffled node numbers.** Quiet cases hid a step rule that was wrong on nearly every attempt; synthetic meshes promised 15 to 48x where a real netlist gave 2x; natural numbering hid wrong voltages.
8. **Change the toy before believing it:** step, drive, start, size.
9. **Pair and interleave timings.** Unpaired, prefetching looked 1.35x faster; paired, nothing.
10. **One physical core judges no threading.** Real cores reversed two verdicts.
11. **ngspice at its defaults is not the truth.** It is 2 to 100 mV from a fine run. Match it to prove the rules; judge answers by the fine run. Matching its step rule may have cost accuracy on SRAM.
12. **Test NaN and the extremes.** The fastest kernel turned NaN into a finite current.

## Building it

13. **Port the whole method.** Tiles without stage two, limiting without the junction start and the inverse without its reordering each looked like a refutation.
14. **Count calls before tuning a kernel.** Three builders tuned a 1.4 ms replay while ten 45 ms fallbacks took 80% of the run; a better start then removed 48 of 50 factors.
15. **Built is not reachable.** Several finished methods could never be chosen, because nothing filled the number that chooses them. The GPU kernels have no path from a session.
16. **Items must not leave a plan in silence.** The GPU path did. A new plan ends with what it dropped and why.
17. **Check patents before the prototype.** Not done for the window of steps: a patent listed as active turned up after the counts and the timing ([14](14-references-and-patents.md#open)).
18. **Write the decision before the merge.** Thirteen decision ids are cited in the code and exist nowhere.
19. **A hand-over between writers needs a receipt.** Five writers split the sources; "belongs to the other topic" was written 80 times about files the other writer never had. A start for chains, seven silent traps of our kernel library and the vendors' own claims fell through. *Do:* whoever passes an item on names the row that received it.
20. **Price today's own run by your formula first; it must come to 1.** A model of a third-order step priced today at 1.28 on the circuit that decided, and turned a pass into a miss by 0.01. A grid "known beforehand" was a heap of points on rounding, and its check on smooth waves was green. *Do:* feed the thing as it is today through the new harness, and ask for today's number, before anything new is read (`research/fewer-steps`, 28 December 2026).
