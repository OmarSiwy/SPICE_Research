# The core's error by kinds of circuit (23 December 2026)

Why: "0.70 of the error, none worse" stood on nineteen decks whose only rings were one ring in three sizes; on 57 cases it is 0.84, with rings at 1.8. One run repeats to four digits on most decks. What misled was too few kinds.
So four verdicts that are on by default are judged again, on many kinds, and by pairs of runs where the time grid moves.

## Line, committed before the first error was read

**Arms**, one worker, the core at this branch's commit, all on ngspice's grid:

| Arm | Pins |
|---|---|
| A | `bypass=none published=linearised linear=sparse_lu`: ngspice's mode |
| B | A with `published=updated`: the point after Newton's last update |
| C | B with `bypass=budget`: replay |
| D | C with `linear=held_factor`: the held factor |
| default | no pin: what a user gets. Under 500 transistors it is mostly A, for the plan replays only above |
| 47 | ngspice 47, serial, KLU |

An arm whose pin a circuit does not admit is left out there and named.

**Verdicts.** 1, the published point (RB3, RB6): B over A. 2, replay's budget (RB1 to RB6): C over B. 3, the held solve's stop, cut and f32 (HF3): D over C. 4, internal nodes in the held matrix (HF12): D over C on the kind `nodes`, which counts nowhere else. For the paper, no verdict: default over 47.

**Error.** Rms and worst over the watched nodes at the run's own points, against the reference. `fine`: ngspice at three short steps, taken to a step of zero (`research/testbed/fine.py`). `coverage`: one careful ngspice at a tenth of its longest step (branch `coverage`, by `analyses`); its own error, about a hundredth of what is judged, is in every arm alike.

**Pairs.** All arms at the same 60 settings, `reltol`, `vntol`, `abstol` and `chgtol` together from 0.999 to 1.001 of their defaults. A ratio is the mean of one arm over the mean of the other; its standard error from twenty blocks of neighbours. ngspice in pairs too where one run takes under 5 s, else once and marked.

**Kinds and families** are in `circuits.tsv`. A family's ratio is the geometric mean of its circuits', a kind's of its families', and the mean of all is over families, so one circuit in three sizes counts once.

**Floor.** A circuit with less than 10 uV rms in both arms of a ratio says nothing; it is listed apart and enters no mean.

**A verdict falls** if, in rms or in the worst error, the mean over all families is over 1.02, or any single circuit is over 1.10, each by two standard errors.
Known before: verdict 1 has 1.28 on `ring_1k` (one run, against 47), so it falls on one circuit at least; what is asked is how many kinds do that and by how much.

`n_logic_100` was in the list and left it before any error was read: ngspice finishes its reference at no tolerance. `logic_1k_resistive` stands for that family.

**Found while checking which arms run, before any error was read** (`run.py admits`). `linear=held_factor` pinned on a circuit with a coil or a zero volt source ends the run as `failed`, where other pins that do not apply are refused by name: `logic_1k_coil`, `logic_10k_coil`, `logic_1k_ammeter`, `lc_vco`, `crystal_oscillator` have no arm D. The plan never chooses it there. The core's iteration count stops at 65,535.
Several 10,000-transistor decks and the layouts take ngspice over 5 s, so there default over 47 stands against one run of ngspice.

Bipolar circuits wait for the operating point `espice` is mending. The nine circuits held out by the coverage list are not touched.
