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

**Found while checking which arms run, before any error was read** (`arms.py admits`). `linear=held_factor` pinned ends ten circuits' runs as `failed`, where other pins that do not apply are refused by name: five with a coil (`logic_1k_coil`, `logic_10k_coil`, `lc_vco`, `crystal_oscillator`, `load_switch`), `logic_1k_ammeter`, `opamp_macromodel`, `hussamp`, `ab_opamp`, `ab_integ`. They have no arm D at 719563d0. Since HF13 nine of them run; `opamp_macromodel` still ends as `failed`. The plan never chooses it there. The core's iteration count stops at 65,535.
Several 10,000-transistor decks and the layouts take ngspice over 5 s, so there default over 47 stands against one run of ngspice.

Bipolar circuits wait for the operating point `espice` is mending. The nine circuits held out by the coverage list are not touched.

## Result (23 December 2026)

102 circuits, 35,982 runs of the core at 719563d0, ngspice 47 ([every circuit](logs/verdicts.txt)). Arms C and D once more, 12,240 runs, at becf724b, since the held factor changed that evening (HF13, HF14; [log](logs/held-again.txt)): C has the same bits on all 102 circuits. Nine circuits are under the floor. Ratios are rms, worst error; the means' standard errors are at most 0.0015.

| Verdict | Mean over families | Circuits over 1.10 | |
|---|---|---|---|
| 1. published point, B over A | 1.010, 1.010 | 4 of 86 | **falls**, on single circuits, not on the mean |
| 2. replay's budget, C over B | 0.999, 1.000 | none of 86 | stands |
| 3. held factor, D over C, 719563d0 | 1.000, 1.000 | none of 76, ten did not run | stood |
| 3. the same, becf724b | 0.999, 1.012 | 1 of 85, one did not run | **falls** on one circuit's worst error |
| 4. held factor with nodes of their own | 1.000, 1.000 | none of 7 | stands, on both |

**Verdict 1, by kind** (rms): logic 1.012, wires 1.003, memory 1.025, amplifier 0.991, sampler 1.001, ring 1.035, resonator 1.001, power 0.972, layout 1.006.
Over 1.10 in two kinds: `adder_monte_carlo` 1.30 (0.088 to 0.115 mV); the rings `ring_1k` 1.28, `ring_100` 1.23, `w_ring_many` 1.14. From 1.05 to 1.10: `latch`, `tran_chain_1k`, `v_ring_long`, `w_ring_wires`.
Better by more than 5%: `snap` 0.83, `u_mixed_chain` 0.84, `v_ring_0v8` 0.91, `w_ring_0v9` 0.91, `load_switch` 0.94, `opamp_loop` 0.94. It goes both ways: the point is nearer the step's own solution, and the error of the steps, which it does not touch, decides the total.
By default a circuit gets this point only where replay is on, from 500 transistors: `ring_1k` is then the one over 1.10.

**Verdict 3 falls on `ab_opamp`**, a level 2 amplifier that the held factor could not take before HF13: worst error 8.3 +- 1.0 times the exact factor's, rms 1.14 (0.10 to between 0.11 and 3.0 mV over the 60 runs). The harm is in single points, 7 of 2,008 over 0.1 mV and other ones at other tolerances, at steps of 100 ns; so some solves end too early there, which is a reading of the pattern and not shown. The same with its deck mended (2 points, 0.22 mV). Only the pin takes it there: the plan chooses the exact factor.

**Verdicts 2 and 3 were really tried:** replay on in every run of C, the held factor in every run of D, no circuit bit-equal to the arm before. The largest effect of replay on a circuit whose steps do not move is 0.14% (`opamp_open`), of the held factor 0.01% but for `ab_opamp`; `load_switch` and `charge_pump` change with every step.

**Pairs mattered on four circuits**, whose steps move with the tolerances: `gm6`, `soi_ring`, `charge_pump`, `load_switch`. On the others a run repeats.

**Four circuits say nothing, found afterwards** while judging verdict 5, and since then by the judge itself (`arms.py care`): eight times the care does not lower their error, so it is none of the steps', and an error all arms share hides what sets them apart. `n_sampler_100` holds latches, and its reference settled in the other state; `ab_integ` and `ab_opamp` carry a fault of the deck (2 below); of `crystal_oscillator` the cause is not known. Without them no verdict changes ([log](logs/without-four.txt)); `nodes` then has six circuits. What `ab_opamp` showed stands: there the two arms differ from each other.

### For the paper: default over 47

