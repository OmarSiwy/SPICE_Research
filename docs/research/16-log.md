# Log: what was tried on which day

One line a trial, taken or not, with where its numbers stand; the reasons are in the verdicts. It is for the question "did we ever try that, and when", and for what has no row of its own. Newest first. Whoever ends a trial adds its line in the same commit; a decision made in a message is one too, and whoever makes it writes the line that day.
The words: **in** (built, in `main`), **out** (measured and not taken), **fault** (something of ours or of another program was wrong), **open** (a lead with a number, not built), **measured** (a number worth finding again). A branch is named where `main` has not the thing yet.

## 25 December 2026

### Decided on 25 December, and leads with a number

| What | Result | Where |
|---|---|---|
| measured: where the card's waiting on `layout_rw` goes | RTX 3070, each launch waited for: transistors 17.5 of 47.7 s, held products 13.3, an application 4.7 ms; one thread walks 3,289 entries of a row of 98,652; the model for the H100 is 24% over its log; branch `card-wait` | `research/campaign/card/wait` |
| out: a looser stop for the card's solves | 5,050 and 4,594 applications for 5,505, but 596 and 645 rounds for 525, up to 1.1e-3 V away; by the update still missing at most 3.6% fewer, read from one run, so its own run was not spent; branch `card-wait` | card-stop |
| out: the basis of the card's GMRES in f32 | over three stops close together 1.030 of the applications, where 1.02 was the line, and 17.7 inverses for 8.3; its time not measured; branch `card-wait` | card-f32-basis |
| measured: how far one count on `layout_rw` can be trusted | the same program at stops of 0.98e-3, 1e-3 and 1.02e-3: 5,241, 5,016 and 5,307 applications, 533, 542 and 527 rounds, 8, 9 and 8 inverses; under some 6% one run tells nothing | `research/campaign/card/wait` |
| open: held products a thread an entry | 1,044 us an application for 1,457 with the long rows cut, in a bench, alone: some 2 s of 47.5 on the RTX 3070 and 0.6 to 1.0 on an H100 (estimates); 60 to 80 lines; branch `card-wait` | card-slices |
| out: sleeping transistors skipped on a card | 59% are awake over the whole of `layout_rw` at 12 steps, by 1 uV, where half was the line; 25% by 0.1 mV; the CPU's own rule not counted at 12 steps; branch `card-wait` | card-asleep |
| open: a shorter index for the longest rows of a held inverse | the longest 1,000 rows hold 68% of its entries, 4.6 neighbours to a run; not priced; branch `card-wait` | `research/campaign/card/wait` |
| in: operating points that time would not hold are told, never pushed, by the sign of each strongly coupled cell's determinant at two shifts | 6 and 1,024 cells of `mem_plus`, 250 of `latches_1k`, 1 of `mcnc_latch`, 1 of a layout, each as an eigensolver or the nodes' levels have it; silent on 117 points, rings and LC oscillators among them; at most one iteration of the climb or a twentieth; 199 lines where 120 was the line | C15, `research/balanced` |
| for the coverage table: `mcnc_latch` starts between its states, in ngspice 47 at the same volts to seven digits | which way it falls is rounding, so its row compares two chances; a `.nodeset` would make it a test | C15 |
| open: an operating point from which a pair of roots grows and swings could say "it oscillates" | no sign turns there; two rings, a VCO and a Colpitts have such pairs | C15 |
| out: a random push and four time steps at five lengths; counting pivots that turn; the whole determinant's sign | false alarms on every point that holds, twice; equal cells cancel | C15, `research/balanced` |
| in: a transient's operating point that holds nodes at given volts, `.ic` without `uic` | an RC and two of SkyWater's cells let go: ngspice 47's own points, within 5.9e-12 V | C16 |
| out: those nodes where they rest | the same as ngspice at one voltage, which is all that was asked at first; under current up to 0.34 V off, and `soi_ring` 0.90 V for 0.0014 before; a gate was about to take it | DN5 |
| out: every filter of every model at rest under `uic` | VBIC's delay and HICUM's start at zero in ngspice, and ours lie within 0.1 and 1.8 mV of it as they are | DN5 |
| out: the settling's steps committed alone | three lines closed 33 mV against an oracle that was itself one leap; against the slow rise 21 mV off for 12 | C14 |
| open: `logic_1k_psp` stops, in both programs | the core after 25,706 iterations and 3,872 steps, ngspice 47 with "Timestep too small" at 35.6 ps; PSP's charge at a corner, perhaps | the coverage table |
| open: the size of each rise from the charge's own error, as a transient's step is | a sixteenth a step leaves 0.08 mV with 1 pF behind the inverter, 0.6 to 1.1 with 1 fF | C14 |
| out: the held climb before the settling from zero | `caravel_clocking_use` stood on a balanced memory cell that fell after 18 ns | C14 |
| out: sources raised over 10 ns, 100 iterations for the first step | `smult20` does not arrive | C14, branch `settling` |
| out: an inner node's terminal under `uic` taken from the model's own collapse | it names the nodes of most models, but VBIC collapses none of its resistances and Mextram's defaults are not zero; read from the conductances at zero volts, with the collapse as the oracle of the test, every node of every model of the build | DN5 |
| out: a node to be held refused wherever a source or a coil lies on it | half the decks say `.ic v(vdd)=1.8` beside the source of 1.8 V, and every LC tank has a coil; dropped at the same volts, refused at others with both, and a coil that leads to no source is no obstacle | C16 |
| measured: ngspice's excess phase is a backward Euler step | 2.2 mV off its own limit at steps of 1 ps, 0.33 at 0.1, 0.07 at 0.02, with TF of 10 ps and PTF of 30 degrees; ours, a trapezoid, 0.05 mV at 1 ps; so a test against it needs its refined numbers | DN5 |
| open: a latch of ideal sources given by formula stands between its states unseen | its gain is in rows without a conductance beside it; the guide says so | C15 |
| open: an exact factor's two triangular solves on several workers | with the kept factors the solve of IBM's transient grid takes 23.6 s on one worker and 19.8 on four, the held way 40.2 and 23.1; if it scaled, the kept factors would meet the line they missed; what the factor's shape allows (levels, the longest chain) comes before any code | held-lasting, ES-C5 |
| open: one E or F source beside ten thousand transistors | sends the whole circuit the exact way: `logic_10k` 5.67 times on one worker and 4.96 on four, `drawn_10k` 2.39 and 2.29, F the same, alone; being mended, 1.05 asked; branch `controlled` | `research/kernels/logs/controlled.txt` |
| out: a border around the held factor for such a source | a solve more for each new factor and dense vectors beside it; the source leaves by elimination with weights instead, as an ideal source does; by reading, not by a run; branch `controlled` | SO13 |
| open: the first block of memory on small pages | one page of 2 MB is cleared whole at the first touch, 57 to 100 us of the 150 to 250 a first run of a small circuit loses, and 17 of the 23 rows we lose take ngspice under 10 ms; branch `first-page` | `src/run/memory.zig` |
| open: kernels for MOS1, MOS2 and MOS3 | most rows over 0.1 s under 3 times are these levels: `add32` 1.58, `sram` 1.52, `sqrt` 1.40, `jge` 1.06, `mux8` 1.06, `cram` 0.93, `ab_integ` 0.80; MOS1 and MOS3 give today's currents to 1e-14 on 2,000 random cards each; branch `kernels-old-levels` | kernel-old-mos there |
| open: `soi_ring` 1.10, `charge_pump` 1.56, `crystal_oscillator` 1.40 | the rows over 0.1 s under 3 times that are no old MOS level; not profiled | `research/coverage` |
| open: four workers bring 2.3 times | `logic_10k` 318 to 138 ms, `drawn_10k` 1,185 to 511; where the other 1.7 goes is not measured | `research/coverage` |
| open: BSIM3 in time | 1.7 to 2 times BSIM4 a point where all transistors switch, 4.8 times where most are quiet, for only BSIM4's are replayed; no kernel; still 1.2 to 1.3 times faster than ngspice's own | M18 |
| open: Monte Carlo's runs side by side | they go one after another: 1,000 transistors at rest 0.73 s the first and 0.38 each further, so 1,000 runs some 6 minutes with most cores idle; after `K` and `U` | NL23 |
| open: 200 coupled coils | 3,429 couplings 0.26 s for ngspice's 0.31 and 1,629 in 100 coils 0.34 for 0.15, no clock alone; beside transistors they send the circuit the exact way, as an F does | NL24 |
| fault of ngspice 47: level 2 with VMAX and a GAMMA of 0, given or for want of NSUB | a quartic becomes a quadratic and rounding picks the law: of 70 gate voltages 37 with the velocity limit, 26 without, 7 NaN; ours threw the same coin. Decided: the closed form, M13's third kind; branch `kernels-old-levels` | M13 |
| measured: where a night of six agents went | of 69 agent-hours 10% thinking and writing, 54% waiting for builds, tests and timings, 29% at rest; the gate held the machine 8.4 of 12 hours, 40 minutes a merge, 2.5 hours of it for six that failed or were stopped; one change of a model 10 to 17 minutes for every later build. Decided: the gate's steps side by side, short jobs in a lane of their own, GitHub's gate before an offer | `tools/desk` |
| decided: GitHub holds `main` alone | 465 branches taken away on the 24th, 89 on the 25th, each kept in the tag `archive-branches-2026-12-25`; the checks `model` and `testbed` run by hand, for they build the transistor of 22 December | `tools/desk/ci.sh` |
| decided: `opamp_741` and the other held-out circuits stay closed | a question about its cards was asked and taken back; a circuit once looked into judges nothing any more | `research/coverage/circuits.tsv` |
| fault: an assertion judged a clock | the calibration died in a test while `timed.sh all` held the machine; a laptop that sleeps does the same to a user. Decided: measured once more, then an error | `src/advise/reference.zig` |
| measured: `layout_rw`, a write and a read of 162,890 extracted transistors, on an H100 | **20.6 s**, 21.8 in a process's first run, for 136 s on four cores of the desk and 56.2 on its RTX 3070; its line was 34; every row the RTX 3070's to the bit. Its own host was not timed on it: some 65 s on 8 cores by the short deck's ratio, an estimate | `research/campaign/card/core/paid` |
| measured: `layout_100k`, the first 300 ps, on the same H100 | 6.7 s, and its host alone 3.8 on 8 cores: a card loses 78 steps | the same |
| fault: my price of a card's work, missed upwards, and of its host, missed downwards | the card 11.4 s for 4.6 to 9.5, the host's 14 inverses 7.6 for 10.2 to 25.4; the sum held. Work was priced by the two memories' ratio, and most of it waits for loads | `research/campaign/card/core/README.md`, section 11 |
| open: rows of a held inverse longer than a group's 32 pieces | rows of up to 99,798 entries give pieces of 3,300 that one thread walks: 779 us a launch for the 326 of the same product by columns, 5.9 s of 56 on an RTX 3070, 2.5 to 3.7 of 21 on an H100 | card-long-rows |
| measured: transistors asleep on `layout_rw` | the CPU evaluates 26.6% of them, a card all: 18.1 s of double precision on an RTX 3070, 1.1 on an H100 | card-asleep |
| out: an inverse made on the host while the card goes on behind the worn one | by arithmetic: 0.6 s of making is 7 rounds here and 25 on an H100, each with 15 to 20 applications too many: nothing gained, or lost | the same report, section 11 |
| fault: two mends of one fault met in one merge | two agents had each set SkyWater's bench to 30 degrees, each right; together the deck was not the one whose answers were kept, and a gate was stopped for it | lesson 40 |

