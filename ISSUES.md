# Issues

Faults that are known and not mended: ours first, then others'. What the research tried and why stands in `docs/research/INDEX.md`.
What is found from 27 December 2026 on comes here and starts no work before the paper, unless it makes a published number wrong.

## Ours: a wrong voltage without a warning

A plain BSIM4 stage told at 0 V is mended since 27 December, and a wire that a leak, a shut device or a capacitor holds since 1 January 2027 (C27).
- **A floating node that Newton brings to the threshold of a transistor and not past it,** one node as well as a wire (1 January 2027): steps there halve, the last is under `reltol`, and what the transistor still gives is under `abstol`. `.nodeset v(w)=2.14` on the source of a shut pass gate: 1.771 V for 0.755; in a `.dc` downwards -0.105 V for 0.052 at the point where the transistor shuts. 5 of 600 drawn circuits with such a node, one more where it is a wire of 16 micro-ohm (`held_wires.py`, seeds 410, 481, 522, 540, 561 and 421).
- **A BSIM4 gate that leaks (`igcmod`) under a card without `pigcd`** has more than one rest, by BSIM4's own formula and in ngspice too. The card is told since 1 January 2027, and a transistor whose terminals are held starts at the right one (ST17); a sweep upwards, a run in time and a gate that another transistor drives may still stand at the other.
- **A floating gate of level 1, 2, 3, 6 or 9 with an oxide, where the slow rise of the sources comes nowhere:** its charge is then summed in one leap, 4.24 V for 4.38 beside a stage without any time (`b9 o 0 v=1.65-1.65*tanh(100*(v(x)-1.2))`). The general "no DC current reaches" is said (C14).
- **A `.hb` or `.pss` on a period that does not last, where what grows is much faster than a step and decays longer than it grows** (P25): 3 mS below zero for half a period and 1 mS above for the other, on 1 pF at 1 MHz: `vl lo 0 sin(0 1 1meg)`, `ik 0 x sin(0 1n 1meg)`, `c1 x 0 1p`, `b1 x 0 i='v(x)*1m*(-1+2*tanh(20*v(lo)))'`. A push grows by exp(1000) a period and nothing is said; on 500 pF it is told. None met among the 463 drawn answers that the check of P15 passes.
- **A `.hb` or `.pss` on a period that does not last, where many parts leave it and no two are alike** (P25): four rings at rest with sizes of their own, twelve tanks, 120 cells. Their factors lie so close that no one of them is settled, and nothing is said; three rings are told, and any number that are alike. `python3 research/hb-lasting/price.py <program> <program> unlike=0.01 name=rings` makes 120 such rings, each of which grows 1.24 times a period.
- **`psp103_nqs` and `psp104_nqs` of VerA's library** have no delay in a transient or a small signal, in silence: their `idt(x, ic)` is `ic` at every step. Only who names one in `-Dmodels` without its text meets it; as texts both are ngspice's (ML16).

- **A diode with a transit time that an `.ic` puts far forward under `uic`** (31 December): it starts with the charge of its current there. 10 V over `tt=40n` beside a coil say 7.91 V for 9.39 after 0.2 us, complete; ngspice stops. With `ic=10` on the capacitor in place of the `.ic` it is right since T21, which leaves
  named nodes alone for the sake of latches that are given on. A warning names the device since T29.

- **An `nhfet` of level 5 with `gatemod=1`, run backwards:** the currents of its two gate diodes stay at the ends they have forwards, in ngspice's C too (`hfetload.c:303` turns the channel and the capacitances round and not these). 1 mA of gate is then drawn
  at the drain for the source. In `hfet1.va`: exchange `igs` and `igd` under `inv`. Found 1 January 2027 by the test that exchanges drain and source.

## Ours: no answer, and said so