On 77 BSIM4 circuits 66 are within 2% of ngspice 47's rms error. Mean over families 1.006, worst error 1.002, without one circuit, `pll_1k`; with it 1.090 and 1.063. Three things keep it from being said of every circuit:

1. **A run that starts from given values lacks a corner.** With `uic` ngspice sets one at the first print step (`dctran.c`); the core does not. `pll_1k`: 463 mV rms where ngspice has 14.66. With that corner given from outside, by a source on an idle node, the core has 14.65 ([log](logs/first-print-corner.txt)). `ring_pss_1k` 69.0 to 65.9 mV for 66.2. DECISIONS SC13 named the difference as three points more, not what it can cost. **Mended the same evening** (SC14, [log](logs/given-values.txt)): with the corner in the core `pll_1k` has 1.000 of ngspice's error, and on 76 BSIM4 circuits, `crystal_oscillator` left out, default over 47 is 1.004 in rms and 0.999 in the worst error on the mean of 42 families, 67 circuits within 2%. Worse by more: `ring_1k` 1.28, `tran_chain_1k` 1.08, `w_ring_wires` 1.05, `sense_amp_column` 1.04, `logic_10k_awake` 1.03, `v_mixed_chain` and `caravel_clocking_use` 1.02.
2. **`models/mos2.va` takes no square of drain and source resistance where a deck gives none**; ngspice takes one, and so do the nine other models here that have `nrd`. With `rsh` set the current is up to 1.6 times ngspice's: `ab_integ` 65 mV for 0.001, `ab_opamp` 0.042 for 0.0009. With `nrd=nrs=1` written into the deck both have ngspice's error ([log](logs/level2.txt)).
3. **`gm6`, level 2 too, is 9 times further off** in its transient, at the same currents at rest. The cause was not looked for.

The first judge passed over every circuit that ngspice ran only once, and with them `pll_1k`; the numbers of verdicts 1 to 4 were not touched by it.

# Verdict 5: TR-BDF2 where a circuit holds a digital block (T10, T11)

The plan takes the step machine for every transient with a digital share above zero, however small. Its ground (T11): 1.4 to 3.3 times fewer steps than the trapezoid at matched accuracy for 0.6 to 1.3 times the iterations, on two trains of slow pulses. Judged here: is it the better default on circuits of many kinds?

## Line of verdict 5, committed before its runs

**Decks.** Every circuit of `circuits.tsv` that runs, with one divider more (`toggle`), on two nodes of its own and with a clock that never moves. It draws no current and moves no waveform, so the references stay right; the plan sees a digital block and takes TR-BDF2 by itself. Arm S is that default. Arm T is the same deck with `integrator=trapezoid_gear2`.

**Runs.** Seven levels of care, the four tolerances at 8, 4, 2, 1, 1/2, 1/4 and 1/8 of their defaults and the longest step at ngspice's times the root of that; at each level three runs, 0.1% apart, averaged.

**Work** is Newton iterations, those of rejected steps included: each is an evaluation and a solve. **Work at equal error**: S's iterations at level 1 over T's at S's rms error, read off T's curve by a line in logarithms; where S's error lies outside T's curve the nearest end is taken and the circuit marked. Families, kinds and floor as above.

**The verdict falls** if the mean of work at equal error over all families is over 1.00, or if at level 1 any circuit has over 1.10 of T's rms error for more iterations than T's.

**Seen before the line:** `logic_1k_flipflop`, a logic of 1,000 transistors with one divider, took 639 steps, 483 rejections and 5,343 iterations by default; `logic_1k` without it takes 422, 0 and 1,180. It has no reference and is not judged.

## Result: it falls (23 December 2026)

The step machine is gone since (DECISIONS SC15), and with it the program of these runs, `digital.py`; both are at 89c3445a.

4,284 runs at becf724b ([log](logs/step-machine.txt)). Judged 88 circuits, 82 of them in the means below, which leave the kind `nodes` out; the others are the four that say nothing, nine under the floor, and `gm6`, which fails at some levels in both arms. The plan took TR-BDF2 in every run of arm S.

| S over T, geometric means | All | logic | wires | memory | amplifier | sampler | ring | resonator | power | layout |
|---|---|---|---|---|---|---|---|---|---|---|
| Work at equal rms error | 1.58 | 1.81 | 1.99 | 1.41 | 1.37 | 1.72 | 1.38 | 1.55 | 1.17 | 1.44 |
| Rms error at defaults | 0.34 | 0.40 | 0.31 | 0.28 | 0.45 | 0.43 | 0.24 | 0.48 | 0.14 | 0.52 |
| Iterations at defaults | 2.66 | 2.99 | 3.47 | 2.71 | 2.07 | 2.84 | 2.41 | 2.41 | 2.39 | 1.95 |

