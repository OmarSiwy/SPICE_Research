# Parts that are nearly equal (28 December 2026)

After layout no two cells are equal: a wire's drop, a percent of width, a load off by a femtofarad. What can still be shared, and what it takes. Reasoning and verdicts:
`docs/research/verdicts/`, ids `rep-near`, `rep-start`, `rep-held`, `rep-wires`, `rep-monte`.

| File | What it does |
|---|---|
| `contract.py` | a circuit without its wires: nodes joined by resistors under a limit are one, their capacitors add up |
| `groups.py` | which transistors are drawn alike, names, values and wires left out: by cell, by neighbourhood, by the whole circuit |
| `vary.py` | a deck with its parts nearly equal: widths, thresholds, loads, on draws that a `scale` shrinks together |
| `spread.py` | how near the transistors of a group stay to each other over a run on real BSIM4, and how many evaluations a group's one line would save beside today's replay |
| `shares.py` | where a run's instructions go on one core |
| `start.patch`, `start.py` | an operating point begun from the solution of the circuit without its wires |
| `still.py`, `behind.py` | whether a point stands still for 1 ns with its sources held; the transient behind it against a careful run |
| `orders.py`, `level.py` | whether a point depends on the order of the elements, by the driver's points and by the command |
| `merged.py` | whether a layout folds again once its small wires are merged, and what that costs in volts |
| `samples.py`, `order.py` | Monte Carlo samples as first-order deviations from the nominal run; whether that first order is one, or noise of the time grid |

**Built the same day:** the start is `src/analysis/operating_point/unwired.zig`, and what made the point hang on the order of the elements was a fault of the settling by itself (DECISIONS C21).

## The lines, committed before the runs they judge

1. **One line a group** (`rep-near`, mean and deviations). `spread.py` counts how many evaluations are left if a transistor that leaves its budget may take its group's line, its own width and threshold in it to first order. Times the share of
   the run that is evaluation, that is the most it can save. It goes on to a prototype if this is 1.2 times or more of a whole run on two kinds of array whose parts are nearly equal; else it is closed.
2. **A start from the circuit without its wires** (`rep-start`). (a) On `digital_pll` and `caravel_clocking` the operating point, the wireless circuit's own counted in, takes at most half of today's instructions. (b) The point is one by the program's own
   acceptance, no looser. (c) It is a state of rest: in a run of 1 ns with every source still no node moves by over 1 mV. (d) The transient behind it lies no further from a careful run than today's by over 1% of today's error, or the two stand in
   different states of a memory, which is then named. (e) `layout_rw`'s operating point, which ends nowhere in 1,500 s today, ends in under 300 s. Missing (a) or (b) closes it.
3. **One factor for blocks nearly equal** (`rep-held`): closed without a prototype if making the held factor is under 3% of the runs of layouts.
4. **Samples as deviations from the nominal run** (`rep-monte`): the first order of a sample, taken as the difference of a run at a hundredth of its mismatch, times a hundred, against the sample itself. Right for a circuit if the delay or level asked
   for is off by under 5% of its standard deviation over 100 samples; as a start for the sample's own Newton if it lies nearer than the step's own prediction at nine points of ten.

## What came out

| Line | Result |
|---|---|
| 1, one line a group | met as worded: 1.72 times on a memory with one bit in every cell, 1.21 on a sampler. 1.10 with random data, 1.00 to 1.19 elsewhere. Not built: an evaluation would be shared, so the owner decides first (`docs/BLOCKED_OPTIMIZATIONS.md`) |
| 2, a start without the wires | met in (a) to (e). (c) cannot judge an island's level, which keeps whatever charge it is given: `orders.py` does, and finds today's level wrong in some orders |
| 3, one factor for alike blocks | closed: 0.4 to 2.5% |
| 4, samples to first order | met by the amplifier and the converter at nine nodes of ten, by three more at the median node; as a start missed everywhere |

**Counts of a settling need shuffles** (`start.py shuffle=<seed>`): the same elements in six orders took today's way 19.9 to 48.9 G instructions.

**Line 4 was badly chosen, and stands as missed in that form** (28 December, 13:00, before the second run). A hundredth of the mismatch, times a hundred, magnifies whatever two runs differ by for another reason, and with steps of its own each run has a grid of its own:
the slopes at 1/100 and at 1/50 lay 22% apart on `sram_100` and 28% on `ring_100` (`logs/order-adaptive-grid.txt`), so what `logs/samples-adaptive-grid.txt` says of memories and rings is noise. The new form: the same line, on steps of at most a twentieth of the
print step, where those two slopes lie 0.0 to 4.2% apart (`logs/order.txt`).
