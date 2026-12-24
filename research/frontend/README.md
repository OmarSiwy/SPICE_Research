# The netlist reader, checked and timed

What `tests/frontend/` is too small for. The reader is `src/frontend/`; its plan and verdicts are in
[docs/FRONTEND.md](../../docs/FRONTEND.md), its language in [docs/frontend/](../../docs/frontend/README.md).

| File | What it does |
|---|---|
| `driver.zig` | `zig build frontend-driver`: times reading and building a deck, compares its circuit with a dump's (`same=`), times its run (`run`) |
| `same.py` | writes the 36 circuits of `research/vs-ngspice/compare.py` as decks and as dumps and asks the driver whether each pair is one circuit, bit for bit |
| `corpus.py`, `verdicts.tsv` | runs `circuit-spice` on ESpice's decks with known answers (Scouren/Conformance-Suite, `tests/netlist`) and gives each a verdict: `pass`, `refused` and why, `wrong`, `failed` (stopped), `crashed`, `unjudged` |
| `inside.py` | holds every value a model names of itself (`@m1[gm]`) against ngspice's, a device a case |
| `missing.py` | holds the reader's list of refused parameters against ngspice's model tables and the engine's models; ends with 1 where they differ |
| `expressions.py` | asks ngspice for every expression of the test in `src/frontend/expression.zig`; three differ, on purpose |
| `prototype.zig` | the throwaway the plan's timings come from: the masks, the names in one table and in shards, with and without prefetch, beside a plain reader |
| `decks/sky130_inverter.sp` | two transistors of SkyWater's 130 nm process |

```sh
zig build frontend-driver -Doptimize=ReleaseFast -Dmodels=all --prefix <folder>
python3 -I research/frontend/same.py <folder>/bin/frontend-driver
zig build programs -Dmodels=all --prefix <folder>
python3 -I research/frontend/corpus.py <folder>/bin/circuit-spice <Conformance-Suite>/tests/netlist known=research/frontend/verdicts.tsv
```

With `known=` it ends with 1 only where a verdict is worse than the recorded one: a pass that is none any more, or anything that is now wrong. What got better is printed.
Through `busy.sh`; the corpus takes 13 seconds. Its last line is the count of each verdict.
**`wrong` counts what was answered, called complete and off**, by the corpus's oracle. Some of its oracles are older than
ngspice 47: a deck is the core's fault only when ngspice 47 itself agrees with the oracle. Where ngspice itself is off,
the verdict says `kept` and why (`OURS` in the script, docs/DECISIONS.md M13).