- **`.hb` of many unlike dividers on one clock** (1 January 2027): no period, and a warning that names `.pss`, which has it. Let in by parts (P34) the clock meets a fold at 0.7 of itself. Sixteen of 258 transistors fail, one alone does not.
- **A rectifier on three phases with 1 mH in each and `1N4007`s** (1 January 2027) ends as typed and not at every setting beside it: 9 of 12 a hair apart (`reltol=8e-4`, `7e-4` and `itl4=20` stop), where ngspice's steps end 12 and, held as tight by `trtol=1`, 5. The current of a diode with `rs`, whose inner node is solved by itself, hops between two values 1.9 A apart from one Newton iteration to the next. Deck: `research/sharper-steps/three-phase-rectifier.cir`.
- **A formula cannot read `time`, nor `hertz`** (31 December): "no parameter is called 'time'". ngspice 44.2 reads both in a `B` and an `E`: `b1 a 0 v=time*1e9` is a ramp of 1 V a ns. A source `pwl(0 0 1 1)` beside it, read as `v(t)`, does what `time` would.
- **`.hb` of a MEXTRAM with self-heating** (1 January 2027), `mextram_t`: refused for a charge summed along the path, which is `taun ddt(V(noi))` at a node that noise alone moves and so 0 V on every path. `mextram` has the same line and runs, by `aside` in `build/properties.zig`; the other wants its periods held against a settled transient first.
- **`.pss` on eight equal stages in a row, each of which hears the one before alone,** 1 kohm and 100 nF with a gain of 100, at 1 MHz: "failed", aloud; `.hb` has it. The updates' GMRES meets a map far from normal (P17).
- **An `.sens` at a frequency and a sweep by `.dc` beside a node that only capacitors hold** may end without an answer. `.tf`, `.sens` at rest and `.hb` have theirs since 27 December (C20), `.pss` since 1 January 2027 (P33).
- **A forward converter with a winding that gives its magnet's energy back has no `.pss`** (1 January 2027, P36; `research/period-steps/fresh.py`, "forward converter"): three coupled coils, a power MOS, three diodes, 2,800 steps a period. A nanosecond behind the switch's end a diode snaps, at another step in every round, and there a held step has no answer. Cutting that step in four and going on from there is the lead; its `.tran` settles in some 300 periods.
- **A `.pss` of a cell with two states passes over the deck's `.ic`, and the warning offers one** (1 January 2027, found beside P36, where: simulator): "give a .nodeset or .ic to choose" is right for a `.tran`; a `.pss` starts from the operating point, which only a `.nodeset` moves. Deck: `research/period-steps/battery.py`, "flip-flop divider, D by gates": its `.ic` names one state and the `.pss` gives the other, as good a period, within 6e-5 of a swing of the transient once a `.nodeset` chooses.
- **A `.tran` of a switch `S` in a converter stops after some hundreds of periods,** "time step too small" (1 January 2027, found beside P36, where: simulator, the same decks run on with fewer periods): a flyback and a resonant converter at 7.814 ms of a run with steps of 5 ns at most, a switched capacitor at the run's last instant, 0.6 ms with 0.5 ns. The first two stand just behind 2^-7 s, where the numbers of a clock become twice as coarse. Decks: `fresh.py`, "flyback without leakage" and "two-to-one switched capacitor", `.option reltol=1e-4`, 1,200 and 600 periods.
- **Coupled coils whose whole resistance is nano-ohms** (1 January 2027): no operating point, where the same coils with none have one (C23), and those with 1 micro-ohm mostly: such a coil's pivot is its ohms times the 1e-6 S by which its current is sensed, under `pivtol`. Four windings with 1n each, one on `sin(0 3.9 7k)`. Two coupled windings with `k=1`, both on sources, have none either.