### Faults, ours and others'

| What | Result | Where |
|---|---|---|
| fault of ngspice: an `.ic` on a node that a source holds is taken without a word | the node keeps the source's volts and the source carries 5e9 A for half a volt | C16 |
| fault: under `uic` the nodes inside a device started at 0 V, wherever its terminals stood | of 22 kinds 10 took no step and 5 moved by up to 2.0 V, said to be complete; the kits' plain transistors by 0.65 to 1.8 V, alone and in pairs all six | DN5, [`given_start.py`](../../research/models/given_start.py) |
| fault: under `uic` a bipolar's excess phase (PTF) and JFET2's traps started empty, in ngspice at rest | up to 0.76 V at the collector with TF of 100 ps and PTF of 30 degrees, 20 mV for the traps; the nodes hold the distance from rest since: 2.2 mV, which is ngspice's own step, and 5 uV | DN5 |
| fault of ngspice 47: under `uic` a bipolar's substrate junction starts at 0 V whatever its nodes have | a collector given 2 V is at 1.05 V a picosecond later; VBIC too | DN5 |
| fault of ngspice 47: a transient operating point that is no solution, and called one | `pc_frame`: 4,581 of 6,486 nodes off balance by over 1 pA, up to 6.4 uA, 269 of them over 1 V from the point that balances; `dac`: 900 of 1,092, up to 0.83 uA | C14, `research/vs-ngspice/currents_at.py` |
| fault: one stray wire between two capacitors kept a circuit from its operating point | `smult20`, 11,559 transistors, 6.7 s now on four cores beside others' work, ngspice 47 none when stopped at 170 s (clock ran through a halt, perhaps); `pc_frame` 9.6 s for ngspice's 84, `dac` 0.66 for 7.6 | C14 |
| fault: a floating gate whose charge is summed along the path stood 12 mV off | 0.08 mV now, the sources raised by shares; ngspice 47 itself has 1.1658 V with sources that jump, 1.1447 raised, 1.1577 by `.op` | C14 |
| fault, on the way: a coupling that goes one way taken for a resistance | with excess phase on a bipolar's inner collector started at its substrate; found by the table of every model, not by 22 kinds conducting; a tie conducts both ways since | DN5 |
| out: the time a run will take, told after its first second by the pace so far | 8 of 17 tellings on unseen circuits within 1.5 times where 9 of 10 were asked, the worst 145 times too long, from a start by `uic`; judged on `layout_100k`, `sqrt`, `pchip`, `mem_plus` and, for ten times their time, `logic_10k_mos1`, `jge`, `add20`, `mux8`, `ecl_chain_1k`, one thread and four; `chip2`, `power_grid_ibm_tran`, `ram2k` not run; open: a floor by the widest step; branch `forecast-progress` | FC15 |
| in: BSIM3's charges and its bins | SkyWater's four memory transistors within 2e-4 of ngspice 47, a cell written and read to ten digits, random cards at 3.2.4 and 3.2.2 0 of 335 off; before, no `.tran` or `.ac` ran with a BSIM3; branch `bsim3-charges` | M18 |
| fault of ngspice 47: BSIM3 of 3.2 and 3.2.2 loses junction capacitance at every analysis of a run | the temperature's factor goes into the card's own value each time; 10 to 13% of `cbb` after 102 points of SkyWater's memory transistors | M18, `b3v32temp.c:116` |
| fault of ngspice 47: BSIM3 of version 3.1 | `gmin` twice at the bulk, the ionised current out of the source, a sidewall for the first transistor alone; branch `bsim3-charges` | M18, `b3v1ld.c` |
| in: a BSIM4 card under 4.8 is told what its version takes otherwise | 39 names that part ngspice's 4.5, 4.6 or 4.7 from its 4.8; silent on the eight cards of SkyWater and gf180, whose versions agree within 0.6% at rest; branch `bsim4-versions` | M14 |
| fault: a test's card without the six zeros of its fixture's | BSIM3's noise 0.9% under ngspice's at 1 GHz once the model had overlap and junction charges; with the same card 2e-7; branch `bsim3-charges` | `tests/device_noise.zig` |
| fault: `FORWARD` twice in one fixture script after two branches met, the second won | the junctions of BSIM1 and BSIM2 checked at 3 biases for 24; all 24 agree; branch `bsim3-charges` | `tests/fixtures/ngspice_defaults.py` |
| measured: ngspice's small signal of BSIM3 at `capmod` 0 and 3 is not the slope of its charges | up to 2.5% of the bulk's current; its own ramp in time agrees with ours; branch `bsim3-charges` | M18 |
| fault: a bipolar's C2 and C4 were parameters of their own | second names of ISE and ISC in C: of two on a card the later holds; 14 of 60 wrong cards; branch `cards-bipolar` | M13, `models/gummel_poon.va` |
| in: the bipolar's epitaxial layer and its junctions' own currents | 7 of 851 random cards off, the five looked at by ngspice's own stopping short; no card at hand asks for them; branch `cards-bipolar` | M13 |
| fault of ngspice 47: a bipolar's base-collector current times its area twice, ISS at a temperature by NR, the epitaxial layer's slope and area | 173 of 400 random cards against 24 by its head, which mended all three; branch `cards-bipolar` | M13, c071439 |
| fault, open: BSIM4 never reads `vbx` | 0.29 of the current in weak inversion; found by random cards, handed to its owner; branch `cards-bipolar` | M13, [the list](../../research/models/logs/cards-bsim4va.txt) |
| measured: BSIM4's versions, one set of equations for all | on SkyWater's and PTM's cards nothing at rest, under 1e-3 at 1 MHz; on random cards at 4.5 157 of 400 over 1% | M13, NL10 |
| fault: a VBIC transistor with four nodes heated itself | 27.6 mA for 18.7 at RTH of 300, complete and silent; ngspice heats one that names its temperature as a fifth node; both transistors of Infineon's file give RTH; branch `cards-bipolar` | M13, `tests/frontend/root.zig` |
| fault: VBIC's resistances of 0 were a milliohm, its GMIN counted by area and copies | red and green in the fixture `vbic_bare`, `vbic_leakage`; branch `cards-bipolar` | M13, `models/vbic13_4t.va` |
| fault: a VBIC's junctions were straight lines from 1 A on | 7% too little at 1.7 A of collector current, complete and silent; found where a random card's parasitic transistor opens; branch `cards-bipolar` | M13, `models/vbic13_4t.va` |
| fault: at vds of exactly 0 rounding chose the slope of the saturation voltage | 2.7% of a conductance and of the wafer's capacitance in both SOI models, the whole of it in BSIM3; branches `cards-bipolar`, `bsim3-charges` | M13, `tests/models.zig` |
| in: random cards that start from a kit's own | a third of its values moved by up to 30%, each with its length and width versions; a base moved alone left ngspice without an answer for half of them; branch `cards-bipolar` | [how to compare](../TESTING.md) |
| measured: two finds read under the wrong name | BSIM4 cards 47 and 314 were off with the drain below the source alone and were filed as binning. The table names the corner of the grid now | M13 |
| fault of ngspice 47 and its head: the leakage of an SOI transistor's body | only the first transistor of each size gets it: two equal ones in one deck differ by 1.9% under threshold. All 167 cards of `b3soidd` looked off by it; branch `cards-bipolar` | M13, `b3soiddtemp.c` |
| fault of ngspice 47 and its head: `xdif` of a BSIM3SOI card is stored as `xbjt` | seen where TNOM is not the circuit's temperature; branch `cards-bipolar` | M13, `b3soidd.c` |
| measured: ngspice's small signal of the SOI models is not the slope of its charges | 35 of 172 cards off by it, 2 by a ramp in time of the same ngspice; branch `cards-bipolar` | M13, [the cards](../../research/models/logs/cards-b3soifd.txt) |
| fault: a clamp that kept a value and dropped its slope | `b3soifd` and `b3soidd` with `capmod=3`, drain and source on one node: the wafer's capacitance 5 to 7% off; branch `cards-bipolar` | M13, `tests/models.zig` |
| fault: `paramchk=1` corrected nothing in BSIM3 and the SOI models | A2 over 1; found from Berkeley's own cards, no kit at hand has it; branch `cards-bipolar` | M13 |
| measured: a test that compared nothing | a suite skips a model that is not in the build, and `gummel_poon` is not in the default one: green, and no card looked at. Count what was compared | M13 |
| What | Result | Where |
|---|---|---|
| in: one solve a step behind a held factor in a linear circuit | IBM's transient grid, alone: 37.6 to 31.0 s on four workers, 61.2 to 50.1 on one; the solve 0.82 and 0.81 where 0.85 was allowed | SC16, held-single-solve |
| out: an exact factor kept for a length of step that lasts | behind the line above the solve 0.59 on one worker and 0.86 on four, where 0.6 was the most: its solve is serial; the day before, on a busy machine, it had read 0.45 on both | held-lasting |
| in, its line missed: the current of a source between two nodes paired with its node in the pivot sequence | an ammeter in every drain, over the deck without: 2.27 to 1.14 beside a controlled source, 1.18 to 1.17 and 1.09 to 1.08 without one, where 1.05 was asked; ngspice 47 pays 1.18 and the same 5.6% of iterations | SO13, lin-paired-sources |
| open: the two nodes of an ammeter one from the assembly on, its current read from a residual | would take most of the 1.14 to 1.17 left; its price is a second numbering in the assembly, and that the current is no longer tested, which ngspice tests and pays 1.18 for | SO13 |
| out: the same sources out of the matrix as in a linear circuit | 1.16 on the plain deck, 2.26 beside a controlled source | SO13, lin-sources-out-of-transistors |
| in: a linear circuit at rest is ordered once and not twice | `ibmpg6` 5.53 to 4.61 s and a grid of a million nodes 9.22 to 8.66, one core, alone; lines 0.85 and 1.00 of the run, 0.833 and 0.940 | SO2, lin-order-once |
| in: the planner's choice of a card is gone with what no simulation reaches; a card runs where a plan names it, or is refused | FC6 (a card nobody measured is never picked) has nothing left to say, a calibration names the processor and its cores alone (FC8); 741 lines fewer in `src/` | G9, TW12 |
| measured: what the eleven mends of BSIM4 cost on 10,000 transistors as drawn, one core, forty turns | about 1%, 0 to 2, cause not found: the same instructions to 6 in 100,000 | M14, `research/kernels/logs/bsim4-cards-clock.txt` |
| in: `ab.py` runs A's own copy in the same turns and says when it is not within 0.005 of A | two ALONE runs of 1.044 and 1.042 on `drawn_10k` with the same instructions, then 0.991, 1.011 and 1.0045 with the copy at 0.997, 0.990 and 0.986 | lesson 38, `research/audit/ab.py` |
| fault: thirteen causes more in our BSIM4, by random cards and by every assignment of `b4temp.c` and `b4ld.c` beside the file's | 0.2% to 90% of a current on a card that meets one, 5e-6 after; no card of either kit and no deck does; a memory of GlobalFoundries has 554 transistors of 6,349 whose drain did not conduct forward, their charge right | M14, `research/models/assignments.py` |
| fault: BSIM4 with the drain below the source took the ionised current from the drain and not the source | all 200 cards of gf180 and 6,341 of SkyWater's 6,482, up to 8.3% of the drain's current; no kit bench drives a transistor so | M14, lesson 36 |
| in: a skipped test fails where every model is in the build | 21 skip lines in 10 files, all but one for a model that is not built; five places left single cards out and stayed green. Built with `-Dmodels=all` no suite skips; in the default build 24 tests do, by name; branch `skipped-is-red` | `tests/runner.zig`, the argument `every-model` |
| fault: a VBIC transistor with four nodes heated itself | 27.6 mA for 18.7 at RTH of 300, complete and silent; ngspice heats one that names its temperature as a fifth node. Of nine models that can heat themselves no other parts from ngspice in silence; branch `vbic-cold` | M13, `tests/frontend/root.zig` |
| fault: BSIM4 with the drain below the source took the ionised current from the drain and not the source | all 200 cards of gf180 and 6,341 of SkyWater's 6,482, up to 8.3% of the drain's current; no kit bench drives a transistor so | M14, lesson 35 |
| in: formulas (`bsource`, three models) in the default build | a cold `zig build test` 219.2 and 218.8 s with them, 212.4 and 214.7 without; ten seconds more was the line | NL19 |
| measured: FinFETs against ngspice 47 in the same quiet run, one core, two pairs | 1,000 transistors 4.34 s for 4.98 and 5.06; 4,000 transistors 17.9 s for 27.5 and 26.2 | M16 |

