# Third order from the last three currents: design and line (23 December 2026, before any judged run)

One step for the whole circuit, ngspice's own step control, candidate A (`a-timed`) in everything else. Found in [round 7](../../round7/a/B.md): with a transistor's current integrated by a parabola through its last three values in place of a line through two, the error of `digital_pll_use` on ngspice's own steps fell from 0.119 to 0.014 mV rms. Option `third=` of `a-timed`; off, the program is A bit for bit.

Neighbours. `c-ros3p` is of third order too, by three solves and two evaluations a step; this takes no solve and no evaluation more than A, and needs two older currents. `cA12-exp` and `c-ros3p` say where the gain lies: in the order. `NG-Restart` and `c-corner`: ngspice's restart behind a corner is worth its steps, so it stays.

## The rule

A row says: the charge on the node changed by what flowed in. For each element `e` with static current `i_e` and step `h` after a step `h1`, `r = h / h1`:

    trapezoid     h (i(t) + i(t - h)) / 2
    third order   h (w i(t) + o i(t - h) + v i(t - h - h1)),   w = 1/2 - r / (6 (1 + r)),  o = 1/2 + r / 6,  v = -r^2 / (6 (1 + r))

(equal steps: 5/12, 8/12, -1/12: Adams and Moulton). Divided by `h / 2` a transistor's lines are scaled by `2 w` in matrix and right side, and `2 o i(t - h) + 2 v i(t - h - h1)` goes to the step's known part. An iterate pays one factor for eight transistors; a step pays the known part and keeps two currents of three terminals for each transistor.

**Charge.** The weights belong to the element, not to the net. What leaves one net through a transistor enters the other with the same number, whatever the rule of its neighbours, and a transistor's four currents sum to zero. So two transistors of different order on one net conserve charge as two of one order do. (Weights by net would not: a current between two nets would be counted twice, differently.) Wires and capacitors: capacitors need no rule, their charge is a function of the voltages; wires stay with the trapezoid.