- **A VBIC on a card** (`evaluate=cuda`) with a capacitance at its substrate resistance, from any start (1 January 2027): refused, by a sentence that speaks of nodes tied too tightly. The true cause: with `td=0` a node of its excess phase has nothing on the matrix's diagonal, a card scales each row by its diagonal, and no first step ends, however short. In the simulator, for the loop and a window run it. A program that chose the card goes back to the processor. Tried: such a row weighed by its largest entry and left out of the correction begins, and stops at the first edge. With `td=3p` it runs on a card. **Mended in a trial, by three lines,** not in: the first equation of the excess phase less the second in the model's text (`Ixf1 = Vxf1-Itzf`, `Qxf1 = td*(Vxf1-Vxf2/3)`), the same answer in the loop to 1e-14 V, gives that row 1 S on its diagonal; and the other row is then bound to it in one direction alone, which the factor that a card solves behind takes for no branch (`held/branches.zig`), so a row left with none there has its own diagonal. With both a card takes the loop's 220 points of a stage beside an inverter, 1.9 mV of 3 V off at the most; with the text alone it does not begin.
- **A run that no step leads on from takes minutes on a card to say so** (draw 56 of the same, a BSIM1 whose law stops ngspice 47 and our loop alike at 2.08 ps, "time step too small"): on a card it creeps on to 2.49 ps, 40,000 points and nine minutes, until SC19's look ends it aloud. In the simulator. Seen round by round (`last-faults`): every step of 1e-20 to 1e-16 s converges truly and ends short of the jump, the next one, twice as long, is over it and has ten rounds in vain, and so on; 1e-17 s an accepted step is ten times what SC19 takes for standing still. The loop has no such step that converges. Not tried: why not.
- **HICUM, Mextram and `diode_cmc` with a transit time and next to no capacitance, switched on:** they have no limiter of their own, so T20 does nothing for them. Not tried.

## Ours: slow, and by much

- **The operating point of 10,000 FinFETs of logic is most of their transient** (28 December, engine 0d8e62a7): 227 factors of some 33 M products each, 41 G instructions where the same circuit in BSIM4 takes 3 with its transient. The gates leak (`igcmod=1`), so at rest nothing parts the logic. Deck: `research/tran/finfets.py` on `logic_10k`.

- **SkyWater's transistors drawn without areas have no kernel** (1 January 2027): a chain of 100 inverters takes 14,300 instructions a transistor and point where the same with `ad`, `as`, `pd` and `ps` takes 6,700. Their junctions without a bottom and
  a side are another shape. In `bsim4va.va` the two charges could be worked out where the junction has a current (`czbs > 0.0 || SourceSatCurrent > 0.0`, four places): the kernels would take them as they are, and GlobalFoundries' cards, which have no kernel at all, would pay a few per cent.

- **Transistors that are all unlike lose most of our speed** (28 December, engine 7040abab and 230f9ee8). A geometry is part of a card, and the kernels take eight transistors of one card at a time, so a transistor with a width, an area, a stress or a `delvto`
  of its own is evaluated alone. The suite's clock tree of 666 transistors with every width off by up to 2%: 10 times the instructions (607 M, then 6,191 M; ngspice's stay at 2.5 to 2.9 G by the build), and slower than ngspice. `logic_10k` so: 35 times (2.9 G, then
  104 G, ngspice 139 to 167), because every card was priced once for each other: gone since UC1, 15.4 G are left. Ten widths shared by all cost a quarter more. Extracted layouts with an area for each transistor and Monte Carlo runs are such circuits.
  Of the 174 rows of the final measurement only tiny ones are (`hussamp`, 14 sizes on 16 transistors); from 100 transistors up none has over 0.4 sizes a transistor, and the paper says so (held-out decks were not opened for this). Decks: `spice-work/unlike`. Branch `unlike-transistors`.

- **An `.ac` of a small amplifier takes a fresh pivoted factor at its frequencies** (28 December): the op-amp of `research/sizing`, whose loop a coil of 1 GH opens, 31 thousand instructions a frequency, 19 thousand with a resistor in its place, for 17 unknowns. It is over half of a run of a search or a Monte Carlo there.

- **The clock of a transient costs some hundred instructions a step more since 31 December 2026** (T20, T22, T26: `clock.State` has `unsolved`, `patient` and `missed`, and is handed on by value). 0.6 to 0.9% in circuits of a dozen unknowns (`typed.found`, `rc.tran`, `one_transistor.tran`), nothing in others. To be looked at with the assembly of `propose` and `verdict` in hand; no answer depends on it.