- **It buys accuracy and does not pay for it.** A user with one divider gets a third of the error for 2.7 times the iterations; the trapezoid reaches the same error for 1.7 times its own. Only `latch`, `adder_monte_carlo` and `soi_ring` are cheaper with TR-BDF2, 0.89 to 0.97.
- **Fewer steps, the ground of T11, do not appear:** 1.46 times as many are tried, a rejected one counted. T11's decks are slow pulses that settle, where a restart behind every edge is the cost; `pulse_train`, the nearest here, has 0.98 of the steps and 1.19 of the work.
- **A divider that switches**, `logic_1k_flipflop`: 640 steps, 465 rejections and 5,231 iterations by default, 422, 0 and 1,180 with the trapezoid pinned. It has no reference, so nothing is said of its error.
- **Not measured:** time. Replay does not run with the step machine, so each iteration costs more there than here counted. Other digital blocks than a divider.

# Replay beside a model that keeps state (RB5's bar `kept_state`)

The planner leaves replay out of a whole circuit as soon as one model in it remembers something from step to step, a divider for one. Only BSIM4 replays, it keeps no state, and the divider is evaluated in full at every iteration beside it (RB3), so nothing should be lost; but it was never judged.

## Line of replay beside a kept state, committed before its runs

**Decks:** `logic_1k_flipflop`, and `logic_1k`, `ring_1k`, `sram_1k`, `sampler_1k`, `tran_post_2k` and `digital_pll` with two dividers that switch: the first clocked by a node of the circuit that swings, the second by the first, each output on the circuit's next watched node through 2 fF, so that the state acts back.
**Arms** B and C as above, all tolerances at 20 settings from 0.999 to 1.001.
**The bar goes** if on every deck and setting both arms take the same steps, rejections and events, every divider switches at least once, and the largest difference between the arms' waveforms is at most twice that of the same deck without dividers, or under 1 uV. One miss and it stays.

## Result: it misses its line, and the bar stays (23 December 2026)

[Log](logs/kept-state.txt), core at the branch without the step machine. It holds on `logic_1k_flipflop`, `ring_1k` and `tran_post_2k`. The four misses are mostly the test's:

- `logic_1k`, `sampler_1k`, `digital_pll`, `sram_1k`: a divider never switched, for its clock does not rise across 0.5 V often enough in the run. Nothing was tested there.
- `sram_1k` besides: the two arms' times differ by up to 2.6e-18 s, without dividers as well. "The same steps" was read bit by bit; rejections and step counts are equal.

Where dividers switched the arms are at most 0.30 uV apart, as without them (`ring_1k` 0.035 and 0.035, `logic_1k` 0.302 and 0.301). A second attempt needs decks whose clocks rise often enough, seen before the line is written, and steps compared by count.
What hangs on it: `logic_1k_flipflop` takes 0.63 of its time with replay pinned at one worker and 0.37 at four.

# Set aside: Meyer's gate charge (23 December 2026)

The lead is proving that models whose gate charge is Meyer's (MOS 1, 2, 3, 6 and 9 with `tox`, MESA) stage capacitance times voltage as a charge in our core, and that this error does not shrink with the step. Until that is mended the five circuits with such a model, `gm6`, `ldo_load_step`, `hussamp`, `ab_opamp` and `ab_integ`, are the kind `meyer`, which the judge leaves out of everything. The verdicts above were reached with them; without them none changes ([log](logs/without-meyer.txt)). `ab_opamp`'s two arms still differ from each other, which no model explains.

# Verdict 6: more care, and which knob (SC5)

SC5 says two things a user reads as advice: the core makes ngspice's error "to 0.1 mV on the twelve busy cases", and who wants a more careful grid takes `trtol`. The first stood on one run a case against 45.2; the second on ngspice's runs, not the core's, of logic, SRAM, samplers and one family of rings.

## Line, committed before its runs

