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

## The lines, committed before the runs they judge

1. **One line a group** (`rep-near`, mean and deviations). `spread.py` counts how many evaluations are left if a transistor that leaves its budget may take its group's line, its own width and threshold in it to first order. Times the share of
   the run that is evaluation, that is the most it can save. It goes on to a prototype if this is 1.2 times or more of a whole run on two kinds of array whose parts are nearly equal; else it is closed.
2. **A start from the circuit without its wires** (`rep-start`). (a) On `digital_pll` and `caravel_clocking` the operating point, the wireless circuit's own counted in, takes at most half of today's instructions. (b) The point is one by the program's own
   acceptance, no looser. (c) It is a state of rest: in a run of 1 ns with every source still no node moves by over 1 mV. (d) The transient behind it lies no further from a careful run than today's by over 1% of today's error, or the two stand in
   different states of a memory, which is then named. (e) `layout_rw`'s operating point, which ends nowhere in 1,500 s today, ends in under 300 s. Missing (a) or (b) closes it.
3. **One factor for blocks nearly equal** (`rep-held`): closed without a prototype if making the held factor is under 3% of the runs of layouts.
4. **Samples as deviations from the nominal run** (`rep-monte`): the first order of a sample, taken as the difference of a run at a hundredth of its mismatch, times a hundred, against the sample itself. Right for a circuit if the delay or level asked
   for is off by under 5% of its standard deviation over 100 samples; as a start for the sample's own Newton if it lies nearer than the step's own prediction at nine points of ten.