## Ours: open questions

- **A transient behind an ideal transmission line takes too few steps, by the look of the record:** `logic_1k_line` (coverage deck) is 0.53% rms off for ngspice's 0.09%, in 423 points for 5,723; at tight tolerances the two agree. It makes the circuit count as lost in `research/final/results.md`. That the steps are the cause is not proved.
- **`buck_converter`, held out: one node's swing is 36% off** the careful run's, ngspice's 8%, though its rms is 10.0% for our 2.7. Lost in `research/final/results.md`; the deck was not opened.
- **The command as typed is slower than with `threads=4`** on `logic_10k` (0.185 s for 0.155), `drawn_10k`, `drawn_10k_2ns`, `pll_settled` and `pll` (final measurement, 28 December). Nobody has looked why.
- **`.sens` at such a gate is the slope from the point, as `.ac` is, and no difference of two operating points:** those are two slow rises, 0.823 for 0.855 in one drawn circuit. The guide does not say so.
- **`.ac` beside a floating gate of level 2 or 3** is 1 to 13% from ngspice 47's in 5 of 200 drawn circuits, before the mend of C14 as after it. Nobody has looked.
- **`pc_frame.op` is no line of the ledger,** though it alone shows whether the rise of C14 arrives: once it did not, at twice the instructions, and no test was red.
- **Six more rows of the ledger look stale:** `r5-run-R9` (spin, then yield: `src/base/exec/flag.zig`), `r5-pending` (`src/device/assembly/replay.zig`), `WIN`, `ES-G5` and `ES-M5` (the card's window, TW12) say `planned`; `D-F5` says `built` and is given up. Found by name, not read through; three others were mended on 28 December.
- **HiSIM2:** the charge of the overlap, and the drain's behind a series resistance, are up to 1.4 and 6% from ngspice's older release.
- **An array of LC oscillators, or of any cells with a coil, does not fold:** a coil has no multiplier, so each stays apart and its nodes with it (FO1). It would take a coil of its value over the number of equal ones, and each one's share of the current told back. Nobody builds it now.
- **`inoise_spectrum` is `inf` and `inoise_total` `inf` or `-nan` where the output does not feel the source;** ngspice takes a gain of 1e-20 at the least and gives a large number.
- **Mended on 30 December 2026, told because it was a wrong solve without a word: a card's solve read lost digits as solved.** Since 073cee1c (24 December), the first path of a card in the core. The length of a new direction was the difference of two squares; where nothing was left of it, zero read as an exact answer, and the solve ended with the residual of the front step whole. Newton's test could then pass
  an update that was small because it was wrong, and a point off its answer would have been published. Seen in a circuit of eight BSIM4, a PSP103 and a diode that conducts, by its steps; no deck is known to have been told wrong, and those of the campaign keep their bytes. Mended in cc551c71 by a second pass where the digits are lost (`again` in `src/analysis/window/card/solve.zig`);
  "beside a card the host evaluates what has no image" in `tests/card_window.zig` is red without it, as is the case that the devices' conductance past 1e6 siemens hides when both are taken out.
- **A PLL on a card is slow and nothing foretells it:** `pll_1k` takes 1.5 steps a round where a layout takes over three, for its solves end only over a few steps at once. The answer is right (TW13). `evaluate=cpu` is the way; the choice of `circuit-spice` keeps it off by its line of 0.8 alone.
- **`astar=0` on a MESA card** is refused; ngspice runs it (`tests/mesa/mesa.cir`).
- **A deck that asks many cells against what drives them keeps others from being heeded** (C22): the turn may take a twentieth of the climb's iterations, and 474 of 2,082 cells whose sides were drawn by dice would need more. `climb_part` in `src/analysis/operating_point/heeded.zig`; `research/cell-starts/KILL.md`, section 2.
- **A memory of equal halves that nobody names is decided by rounding, without a word:** `tunnel_sram_1k` without its nodesets, 160 cells on one side; ngspice 47 has them on the same.

## ngspice 47 has three faults that 44.2 and 45 have not

It is the oracle of most of our judges, so whoever finds it alone against all others looks here first. Found by the conformance suite in four programs (`research/four/README.md`, 27 December 2026).

- **A capacitor by formula with `m=2`** gives tens of thousands of volts, 66,000 for 0.763 by hand, in silence (`tran/behavioural_capacitor`).
- **The slope of `x^y`, `y` a voltage, has the wrong sign at a negative `x`,** in silence (`multi_analysis/bsource_power_ngspice`).
- **gf180's MIM capacitor** stops its reader.

In every release: its small signal is not the slope of its own `.dc` curve for a bipolar with `IRB` or `RBM`, nor for a BSIM4 with `VTL`, by 1 to 12%.

## OpenVAF-reloaded loses a term of a formula

`c*(k*x + y)` gives 0 where `c*k` is 1 and `y` is 0, or may be 0 on one way through the text. Not reported to its makers (the owner, 27 December 2026).

- **Smallest text:** `b = 0.0; I(p, n) <+ 0.5 * (2.0 * a + b);` gives 0 in place of `a`. A module of 17 lines that shows it, and what does and does not bring it out:
  `research/rivals/openvaf_zero_term.txt`.
- **Seen in** openvaf-r as it comes with VACASK b2c1551 and in 24.0.2 and 24.0.2mob as Nix packages them, at every level of optimization.
- **Whom it touches:** nobody who runs `circuit-spice`, for VerA translates our models and reads the line right. It touches our judges: ngspice loads our `.va` files through openvaf-r. The
  construct stands in three of the 47 files that it takes, HiSIM2, HiSIM_HV and HiSIM_SOI, and no fixture is judged by one of those.
- **What to do:** where openvaf-r and VerA agree, all is well. Where they part, work out the line by hand first. Written the other way round, `(2.0 * a + b) / 2.0`, both read it right.

## Leads of speed from leaving one piece out, 29 December 2026

Measured on 7040abab (`research/leave-one-out/README.md`), so first again on the `main` of the day. None is begun.
- **The trial of the torn mesh** takes 6% of `grid_ac_1k.ac` and tears nothing. Not looked into: which count could spare it.
- **A step's first guess on the line** costs `logic_10k_awake` 14%, `sram_10k` 11% and `ring_10k` 5% on one core. Not looked into: why.
- **Replay's budget** costs `filter_bank_1k` 20% and has three times the error that ngspice's own test leaves there.

## Three trials of the ledger no longer find their text

30 December 2026, on d73698ca: `research/audit/trial.py` 12 (huge pages), 26 (tied nodes) and 33 (tables only listed) stop with "is not there", so nothing shows whether the ledger still sees these three go. `check.py` holds a trial by its row's name alone and does not look for its text.

## Small things, measured and left

- **The clock of a transient costs some hundred instructions a step more since 31 December 2026** (T20, T22, T26: `clock.State` has `unsolved`, `patient` and `missed`, and is handed on by value). 0.6 to 0.9% in circuits of a dozen unknowns (`typed.found`, `rc.tran`, `one_transistor.tran`), nothing in others. To be looked at with the assembly of `propose` and `verdict` in hand; no answer depends on it.
- **`zig build hotpath` fails now and then on a machine at work** (1 January 2027, found beside C26): `faults/mesh/pnoise`, `faults/chain/pnoise` or `faults/chain/tnoise`, one to three page faults in a run after the first. Counted in turns on two programs, 15 of 240 processes had one, 9 of 120 with that change and 6 of 120 without it; neither circuit has a bipolar. Run the gate again before you look for a cause.
- **A `.pz` of a VBIC without `td` has a pole and a zero too many, at -5e62 and -4e63 rad/s,** where ngspice 47 has none and both agree on every other root to 1e-5 (a stage of 1k with the card of `multi_analysis/device_vbic_ce_amp.sp` of the corpus, its `td` left out; found 1 January 2027 beside PZ2, and so since before). A capacitance of some 1e-70 F inside the transistor is taken for one. It changes no other root.