**Knobs**, each turned alone on the default core, no pin, as a user would: `trtol` 3.5 and 1 (7 is the default); `reltol` 1e-4 (1e-3); the longest step, the fourth number of `.tran`, at a half and a quarter of ngspice's own.
**Runs:** every circuit of the table but the kind `meyer`, each setting five times with all tolerances 0.1% apart, averaged. Error and work (Newton iterations, rejected steps included) over those of the default; families, kinds, floor and the judge's own test of a reference as above.
**SC5's first sentence stands** if the default's worst error is within 0.1 mV of ngspice 47's on every circuit of the runs of verdicts 1 to 4 (kind `meyer` left out), else it is replaced by what they say by kind.
**`trtol` stands as the advice** if at 1 it leaves at most 0.8 of the rms error on the mean of every kind, and costs no more iterations than a shorter longest step does for the same error, on the mean over all families (read off the line through the default, the half and the quarter, in logarithms). Else the table by kind is the advice.

What I expect: it does little where nearly every step stands at the longest length, rings, chains and layouts.

## Result: `trtol` falls as the advice (23 December 2026)

2,910 runs on 97 circuits, 80 of them judged ([log](logs/knobs.txt)); the table by kind is in DECISIONS SC5.

- **The first sentence falls.** The default's worst error is more than 0.1 mV from ngspice 47's on ten circuits. On five it is smaller: `charge_pump` by 4.6 mV, `u_mixed_chain` 1.4, `lc_vco` 0.4 of 995, `v_logic_5k` and `w_mixed_chain` 0.2. On `load_switch` it is 1.5 V larger of 7.6, where the steps move with every digit. The other four, `pll_1k`, `ring_pss_1k`, `soi_ring` and `caravel_clocking_use`, start from given values and were run before SC14 mended that; since then they are at 1.00, 1.00, 1.00 and 1.04 of its worst error.
- **`trtol` falls** by the first half of its line: at 1 it leaves more than 0.8 of the rms error in four kinds, logic 0.97, amplifier 0.93, resonator 0.97 and layout 1.02. It holds the second half, 0.89 of the iterations of a shorter step at the same error.
- **What I expected** was right for chains, meshes, rings, resonators and layouts, and wrong in leaving out amplifiers and most of the logic.
- **`pll_1k` stands on an edge** ([log](logs/pll-steps.txt)): at a longest step of 0.18 to 0.35 of ngspice's it takes another path and is 425 mV off, at an eighth it is back at the reference. Its error at one step says which path was taken, not how careful the run was.

## Second try: its line, committed before its runs (23 December 2026)

**The rule.** A sleeper's state must not change while it sleeps. That is a condition on the batch that sleeps, and replay asks it already: it takes a BSIM4 whose model keeps no state (`kept_shape.zig`, `state_count != 0` refuses the batch). Another model's state is no business of a transistor's line: the batch that keeps it is evaluated whole at every iteration. So the bar on the circuit says the same a second time and too widely, and goes.

**Decks**, eight, each run 4 to 16 times its own length, so that the dividers' outputs (1 ns) can follow: `logic_1k_flipflop`, and with two dividers `logic_1k`, `ring_1k`, `sram_1k`, `sampler_1k`, `tran_post_2k`, `digital_pll` and `mesh_600`. The first divider is clocked by the watched node that rises most often, the second by the first; each pulls a node of the circuit through 20 kohm. Looked at beforehand with every transistor evaluated: the outputs switch 16; 12 and 4; 4 and 2; 2 and 1; 29 and 15; 1 and 1; 28 and 14; 16 and 8 times.
**Arms** B and C, 20 settings.
**The bar goes** if on every deck and setting both arms take as many steps and rejections, at times within 1e-15 s, every divider switches as looked at (at least once), and the arms' largest difference is at most twice that of the same deck without dividers, or under 1 uV. One miss and it stays for good.
**After it is gone:** the default on `logic_1k_flipflop` must give the bits of the pin, and the 102 circuits of the table, none of which keeps state, their own.

## Result: it holds, and the bar is gone (24 December 2026)

[Log](logs/kept-state-again.txt), core 6475656c's; DECISIONS RB9. On all eight decks both arms take the same steps and rejections, every divider switches as looked at, and the arms are as far apart with dividers as without: at most 1.55 uV (`logic_1k`, both ways), 1.31 on `logic_1k_flipflop` both ways.
The first printout said MISSES for `logic_1k_flipflop`. The line compares each deck with itself without dividers, and the program had left that out for this one deck, so it held it to 1 uV alone. The comparison was added as the line has it and everything run again; both printouts are in the log.
Afterwards: the default gives the bits of the pin, the 102 circuits keep theirs, at one worker and at four, and `logic_1k_flipflop` takes 0.636 of its time at one worker and 0.373 at four; 0.117 and 0.069 of what it took with the step machine.
Not tried: a model with state other than the divider. None of ours that keeps state is a BSIM4.