## 24 December 2026

### Speed

| What | Result | Where |
|---|---|---|
| in: kernels for BSIM-CMG on ASAP7's cards, five shapes | 1,000 transistors 0.40 s on one core from 4.6, ngspice 47 5.2; 4,000 1.79 for 28.4 (quiet); 380 ns an evaluation, 3,310 operations where 1,996 had been counted | VK16 |
| measured: what an evaluation of BSIM-CMG consists of, quiet | 3,690 ns with all 20 partials, 2,640 without the temperature's two, 2,390 without the 13 this card does not use, 1,750 the values alone; no noise in it | `research/finfet/README.md` |
| out: leaving out the partials nobody reads, as a second body a model | 3.1 s at best for 1,000 transistors where the line was 1.7 | VK16 |
| out: the HEMTs' partials completed, with a step bound of their own | missed: three of six circuits never reach today's error, for the print step bounds the steps and `trtol` does not | `research/partials/README.md` |
| in: the MESFETs' and HEMTs' partials complete, at ngspice's error | 40 pairs a circuit: 0.96 to 1.03 of ngspice's error, 0.47 to 1.01 of the iterations before; `ab.py`, alone on its cores: 0.59 of the time on 200 HEMT inverters, 0.67 to 0.83 on three small HEMT circuits, 1.02 on two of MESFETs | M19; `research/partials/README.md` |
| fault of ngspice 47, and of a comparison here: it does not solve its own HEMT inverter | outputs at -0.28 V under a supply of 2 V, nothing switches; its head is right; the 0.38 and 0.24 s and the 1,371 evaluations given for it were of that | M17 |
| in: a card's rounds in the core, `evaluate=cuda` | an RTX 3070 over four cores: 0.80 and 0.77 of the time on two layouts, 1.33 to 1.45 on `logic_10k`; an H100 0.40, 0.34, 0.83 to 0.93 | TW12, cg-couple |
| in: a card's held inverses made again when they wear out | an extracted memory of 162,890 transistors that switches: 757 to 119 rounds and solves 253 to 12 s on its first 3.5 ns; a word written and read back, 1,015 steps, 56.2 s for four cores' 148 in the same quiet run, 136 in another | TW12, card-renew |
| out: each transistor's own conductance at such a renewal | first taken for the cure, and it was not: 5,178 applications for 5,042 with the card's means, as at the start; from the start on 1.19 and 1.25 times the applications on two layouts | card-renew |
| measured: what making the inverses counts for in the rule that renews them | 25 (the CPU's), 100, 200, 400 and 1,000 applications: 15, 16, 10, 10 and 10 inverses; 200 taken, 1,000 doubles the applications | [card report](../../research/campaign/card/core/README.md) |
| in: a held inverse's column numbers past 65,536, the upper half once a piece | 6 bytes an entry at any width; 1.007, 1.010, 1.004 and 0.998 of the time on four circuits under it | card-upper |
| measured: `layout_100k`, 162,890 transistors, 300 ps, 78 steps | alone on the machine: one core 16.0 s, four 7.9, the RTX 3070 11.3, of which the host making five inverses 4.8, the plan and the symbolic step 1.9, the tables 0.45: a short run does not earn them | [card report](../../research/campaign/card/core/README.md) |
| measured: an inverse on 1, 4, 8 and 16 cores of the host | 2.17, 0.93, 0.71 and 0.62 s: inverting falls with every core, the factor stops at four | [card report](../../research/campaign/card/core/README.md) |
| out: a thinner factor for the inverses | cut at 1e-4 and 1e-3 for 1e-5: 0.75 and 0.3 s for 1.05, but 1.11 and 1.46 times the applications on `layout_100k`, 1.07 and 1.62 on `digital_pll_use` | [card report](../../research/campaign/card/core/README.md) |
| out: fewer lengths of step with an inverse | 16 apart, one for all, one only after 24 uses: 1.9, 2.7 and 1.3 times the applications | [card report](../../research/campaign/card/core/README.md) |
| out: a held inverse row by row, each row a small solve | by a count: 10,000 rows of over 128 entries hold 6.0 of its 7.3 million | card-sweeps |
| open: the held factor improved on the card | priced at 0.1 s an inverse on an RTX 3070 and 0.02 on an H100 for the host's 0.9; after the H100 run | card-sweeps |
| open: a circuit with stray nodes held from the start, not after every rung has failed | `digital_pll` 1.1 s on four cores, some 300 iterations of it on rungs that a singular matrix cannot climb; the held climb takes 73, so 0.2 s by estimate; it may end on a balanced cell (C15) | C14 |
| out: the held climb after the failed rungs | `digital_pll` 1.7 and 1.9 s against 1.7 and 2.0: the rungs are the cost. A 122 s in a trial's file was a halted run, no time | C14 |
| open: a renewed factor improved in place by sweeps, for a card | counted on `layout_rw`: two sweeps 1.025 times the applications, one 1.073, three and five 1.18 and 1.20; unscaled they diverge; they spare 6 of 11 inverses; branch `card-sweeps-trial` | card-sweeps |
| out: sixteen steps at once on a large layout | `layout_rw` on an RTX 3070: 471 rounds for 525, 7,490 evaluations for 6,289, 114 s for 91 beside the same other work | TW12 |
| out: a renewed factor improved in place by sweeps, for a card | counted on `layout_rw`: two sweeps 1.025 times the applications, one 1.073, three and five 1.18 and 1.20, which nothing explains; unscaled they diverge; they spare 6 of 11 inverses; branch `card-sweeps-trial` | card-sweeps |
| in: 0 V branches of a card cost no unknown, to ground neither | 1,000 transistors of ASAP7 18.6 to 4.3 s on one core (ngspice 47: 5.5 for 4.8 in pairs), 15.3 to 1.15 on four; DIODE_CMC 9 unknowns inside to 3, MEXTRAM 14 to 10 | M16, core-zero-branches |
| in, its line missed: a replayed run told by the share of its transistors awake | thirty unseen decks: 29 of 60 tellings within 1.5 times where 54 were asked; `kinds` 129 of 150 for 104; large circuits that replay 0.93 of the time on one thread for 0.52; branch `forecast-replay` | FC14, forecast-awake |
| out: a middle told on a first day | a range alone where no run is logged, 5 to 12 times wide; branch `forecast-replay` | FC14 |
| in: a MESFET's or HEMT's resistance of 0 is no node | 200 HEMT inverters 1.40 to 0.74 s, with resistances 1.34 to 0.95, whole program; the analysis alone 0.48 and 0.68 for 0.55 and 0.67 of ngspice's head (corrected: 47's 0.24 and 0.38 were a wrong answer's) | M17 |
| measured: where the HEMTs' time goes (200 inverters with 60 ohm, one core) | 88% of the run is `hfet1`'s evaluation, 534 ns each where ngspice's head takes 612; matrix and solve 9% | M17 |
| measured: the same, the passes | 2,895 evaluations of every transistor in 2,164 iterations; ngspice's head takes 2,360 (corrected: 47's 1,371 were a wrong answer's) | M17 |
| measured: the same, the steps | 399 accepted and 34 rejected for 321 and 0 of ngspice's head | M17 |
| in: the first points of a sweep's pieces walked in order, where P4 does not start them | `schmitfast` 0.56 of the time on one core, 0.30 on four, 0.23 on sixteen, and 1.02 of one piece; `bandgap` 0.85, 0.97, 1.55; seven sweeps in a table | ST13 |
| in: an AC segment as long as its factors fit 128 KB | `grid_ac_1k` 0.47 of the time, `ac_amp_100` 0.74, the same bytes | SS14 |
| out: the same at 512 KB | `ac_amp_100` 1.04 where 1.03 was allowed | SS14 |
| out: every sweep walked, P4's too, pieces of 32 points | P4's two 1.5 times slower on sixteen cores, `bandgap` 1.155 of one piece where 1.10 was allowed | ST13 |
| open: P4's sweeps walked once a seam has parted | pinned on a bipolar trigger 2.4 times the iterations of one piece, 11 of 51 pieces solved twice | ST13 |
| open: a cheaper walk | `bandgap` 0.45 to 0.71 ms on sixteen cores; a jump past a threshold is paid by walk and piece, 1.21 of one piece in `tests/balance.zig` | ST13 |
| measured: the tape for a value that follows the circuit | 74 ns an evaluation for 3 operations and some 8 for each more; a kernel a formula 0.8, a tape over lanes 4.7, both in a scratch bench, beside 24 for the rest of a step | [expressions](../../research/expressions/README.md) |
| measured: BSIM-CMG without a kernel | 17.8 s for ngspice's 5.0 on 1,000 of ASAP7's transistors; 14.1 of it the factor, 3.9 the evaluations | [finfet](../../research/finfet/README.md) |
| measured: what the three models for formulas take to compile | 15.2, 15.6 and 13.1 s of one core, every run disturbed | NL19 |
| in: a linear circuit's sources between two nodes out of the exact factor | IBM's `ibmpg6` at rest, one core, 43.2 to 4.4 s and 12.8 to 2.9 GB with SO12 and ML13, alone on the machine; its 836,239 sources of 0 V had met the pivoted factor | AS2, lin-tied-sources |
| in: a transient holds only the unknowns its row names | IBM's transient grid, one node watched: 10.38 to 1.45 GB | KM6, mem-kept-unknowns |
| in: models of constant partials stamped once a step size | `active_filter` 0.43 of the time, `rlc` 0.72, `opamp_macromodel` 0.88; the same error on 23 runs; branch `linear` | SO12, lin-constant-models |
| in: the timers of a source's waveform out of a production model's state | peak memory of a grid of a million nodes 9.45 to 2.87 GB, of IBM's `ibmpg6` 12.7 to 2.8, with AS2; branch `linear` | ML13, dev-timer-state |
| in: the inner nodes of bipolars closed as SkyWater's are, a batch of three or more; one or two alike stay in the matrix | `mcnc_opampal` 0.52, `mcnc_latch` 0.86; a lone one closed took 1.11, eight lone ones 1.33 and 1.16; branch `linear` | DN4, `research/kernels/border.py` |
| out: a lone transistor left open whatever its model | 640 SkyWater transistors with a width each would not replay: 1.5 times the time | DN4 |
| out: an exact factor for every linear circuit | IBM's transient grid 100 s for 56, on a busy machine: its loads' corners change the step's length 290 times | SO12 |
| in: kernels for bipolars, for diodes, a lone device at width 1 | circuits of bipolars 0.32 to 0.52 of the time, `charge_pump` 0.77, `colpitts` 0.86 | VK12 to VK15 |
| in: what an iteration does beside arithmetic, once or not at all | 1,195 ns an iteration beside the models where 130 are needed; twelve circuits of 1 to 14 transistors 0.872 | KR10 |
| in: the evaluation shared out over all cards in one run | about 100 transistors 0.56 of the time at four workers | KR9 |
| in: one solve a step without a device | an RC of a million steps 0.76 | SC16 |
| in: the wave order only where devices have gates | bipolar sweeps 0.26 to 0.57: a base ties a circuit into one component, a gate parts it | RM6 |
| in: a coil is a wire at rest | 97 iterations to 2 on 10,000 transistors behind a bond wire, the run 0.39 | coil-start |
| in: a transistor's inner nodes solved for inside it, kernels for SkyWater's as drawn | `logic_10k` with the kit's cards 26 s to 0.9 bare, 1.57 as drawn; ngspice 47 takes 31 | DN1 to DN3 |
| out: the diode's exponential written once, for the bottom and the sidewall | the same values, but another order of the operations: `charge_pump` 84,857 iterations for 84,875, so cards without a knee lost their bytes; written twice they keep them | `models/diode.va` |
| measured: what a diode with a knee, `isr` or `jsw` costs, which has no kernel | 1.12 of an iteration on `charge_pump` with them in, 9 pairs on cores alone (five disturbed rounds said 1.12 to 1.14) | M13 |
| out: a kernel for a diode with a knee, `isr` or `jsw` | none of the 50 diode cards of the coverage decks has one, 9 of GlobalFoundries' 13 have, SkyWater's none: nothing that runs often | M13 |
| measured: what a diode with a knee, `isr` or `jsw` costs, which has no kernel | 1.13 of an iteration on `charge_pump` with them in (a disturbed batch) | M13 |
| out: ngspice's own charges as the step's bound for bipolars, JFETs, MESFETs, VBIC | 1.10 of today's error for 1.6% fewer steps | SC17 |
| out: one array for three lists in `taken.zig` | 22 lines fewer, the same bytes, up to 7% slower | taken-short |
| out: the trial for a held factor at the run's own step | no transient of 183 is refused by the one at 1 ps; the steps' factors fail as well | held-shape |
| out: conductance and capacitance apart in the held matrix of closed cells | 4,128 to 3,916 directions on one deck, 6,763 to 6,889 on the other | held-apart |
| out: the partials of hfet1, hfet2, mesa completed | 26% fewer iterations, up to 8 times today's error, which is ngspice's: failed rounds had cut the step | branch `card-partials` |
| out: a finer cut of the step at corners on ngspice 47's grid | 1.25 and 1.11 times fewer iterations at equal error where 1.2 was asked on both | c-corner, branch `corner-47` |
| out: a straight-line guess along a sweep, ESpice's and ngspice's | 0.91 to 1.01 of our iterations on six sweeps | [the race](verdicts/13b-espice-race.md) |
| out: a small sweep in one piece | 0.68 to 0.81 of the time on one core, but four workers lose their 2.6 times; pieces that start from seams walked in order instead | branch `sweep-heads`, ST13 |
| out: launching ahead of the look, on a card | 0.996 and 0.998 of the time on an H100 | branch `card-in`, TW12 |
| open: `c-ros3p`, a third-order Rosenbrock step | 0.17 of the error of ngspice's method at the same priced cost on 54 circuits of seven kinds, counted and not timed; two rings at 1.26 | branch `corner-47` |
| open: LLVM's inlining held still in the models' own evaluation | one unused `ddx` in `bsim4va.va` moves `linearize` by 23% (968 to 1,190 ns) and `residual` by 4% the other way | nobody has looked |
| open: a voltage by value read by a third node refuses the held factor of the whole circuit | 91 of the corpus' 128 such elements | branch `expressions`, request 72 |

### Against others

| What | Result | Where |
|---|---|---|
| fault of ours: the FinFET chain published on 25 December is mostly at rest | the pulse comes past stage 125 and not to 150 of 500 or 2,000 in its 1 ns, and nobody had looked; the circuit quoted now has every stage switching: 1,000 transistors 0.42 s for ngspice 47's 5.4 on one core, 0.13 for 1.9 on four, 4,000 1.67 for 30.3 and 0.47 for 15.1, two pairs alone; either program takes about as long on both circuits | [finfet](../../research/finfet/README.md), part 4 |
| measured: ngspice 47 with KLU on `layout_100k` | 1,015 s on one thread beside other work, 858 of them its factor, 1.6 GB; ours 16.0 on one core: 64 times | [card report](../../research/campaign/card/core/README.md) |
| measured: every level 2 card of `dac`, `pc_frame` and `smult20`, DC currents against ngspice 47 | 717 cards, 1,520,757 points, the worst 9.4e-6 off, none by 1% | `research/models/mos2_vmax.py` |
| measured: 10,000 of SkyWater's transistors as drawn, against ngspice 47 with KLU, alone on the machine | four cores 0.572 s for 21.4 (its OpenMP), 37.5 times; one core 19.7; 1,000 of them 4.0 and 4.9 | `research/kernels/logs/sky130-drawn.txt` |
| in: HICUM/L2 from a deck, its fifth node tied as BSIM-CMG's | 4 more decks of the corpus; the gain of a stage as VACASK's with the same 3.2.0 source, within 1e-6 (ngspice 47 has 2.4.0) | M16 |
| measured: 10,000 of SkyWater's transistors as drawn, against ngspice 47 with KLU, alone on the machine | again on 25 December at 6479fbbe, with the reversed channel mended: four cores 0.528 s for 21.7 (its OpenMP), 41.1 times; one core 1.15 s for 24.1, 20.9; 1,000 of them 5.6 and 4.0; the same iterations as before | `research/kernels/logs/sky130-drawn.txt` |
| measured: `ibmpg6` at rest against the answer IBM published | 5.4e-6 V at most over 1,670,491 nodes | AS2 |
| measured: ngspice 47 with KLU on IBM's transient grid, one core | not done after 3,600 s, 2.52 GB | `research/giants/logs/line.txt` |
| measured: every category of circuit against ngspice 47, one core | with BSIM4 5.1 times in the median, none of 78 lost; without it 0.94, 31 of 56 lost; bipolars since then 1.20, 6 of 16 lost | [the table](../../research/coverage/table.tsv) |
| measured: a race against ESpice over 57 runs both finish | 1.89 times on one core, 2.17 on four; it is faster on 19 and 9 | [the race](verdicts/13b-espice-race.md) |
| measured: an extracted memory, 162,890 transistors, 0.3 ns | 12.3 s on four cores, 11.9 to 12.6 on an RTX 3070, 1,015 for ngspice 47 with KLU on one thread (858 in its factor), on a busy machine | branch `card-in`, `research/campaign/card/core/README.md` section 10 |
| measured: the card's window on an H100, $0.50 | 0.11 to 0.12 of that host's CPU on two layouts, 0.44 and 0.49 on 10,000 transistors; of this desk's four cores 0.33 to 0.40 and 0.65 to 0.9; 435 ms more in a process's first run | branch `run/card-window`, `paid/results/H100.txt` |

### The netlist reader

| What | Result | Where |
|---|---|---|
| planned: the runs of a Monte Carlo side by side, one a thread | measured as four programs of a quarter of the runs: 2.1 to 2.4 times today's four threads, the same bytes; 80 kB a transistor and run | `research/frontend/runs-side-by-side.md` |
| planned: `T`, `O`, `Y`, `P`, lines with inductance | wait for the core's table of lines; what each card means in ngspice 47, its defaults and what the reader will hand over are written down | `research/frontend/coils-and-lines.md` |
| left out: HSPICE's `sweep monte=n` | 5 decks of the corpus; `.mc n` is the same, and the guide says so | `docs/frontend/9-refusals.md` |
| found: SkyWater writes the spread of its sheet resistances as `GAUSS(0, 0.035, 1)`, a share of zero | a Monte Carlo of a SkyWater resistor has its mismatch and next to no process, in ngspice as here; the kit is read as it is written | `research/frontend/monte-carlo.md` |
| not as ngspice: `m=2` on a call with coupled coils inside is two transformers side by side | ngspice halves the coils and keeps `M`: twice the voltage, and beyond `k` = 0.5 more energy than it takes | NL24 |
| not as ngspice: a group of couplings that no coils can have is refused | ngspice warns and runs, to 1e62 V | NL24 |
| not as ngspice: a card's words that are left over are refused, a node too many on a second call too | ngspice drops them without a word, `c1 a 0 1u 5` is 5 farads there | NL22, `docs/frontend/9-refusals.md` |
| in: `U`, a line of R and C, as the ladder of ordinary elements ngspice makes of it | ngspice 47 within 1e-9 at 100 MHz, its own choice of steps and diodes among four lines | NL26 |
| measured: SkyWater's five BSIM3 devices, the memory cells among them, with their charges | all 16 capacitances at 102 points, both ways round: four of the five within 7e-16 of ngspice's, the fifth 1.8e-4 | `research/frontend/beyond-sky130A.tsv` |
| fault of ngspice: a BSIM3 card of version 3.2 has its junctions taken to the temperature again at every analysis (`b3v32temp.c:116`, `*=`) | 0.24% less a time at 27 degrees for a card of 30; 9% after the 102 points of a loop. The bench asks these at 30 | `beyond.py` |
| in: `.ic` without `uic`, the nodes held while the start is solved | a latch written to one side ends at ngspice 47's volts; a card that contradicts a source is refused, where ngspice runs 5e9 A | NL25, C16 |
| in: a coil that shorts a source, or two side by side, is named where an operating point fails | the values of two side by side were right and called not complete | NL25, request 80 |
| in: `K`, coupled coils, with nothing new in the core: each coil behind a wire that is its current, and beside it a source of `M / L` of the other's | ngspice's `K` on ngspice's own time points, within 4e-11 V of 0.7, `k` = 1 among them; 200 coils with 3,429 couplings 0.26 s for 0.31 | NL24, `research/frontend/coils-and-lines.md` |
| out: the same through the inverse of the group's inductances | as exact, but `k` = 1 has none, and it fills up: 1.35 s for 0.22 at 100 coils | the same page |
| measured: SkyWater's five BSIM3 devices, the memory cells among them, with their charges | all 16 capacitances at 102 points, both ways round: four of the five within 7e-16 of ngspice's, the fifth 1.8e-4 | `research/frontend/beyond-sky130A.tsv` |
| fault of ngspice: a BSIM3 card of version 3.2 has its junctions taken to the temperature again at every analysis (`b3v32temp.c:116`, `*=`) | 0.24% less a time at 27 degrees for a card of 30; 9% after the 102 points of a loop. The bench asks these at 30 | `beyond.py` |
| in: Monte Carlo, `.mc`, every number a hash of what it is for | both kits' mismatch and process within the samples' errors of ngspice's own loop, SkyWater's process n 3.11 mV for 3.12; any run by itself, on any threads | NL23, `research/frontend/monte-carlo.md` |
| fault of ngspice: a `.param` with a random function is drawn at every use | two equal SkyWater transistors on a chip uncorrelated by process | NL23 |
| in: `min` and `delvt0` on a BSIM4 element; `missing.py` asks after elements too | it had asked after model cards alone | `models.zig` |
| fault: a deck without a node but ground ended in a segmentation fault | refused by name; the core's half is request 79 | `place.zig` |
| in: a word too many behind every word of the guide's cards is named or refused | found two values cut short in silence, a second call wired to wrong nodes, a loop without an end and a crash, all in main until then | NL22 |
| in: of several values on one `.param` card each ends at its first blank, as in ngspice, and what goes is named | `nfet_20v0_nvt` has the kit's threshold, 0.5160 V for 0.5118 | NL22, REQUESTS 76 |
| in: the kits' transistors both ways, and what no bench of theirs asks: capacitances, leakage, saturation, heat, a corner | GlobalFoundries' 48 names have nothing of ours off, the worst capacitance by 1.4e-4 of the largest; SkyWater's 140 have none without its reason | NL21, `research/frontend/beyond.py` |
| measured: what SkyWater's `version = 4.5` makes of a delay, whose equations are 4.8's here | 0.25% of five inverters without perimeters, under 0.001% drawn; leaving the perimeters out makes them 15% too fast in both programs | NL21 |
| in: S-, Y- and Z-parameters, `.sp`, one small-signal run a port | 24 of the corpus' 28 decks with ports; a stage of SkyWater's transistor as ngspice 47 within 6.1e-8 up to 10 GHz | NL17 |
| in: the spectrum of a transient, `.four` and `.fft` | 19 of 23 decks; a clipped sine's ten harmonics are ngspice 47's in every digit it prints | NL18 |
| in: the periodic steady state and what rests on it, `.pss`, `.hb`, `.pac`, `.hbac`, `.pnoise`, `.hbnoise`, and `.trannoise` | 47 more decks right, 631 in all; sidebands within 1.3e-7 of a tone put in by hand | NL20 |
| in: an oscillator started from a transient of forty guessed periods | a ring of five of SkyWater's inverters from a fifth to five times its frequency, within 7.9e-7 of its period; the corpus' four by `.hb` within 1.3e-6 and by `.pss` within 5.5e-5 and 2.6e-4 of their oracles, and as near ngspice 47's transients of twenty periods | NL20 |
| out: a period solved with twice the harmonics asked and no floor | a rectifier asked for four: its first harmonic 6% off; 32 at least instead | NL20 |
| out: the core's own `sp` for them | two ports of one impedance, `S` by way of `Y`; one factor for all ports is what it has over a run a port, not timed | NL17 |
| in: values inside a device, `@m1[gm]`, from the model's own words | BSIM4, diodes and bipolars within 1.1e-11 of ngspice 47; no byte of the run's own code moved | NL14 |
| in: a voltage in products with a zero is no voltage | 15 more of GlobalFoundries' devices as ngspice's, within 3e-14 | NL15 |
| measured: SkyWater's inverter switching, and five in a row | 3.4e-6 and 5.1e-6 of the supply from ngspice 47 with the cards marked 4.8, 3.8e-4 and 8.2e-4 as the kit marks them, 4.5 | NL16, `research/frontend/inverter.py` |
| measured: what the corpus' refused formulas ask beyond a formula | `table`, `pwl`, `poly` 2 decks, the time 1, `max=` and the like 1, a current none, of 61 with a voltage in one | a count of text, 517 refused decks |

### Faults, ours and others'

| What | Result | Where |
|---|---|---|
| fault: the card's inverses were made at the start and never again | every solve at its cap of 40 applications once an extracted memory switched; four small circuits and 300 ps never showed it, a deck of 13 times the steps did | TW12 |
| measured: the extracted memory at a clock of 1.25, 3, 8, 10 and 12 ns | nothing read, half a word, 0xffffffff, the upper half, the whole word: a read settles 6 ns behind the clock, the latches take a word while it is low, which needs more than 1 ns | `ram128.py` |
| measured: a quiet run beside a frozen one | `timed.sh all` stops a job but not its hold on the card's memory: the quiet run found no room, and the host ran it, 168.4 s and 3,287 rounds for some 58 and 525, without a word but a flag. Shown again on purpose with a frozen run beside it; such a run is refused now, with the bytes asked for and the bytes free | [card report](../../research/campaign/card/core/README.md) |
| open: a HICUM card without `flcomp`, or with one under 2.3, has its delay on in ngspice whatever `flnqs` says | `hicum2setup.c:477`; with T0 of 5 ps, ALIT 0.33 and `flnqs=0` a conducting collector is 1.04 V off after 2 ps; with `flcomp=2.3` in the card 0.6 mV | for the bipolars' owner |
| fault: `.tf`'s output resistance of a current was a conductance, negative | -2.7e-4 for 3,667 Ohm; the adjoint's entry at a branch is minus the loop's conductance. ngspice 47 prints 1e20 for each | `src/analysis/tf.zig` |
| fault: two sizes of calibration, and both wrong about a circuit that sleeps | `size=quick` told 2.1 times too long, the ordinary one 0.52 on one thread; one is left, 21 s for 28; `full` ran over ten minutes for rows of a million devices that no price needed; branch `forecast-replay` | FC14 |
| fault: a calibration on a disturbed machine could lose the price of a factor | the fit gave its pairs nothing, and nothing was read as not measured; `slow.calibration` failed so once in some forty runs; branch `forecast-replay` | FC14, `src/plan/cost.zig` |
| fault, never in `main`: threads chosen on one machine file, the run planned on another | with a calibration of more cores than the shipped one every deck was refused, without a word; found by the judging tool's trial; branch `forecast-replay` | `tools/spice.zig` |
| fault: `circuit-spice` started the card's driver on every deck without `threads=`, only to read its name | 475 ms a process for 21 with `threads=1`, a run of 12 ms, 40 pairs on a loaded machine; now 13 to 17. `hotpath` holds it: the loader is asked for no driver; branch `no-card-asked` | `tools/hotpath/gate.py`, `driver/circuit-spice` |
| fault: `zig build check` did not compile `circuit-spice` | a name it asked for in vain passed; both programs are in `check` now; branch `no-card-asked` | `build.zig` |
| fault: the factors of a noise sweep pointed into a copy that was gone | two tests of twelve stopped, only with every model in the build; the branch's own list had been green by what lay on the stack. A struct one of whose fields borrows from another is made in place | `src/small_signal/factors.zig` |
| fault: a `.dc` ignored every `.nodeset` and said nothing | a latch swept in its other state, 201 of 201 points | C5 |
| fault: a nodeset had no effect where a source sets the node | a latch of formulas at 0 V for 0.995 | C5, request 73 |
| fault: `mos2.va` misses the root of the velocity-saturated `vdsat` in four Newton steps | 5 of 6 cards of `dac`, 36% of the points by over 1%, up to 5.4 times ngspice's current, and a jump no Newton crosses | branch `mos2-vmax` |
| fault: a circuit with a node no DC current reaches had no operating point | three of four layouts have one now, in 1.6 to 2.5 s | C13 |
| fault of ngspice 47: its transient operating point starts where its source stepping gave up | 0.25 mV on an inverter's floating gate, up to 25 mV on layouts' leaky nodes | C13 |
| out: every nodeset in the first iterate, as ngspice's | sent a latch of transistors to the wrong side: ours read that iterate, ngspice's do not | C5 |
| in: B, E and G by value, R and C by formula | 43 formulas within 1e-9 of ngspice 47; 18 more decks of the corpus; SkyWater's kit 147 to 157 of 179 devices the same, gf180's 48 to 49 of 58, none refused in either | NL19 |
| in: B, E and G by value, R and C by formula | 43 formulas within 1e-9 of ngspice 47; 18 more decks of the corpus; SkyWater's kit 147 to 157 of 179 devices the same, gf180's 48 to 50 of 58, none refused in either | NL19 |
| fault of ngspice: a capacitor by formula is divided by its temperature factor, a formula's coefficients count from 27 degrees whatever `tnom` is, the slope of a power of a negative number | 1.1 pF is 0.909 at 127 degrees; -12 for a slope of 12 | NL19 |
| fault: a `.param` value without quotes ends at the blank in ngspice, and is read on here | 6 mV of threshold in SkyWater's `nfet_20v0_nvt` | REQUESTS 76 |
| in: every partial held beside its own row; no other model hides a wrong one behind its default card | 42,122 cards and 525 decks | branch `card-partials` |
| fault: hanging sources on each other compared every pair | endless at 836,239 sources, one walk now | AS2 |
| fault: thirteen of the 835 defaults of `bsim4va.va` were not ngspice's | 0.1% on gf180's asymmetric 10 V p; the gate's current to the body without `aigbacc`; every metal gate without `phig`; branch `linear` | M14, `research/models/defaults.py` |
| fault: a sweep cut into pieces took the wrong branch and said complete | `schmitfast` wrong at 1,222 of 2,001 points | ST12 |
| fault: Newton's test accepts points whose currents do not balance | -330 kV on a node; 28 of 2,161 runs from given voltages | C12 |
| fault: Meyer's gate charge staged as C(v) v | levels 1, 2, 3, 6 and 9 stopped or were wrong; the charge is summed along the path now | [15](15-robustness.md), M6 |
| fault: `diode.va`, five, all complete and silent | one knee on the sum of bottom and sidewall, 95% off on seven diodes of gf180; no recombination in reverse; a sidewall that broke down with the bottom; a plate of 1 um where no oxide is given; a resistance under a nano-ohm raised to one, a third of the current on SkyWater's `res_generic_nd` | M13, [`diode_cards.py`](../../research/models/diode_cards.py) |
| fault of ngspice 47: its diode, three that its head has mended | recombination in reverse held at its value at -3 vte, 0.57 of it at -1 V; `m` squared at level 3 with `w` and `l`; IBV without the area at level 1, against the manual; the reader names the cards | M13 |
| measured: random cards against ngspice, a whole element at once | 4,000 cards over 60 parameters in 20 s found three faults that reading and two kits had not, and missed the one outside its ranges | [`diode_cards.py`](../../research/models/diode_cards.py) |
| fault: `mos2.va` under VMAX, complete and silent | four Newton steps for a quartic that ngspice solves in closed form: 53 of `dac`'s 54 cards wrong, 112 of 231 of `mem_plus` | M13 |
| fault: `mos1`, `mos3`, `mos6`, `mos9` and `jfet2`, more of the kind | 50 to 141 of 200 random cards off by over 2e-4, since then none of 4,000 each | M13, [`transistor_cards.py`](../../research/models/transistor_cards.py) |
| fault: defaults that ngspice sets by polarity | `vdmos`, `hfet1`, `bsim2` and `vbic13_4t`; no deck of ours meets one | M13, `research/models/defaults.py` |
| fault: the JFET's gate current in reverse, its GMIN and the MESFET's | up to 0.4% of a leakage, and a GMIN that grew with AREA; hidden from 4,000 random cards by a noise floor taken over the whole card | M13 |
| fault of ngspice: BSIM1 and BSIM2 reversed at small signal | the source has the drain's 40% of the channel charge as well; the transient has it right | M13 |
| fault: BSIM1's gate charge had one of its four regions | 33 of 72 rows of its first card off; the file had been held against itself | M13 |
| fault: a deck's `reltol` never reached a model | a diode's breakdown voltage is solved to it: 0.9% of the current at 1e-10; 6 corpus decks have a tolerance and a diode that reads it, no verdict changes, `dc/diode_area_sidewall` goes from 2e-6 beside ngspice's head to its twelfth digit | M13 |
| fault: MESA took a card's electron-volts for joules and Celsius for kelvin | a card with PHIB had no gate current; 115 of 400 random cards off at rest | M13 |
| fault of ngspice: a reversed HFET, of level 5 or 6, gets the gate voltage of the wrong end | `hfetload.c` and `hfet2load.c` ask `vds>0?vgs:vgd` after `vds=-vds`, at the head too; `mesaload.c` has it right; `hfet2.va` had copied it | M13 |
| fault of ngspice: the small signal of the second JFET heats it by the drain's whole current | the gate's breakdown current is in it (`jfet2acld.c:51`), at rest and in time it is not (`psmodel.c:197`); one card of 4,000, 2% of the reactive current | M13 |
| fault of ngspice: a reversed MESA's transconductance is not turned round | `mesaload.c:450` to 463; its currents and charges are right | M13 |
| fault: a diode's GMIN counted M times | 1.6 times the leakage of three small diodes; the survey's floor was ten times GMIN | M13 |
| fault of ngspice: a p-type HFET1's threshold changes its sign with every analysis of a run | `hfettemp.c:52` multiplies the model's own number by the type, at its head too | M13 |
| fault: a leak that does not follow `.options gmin` | `bsim1`, `bsim2`, `vbic13_4t`, `mos6`; `bsim2` and `hfet2` had one from drain to source as well | M13 |
| fault of ngspice 47: HFET1 and MESA never reset their flag for a reversed channel | every transistor after a reversed one is computed as reversed; mended upstream in 2faaabe, 12 October 2026 | M13 |
| fault of ngspice: VBIC does not read `.options tnom`, BSIM2 forgets AF | 6.3e-4 A for 6.3e-6 at 60 degrees; half the flicker noise | M13 |
| fault: `mos2.va` under VMAX, complete and silent | four Newton steps for a quartic that ngspice solves in closed form: 52 of `dac`'s 54 cards wrong; the deck runs for the first time since, 1.9e-4 of the swing from ngspice's careful run | M13 |
| fault: `mos1`, `mos3`, `mos6`, `mos9` and `jfet2`, more of the kind | 50 to 141 of 200 random cards off by over 2e-4, since then none of 4,000 each, of `mos2` six with a reason | M13, [`transistor_cards.py`](../../research/models/transistor_cards.py) |
| fault of ngspice: level 2 with VMAX and no NFS conducts under its threshold | up to 0.33 mA from the first nanovolt on, none at rest; `mem_plus` finds no operating point with that law, `voter` stops at 60 steps | M13 |
| fault of ngspice: level 2 with VMAX and no body effect | its closed form gives a NaN at about every other gate voltage and loses the root at others | M13 |
| measured: the coverage table anew at 1acd50ab, first runs on both sides | 143 of 174 rows count, none is wrong on our side alone, median gain 2.95 on one core and 2.75 on four; 23 and 15 lost, all but 2 of the 23 under 0.1 s; `run.py summary` by kind | `research/coverage` |
| fault of the table: references that start elsewhere | three layouts' from a point of ngspice's that is off its own balance by microamperes, three memories' from the other state, four bipolar circuits' by release 47, which counts an area twice: seven rows called wrong for it (`digital_pll`, both `caravel_clocking`, `cram`, `slowlatch`, `ram2k`, `opamp_741.dc`) | `research/coverage` |
| fault of the table: the driver was copied before each run | 0.24 ms on every run of ours and none of ngspice's: 0.68 of the time under 3 ms without it | `research/coverage` |
| measured: the table's twelve rows that were wrong on our side alone, on 1acd50ab | none is left: eleven fell with the mends since becf724b, and `cram` was right all along, its unwritten cells the other way round (16 of 32 nodes, both points in balance to 1e-16 A) | `research/coverage` |
| measured: `voter` by itself, for ngspice 47 finishes it in no way we found | usual tolerances 3.1e-3 of the swing from a third of them; its majority of three registers and their flags right at 77 of 77 once all three are loaded, at 199 ns; not explained: at 149 ns, with ones in two of them, the majority still reads 0 from the circuit's own start, and from the drawn start it reads 1 but the second register's flag stands; all tolerances at a tenth together stop at 76 ns, each alone does not | `research/coverage` |
| fault: the coverage table's judge let a dead ring pass | `ring` stood still where it should swing by 3.1 V; judged by swing and period, three more rows fall: `buck_converter`'s ripple 17% off, two chains whose front arrives after the end in both programs | `research/coverage/run.py judge` |
| fault of ngspice: a transistor with RD of 0 given beside RSH carries nothing | `mos1set.c` makes the inner node, `mos1temp.c` gives it no conductance | M13 |
| fault of ngspice: the second JFET at small signal with its channel reversed | `jfet2acld.c:52` hands on the voltages as they are and `jfet2load.c:205` has turned the slopes round: 25,000 A at 1 V with a heat time constant; the same at its head, 5314f238 | M13 |
| fault: `bsim4va.va` | squares of diffusion and fingers as whole numbers, so that a layout's transistor conducted nothing; four equations; `lintnoi` missing, noise 2 to 3 times too high | M14 |
| fault: the parts of a `.noise` had ngspice's names and were squares, where ngspice's are in the unit of the whole | `onoise_r1_thermal` 2.6e-19 for 5.1e-10; as ngspice 47's within 2e-6 now, and each element has its sum, `onoise_d1` | `tests/frontend/periodic.zig` |
| fault: a wrong deck could go further off unseen, for the verdict is the same word | the judge counts tolerances now and stops at a move; of the 58 wrong decks 15 are ngspice 47's own answer and leave them | `research/frontend/corpus.py` |
| fault: under `uic` the reader started a source's node at the source's value | a high pass answered a step with 0 V for the whole run, and said complete; every node starts at zero now, within 3.0e-14 of ngspice 47 on two capacitors in series, a high pass and a low pass; no deck of the corpus could show it, for those that pass start with their sources at 0 or have no capacitor | [the guide](../frontend/7-analyses.md#tran) |
| fault: 30 other model files, most mended in ESpice since our copy | every VBIC pnp ran as an npn, a bipolar's area left out of its charge | M13 |
| fault: the held solve in f32 does not see what holds two nodes a million times weaker than they hold each other | 0.12 mV, called complete, where that solver was pinned | HF15 |
| fault: a switch turned unseen by the watch for its level | 1.68 A where the level was 0.4 | event-step, SC18 |
| fault of ngspice 47: BSIM4's stress effect written over (`b4temp.c:1763`) | 13 of SkyWater's RF devices; mended upstream | [13](13-against-ngspice.md) |
| fault of ngspice: `.sp` with noise leaves every 1/f source out of `Cy` | `N_GAIN` adds zero in `nevalsrc.c`; an amplifier's noise figure near its corner is too good | NO4 |
| fault of ngspice: the sum of a noise over few points a decade | output 0.2 to 1.4% off, input 11 to 27; ours 0 to 0.7 and 2.6 to 9.5 | noise-total |
| fault of ngspice: a bipolar's AC gain is not the slope of its own curve where the base resistance moves | 12% | M13 |
| fault of ngspice: currents lost to rounding beside 1e10 siemens | two of SkyWater's transistors | NL16 |

What was learned about working, from the same day: [lessons 23 to 35](lessons-machine.md).
