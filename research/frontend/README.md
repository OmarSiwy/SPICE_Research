# The netlist reader, checked and timed

What `tests/frontend/` is too small for. The reader is `src/frontend/`; its plan and verdicts are in
[docs/FRONTEND.md](../../docs/FRONTEND.md), its language in [docs/frontend/](../../docs/frontend/README.md).

| File | What it does |
|---|---|
| `driver.zig` | `zig build frontend-driver`: times reading and building a deck, compares its circuit with a dump's (`same=`), times its run (`run`) |
| `same.py` | writes the 36 circuits of `research/vs-ngspice/compare.py` as decks and as dumps and asks the driver whether each pair is one circuit, bit for bit |
| `corpus.py`, `verdicts.tsv` | runs `circuit-spice` on ESpice's decks with known answers (Scouren/Conformance-Suite, `tests/netlist`) and gives each a verdict: `pass`, `refused` and why, `wrong`, `failed` (stopped), `crashed`, `unjudged` |
| `kits.py`, `kits-*.tsv` | runs a process kit's own test benches through the engine and ngspice and compares every point of every curve: SkyWater's 179 devices, with the number the kit has on record, and GlobalFoundries' 58 |
| `inverter.py` | switches a row of inverters of SkyWater's own transistors in the engine and ngspice, and gives the distance of the two outputs and the shift of every crossing |
| `schematic.py` | reads a flat xschem drawing as data and gives its netlist, for `kits.py`: GlobalFoundries' benches are drawings |
| `inside.py` | holds every value a model names of itself (`@m1[gm]`) against ngspice's, a device a case |
| `monte-carlo.md` | the plan of Monte Carlo and mismatch: what the kits draw per device and per run, the card, what comes out, prices |
| `forms.py`, `forms.md` | counts the forms of the values that follow a voltage or a current, in the decks the reader refuses and in the devices of both kits it refuses for them |
| `missing.py` | holds the reader's list of refused parameters against ngspice's model tables and the engine's models; ends with 1 where they differ |
| `expressions.py` | asks ngspice for every expression of the test in `src/frontend/expression.zig`; three differ, on purpose |
| `prototype.zig` | the throwaway the plan's timings come from: the masks, the names in one table and in shards, with and without prefetch, beside a plain reader |
| `decks/sky130_inverter.sp` | two transistors of SkyWater's 130 nm process |

```sh
zig build frontend-driver -Doptimize=ReleaseFast -Dmodels=all --prefix <folder>
python3 -I research/frontend/same.py <folder>/bin/frontend-driver
zig build programs -Dmodels=all --prefix <folder>
python3 -I research/frontend/corpus.py <folder>/bin/circuit-spice <Conformance-Suite>/tests/netlist known=research/frontend/verdicts.tsv
python3 -I research/frontend/kits.py <folder>/bin/circuit-spice <ngspice 47> ~/.ciel/sky130A kept=<folder outside the checkout>/sky130A known=research/frontend/kits-sky130A.tsv
python3 -I research/frontend/kits.py <folder>/bin/circuit-spice <ngspice 47> ~/.volare/gf180mcuD kept=<folder outside the checkout>/gf180mcuD known=research/frontend/kits-gf180mcuD.tsv
```

`kits.py` takes three minutes the first time, for ngspice's sake, and 16 seconds and 1 second after it: `kept` holds ngspice's answers.
With `known=` it ends with 1 only where a verdict is worse than the recorded one: a pass that is none any more, or anything that is now wrong. What got better is printed.
Through `busy.sh`; the corpus takes 13 seconds. Its last line is the count of each verdict.
**`wrong` counts what was answered, called complete and off**, by the corpus's oracle. Some of its oracles are older than
ngspice 47: a deck is the core's fault only when ngspice 47 itself agrees with the oracle. Where ngspice itself is off,
the verdict says `kept` and why (`OURS` in the script, docs/DECISIONS.md M13).