**Who decides.** The transistor's two channel nets, each a set of nodes joined by wires. `s = h (sum of the net's transistor conductances to itself) / (sum of its capacitances)`, both from the last accepted point, fixed for the step. Third order if `s max(1, r) <= 3` on both; else the trapezoid. A net that hangs on a source by wires (a supply) does not vote: the wires hold it.

**Why 3.** At equal steps the rule is stable on the real axis to 6, at `r` = 1.5 to 4 and at `r` = 2 to 3, that is to `6 / r` from `r = 1` up. The eigenvalues of a network of conductances over capacitances lie in discs around `-s` of radius `s` (Gershgorin), so between 0 and `-2 s`. The largest root over the whole disc, computed on a grid: 1.000 for `s = 3` at `r` up to 1, for `s = 2` at 1.5, for `s = 1.5` at 2; over it as soon as `s r` passes 3 (1.24, 1.20). What this does not cover: a gate's transconductance (its loops are not conductances; a circuit may have them unstable by itself), and conductances that grow in the step. Those are for the test.

**An oscillator.** On the imaginary axis the trapezoid keeps the amplitude exactly and errs in phase (0.74 degrees a period at 40 steps). This rule feeds a lossless oscillation: 1.0010 a period at 40 steps, 1.008 at 20, 1.0001 at 80. A ring of inverters has losses and clips, so it should not show; an LC tank of quality over some thousand at 40 steps a period would grow. The testbed has no inductor. A core that has them must keep the trapezoid for what conducts into a tank, or refuse this rule where a circuit holds an inductor; until that is tried, the second.

**At a corner** ngspice takes one step of first order. It stays so for every element (`w = 1`). The step after it has the corner and the point behind it as its two older currents, both on the new side, since a current is a function of the voltages and does not jump: third order starts there. **After a rejected step** nothing of it is kept; the older currents belong to accepted points, and `r` follows from the new `h`. **At unequal lengths** the weights above hold for any `r`; ngspice lets a step at most double.

**ngspice's truncation bound** is left as it is: it holds the steps on edges as before.

## The longest step

ngspice takes `min(print step, length / 50)` where the deck gives no fourth number on `.tran`. That one is stretched by `stretch`. One that the user gives is kept. The testbed's decks give none, so in every one of them the longest step is ngspice's own; the table of results says what held the steps: that longest one, corners, truncation or doubling.

**Between the points.** Where a step is over ngspice's own longest, points are added to the output at that distance, by the cubic through the four accepted points around (three beside a corner, none taken across one). They are computed after the step behind them and their time is in the loop's.

## Line

Tuning, on circuits that judge nothing: `ring_100`, `logic_100`, `sram_100`, `sampler_100`, `logic_1k`, `sram_1k`, `logic_1k_rc`, `mesh_600`, `tran_chain_100`, `tran_post_200`, `islands`, and round 5's twelve `u_` circuits, spent already. (`digital_pll_use` gave the idea, so it is no stranger; `third = 3` was used there.) What is tuned: `stretch`, and nothing else if it can be helped. Then one run of everything below, at one setting.

Dead if any of these fails:

1. **Error**: against the fine reference, rms and worst, at the run's own points and along lines at the fine run's times, no greater than A's own (the campaign's resolution of 0.5% allowed) on every case: the nine large ones, `gain`, `attack`, `pulse_train`, `ring_1k`, `logic_1k_t50`, `sampler_1k_t50`, `tran_post_200_shuffled`, round 5's `v_` twelve and the new ones.
2. **Oscillators** (`ring_1k`, `ring_10k`, `v_ring_0v8`, `v_ring_long`, `v_ring_wires` `w_ring_0v9`, `w_ring_wires`, `w_ring_many` and `w_tank`): over the whole run the error of the period and that of the amplitude, against the fine reference, no greater than A's (or under 1e-5 of either, what the reading resolves).
3. **Time**, one core, alone, in turn with A, medians of five: at most 0.75 of A's loop on `digital_pll_use` and on `caravel_clocking_use`; the geometric mean over the nine large ones (these two, `logic_10k`, `sram_10k`, `ring_10k`, `tran_chain_10k`, `tran_post_2k`, `digital_pll`, `caravel_clocking`) at most 0.9; none over 1.02.
4. Ten circuits nobody has run (`new.py`, their seeds fixed in this commit) are in 1 and 2.

Read beside it, no line: the same steps as today with third order on (`stretch = 1`): error over ngspice's, and the loop's time.

## Changed before any judged run

- **The testbed's rings run for one or two periods only** (`ring_1k` 2 ns at about 1.3). That tells nothing about what adds up, so two circuits were added to `new.py`: `w_ring_many`, some hundred periods, and `w_tank`, a resonator of transconductors that rings without clipping. Seen so far: their description, not a run.
- **The longest step is stretched only while no source moves; while one does, ngspice's own holds, and no step is over a third of the ramp** (`per_ramp`). On the tuning circuits the error was made where an input ramp turned the first gate on: at twice ngspice's step `mesh_600` went to 2.9 and `tran_chain_100` to 3.4 times A's worst error, `ring_100` to 1.5 at the same steps as A. This departs from "ngspice's own step control otherwise": it only shortens steps, in ramps.
- **Behind a corner** a transistor whose nets are soft (stiffness up to 1) takes the trapezoid in the first step, not first order: its current does not jump, only ngspice's charge current does. Little is gained (`soft`).
- **The first iterate** is on the parabola through three points in place of the line, except behind a corner (`ahead`). It changes no answer beyond Newton's stop, and saves 5 to 10% of the evaluations.
- **`digital_pll_use` was looked at while tuning**, error and time: at a stretch of 1.75 it was over, so what `stretch` may be rests on it too. `caravel_clocking_use` and the other judged ones were not run.
- **Candidate A takes two equal steps before a corner** (23 December, the lead's decision; DECISIONS SC13): ngspice's rule since release 46, now in the core and in the testbed's own step control (`engine/baseline.cpp`), which A and
  `third` both ask for their steps. What `third` must beat is the A we ship. In the core the rule left 0.70 of the rms error on the geometric mean of 19 decks at the same steps, so there is less to win; `third`'s own errors were most where a ramp turns the first gate on, near the same place.
  This page said earlier that A would stay as it was; that is withdrawn. No number of the line changes. The fine tables stay those made with 45.2: a step of zero has no last two steps.
- **Error is judged by pairs.** Our grid differs from A's on every deck, and there one run says little: the matrix batch found the exact solver's error on `digital_pll@30` to move by 6% when all tolerances move by 0.1% ([its rule](../matrix/REPORT.md)). So: 60 pairs at scales from 0.999 to 1.001, of each of the four errors the mean of ours over the mean of A's, its standard error from twenty blocks (`judge.py`). Met: under 1.005 by two standard errors in all four. Over: over it by two in any. Open: 240 pairs; still open counts as not met. The single run at scale 1 is printed beside it.

## How the setting is chosen (23 December, before the tuning was read again)

The branch keeps the six settings it tuned but neither their numbers nor a choice, so they are run once more, here, on the tuning circuits of `tune.sh` and nothing else: `third=3` with
`stretch=1.5 per_ramp=3`, `stretch=1.6 per_ramp=3`, `stretch=1.6 per_ramp=4`, `stretch=1.75 per_ramp=4`, `per_ramp=3`, and alone. The rule: `judge.py`, 60 pairs; a setting stands if it is *met* on every
tuning circuit (open counts as not met); of those that stand, the one with the fewest steps on the geometric mean is judged, once. `stretch=1.75` is out whatever it reads, since it was over on `digital_pll_use` in the first tuning.
If none stands that stretches, the line's third part cannot be met and the idea closes here. The setting is committed before the judged run.

Machine: Ryzen 9 3950X. Candidate A chooses held or exact by its own clock, so near the break-even (`logic_1k`) its bits differ from run to run, on `main` too;
on `ring_1k`, `sram_1k`, `mesh_600` and `digital_pll` this branch with the option off has main's bits.

## Result (23 December): closed at the tuning, the judged run not started

No setting that stretches is met on every tuning circuit, so by the rule above the idea closes here. 60 pairs, nineteen circuits, over candidate A ([tuning.txt](logs/tuning.txt)):

| Setting | Steps, geometric mean | Over on |
|---|---|---|
| `stretch=1.6 per_ramp=3` | 0.807 | 6: `ring_100`, `mesh_600`, `tran_chain_100`, `u_feedback_chain`, `u_wired_mesh`, `u_logic_wires` |
| `stretch=1.5 per_ramp=3` | 0.827 | 5: the same but `ring_100` |
| `stretch=1.6 per_ramp=4` | 0.834 | 7: the six and `u_ring_600` |
| `per_ramp=3` | 1.021 | 2: `ring_100`, `u_ring_0v7` |
| alone | 1.000 | 1: `ring_100`, worst error 1.034 |

- **How far over.** On `mesh_600`, `u_wired_mesh` and `tran_chain_100` only the worst error along lines, by 2 to 16%. On `u_feedback_chain` all four errors, by 18 to 97%; on `u_logic_wires` the worst error by 23 to 35%.
- **Not the baseline's doing.** Over the A of before SC13, one run each, `u_feedback_chain` is still at 1.63 and 1.92 in its worst error ([old-and-new-baseline.txt](logs/old-and-new-baseline.txt)). `u_logic_wires` would have passed there, at 0.71 and 0.78, on its own points.
- **What is left.** Third order on ngspice's own steps, the last row: 0.51 of A's rms error (0.30 to 0.90), 0.55 of the worst, 0.92 of the evaluations. It has no line and its time was not measured, so it is a finding and not a proposal.
- **Not measured:** the oscillators' period and swing, the time, the `v_`, `w_` and use decks at any of these settings. The `v_` and `w_` circuits were since run with A alone, for SC13.

# On ngspice's own steps (23 December 2026)

What the tuning left over, by the lead's wish judged by itself: `third=3`, no stretch, everything else ngspice's grid with two equal steps before a corner. First three questions, by argument and one cheap run each; what would close the idea is written before the runs.

1. **Does it feed an oscillation?** Closes it if a circuit of transistors alone, a resonator, has its swing further from the fine reference than A's; a coil is refused by the core whatever this says, so there the question is only whether refusing is enough.
2. **What does replay do to it?** A transistor at rest gives the current of its kept line, and here it enters at three points and not at two. Closes it if with replay more than half of the gain is gone that it has with every transistor evaluated (`replay=none`), or if on a circuit replay turns a gain into a loss.
3. **Why is there a gain on the steps that corners cut short?** The rule falls back to the trapezoid where a step has doubled, since its weights allow half the stiffness there. Read by `only=1` and `only=2` (third order in the shorter steps alone, in the longest alone) and `soft=0` (no trapezoid in the first step behind a corner). Closes it if the gain is `soft`'s: then that alone is the idea, without a third order.

The circuits are the nineteen of the tuning, spent already, and for 1 a resonator of its own (`tank.py`), so that `w_tank` stays unseen.

## Answers (23 December): closed by the first question, no line written, nothing judged

**1. It feeds an oscillation, and that closes it** ([log](logs/own-steps-oscillation.txt)). `t_tank` is a resonator of 24 transistors and four resistors that loses 0.17% of its swing a cycle, at 56 steps a cycle, 21 cycles:

| | Period off | Swing off, mean | Swing off, last cycle | Error, rms |
|---|---|---|---|---|
| Candidate A | 1.0e-3 | 0.08% | 0.07% | 0.72 mV |
| `third=3` | 2.3e-5 | 1.94% | 3.35% | 0.26 of A's |

- The period is 45 times nearer and the waveform four times, but the swing is what the condition above names, and it is 46 times further off in the last cycle. With replay off the digits are the same.
- It grows by 0.16% a cycle, four times what the rule feeds a lossless pair of transistors by the formula (0.036%). The resistors keep the trapezoid: a loss through a wire and the transistors that give it back are weighed differently, by a term of second order in the step. By numbers a wire with 0.4 of the resonance's admittance gives 0.17%. That this is the cause in `t_tank` is likely and not shown.
- With a coil the same: the trapezoid keeps a limiting oscillator's swing to 4e-5, third order in its transistors moves it by 0.26% at 40 steps a cycle and 1.0% at 20. The period does not gain, for the coil's own error decides it. So refusing the rule where there is a coil is needed and would be enough there; it does not cover `t_tank`.
- No cure within the idea: of the formulas from past points only a symmetric one keeps a lossless swing, and the trapezoid is the one of those that also bears losses.

**2. Replay does nothing to it** ([log](logs/own-steps-replay-and-origin.txt)). The gain is 0.505 of A's rms error with replay and with every transistor evaluated, on no circuit more than 0.001 apart, though replay leaves out 57 to 71% of the evaluations (three circuits looked at).

**3. The gain is the order's, and I was wrong about the fallback.** On the steps that corners cut short 99.0 to 100% of the transistors are on third order, and on the longest as many: where a step has doubled the bound halves, but such a step is short and its stiffness small. So the second of the four ways in the research record does not happen on these circuits.

| Third order | rms error over A's, geometric mean |
|---|---|
| in every step | 0.505 |
| in the shorter steps alone | 0.716 |
| in the longest alone | 0.923 |
| in every step, `soft=0` | 0.561 |
| nowhere, `soft` alone | 0.993 |

Logic and SRAM gain in the shorter steps, four fifths and two fifths of theirs; meshes in both. On `ring_100` either alone has more error than A, 1.39 and 1.36, and both together 0.58, so parts of A's error cancel there. On `u_feedback_chain` all of the gain is `soft`'s.

**What would reopen it:** a use where a swing that is 0.1% a cycle off does no harm, with the loops that ring found beforehand and left on the trapezoid. Time was not measured.
