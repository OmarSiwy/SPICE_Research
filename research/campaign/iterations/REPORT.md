# Campaign, batch `iterations`: report

43 ideas on Newton, starts, relaxation and periodic analyses. Texts, numbers and what reopens each: `verdicts.json`, written into the knowledge base by `record.py`. Kill lines were committed before the runs: in each `research/testbed/ideas/*.cpp`, `op/KILL.md` and `analyses/KILL.md`. "No worse" is the campaign's class: added error within ngspice's own or 1% of its total error.

## Ideas

| Idea | Bound or question | Measured | Kill line | Verdict |
|---|---|---|---|---|
| r5w-order, cA11-WR, cF07 | sweeps in signal-flow order | **10.7 to 12.0x ngspice KLU on logic_10k, one core; 0.77x and 0.27x on extracted layouts**; 0.03 of the limit | sweeps to 1 mV: passed. Both programs: 15x, **missed** | taken; the programs are dead by their line |
| cA11-MLN | block solves before each global system | alone 1.20x; repaired and with ce-early, ce-publish 1.76x fewer systems, 1.42x on logic_10k; 1.71x on sram_10k, 2.01x on mesh_600, 1.50x on digital_pll; no worse on 27 cases | 1.2x: missed alone | taken, not timed |
| cA11-MOTIS | one sweep a step | worse on 20 of 20 | class | dead |
| r5w-pred | perfect guess 1.17 to 1.46x | last period 1.09x | 1.15x | dead |
| ES-C3 | - | 2.00x fewer solves, device-free, equal bits | equal bits | taken |
| r5t-C7 | - | 1.15x; repaired 1.32x for 1.3x the solves | 1.2x | dead |
| D-6.2 | - | 1.23x fewer factors, 0.87x of the time | time | dead |
| R1-A4r, r5t-C8 | 11.5x fewer factors | over the limit on 14 to 15 of 20 at every setting | class | dead |
| ES-DVOPT, ES-DV | - | 952 to 167 iterations, PSP103 | 20% | taken |
| ES-DVscale | - | 301 against 167 | 20% | dead |
| r1-A7 | - | 96 against 144 | 20% | taken |
| D-L7, dec-C2 | - | no change | 5%, 20% | dead |
| dec-C3 | - | past a fold 1,522 to 240 iterations; none needed at a cold start | fewer than the diagonal rung | taken for a sweep point that fails |
| D-C3o | - | the only rung that solves a node nothing determines | needed by a circuit | taken as the last rung |
| cA01-arc | - | 58,813 against 57,875, same branch 48 of 48 | fewer | dead |
| ES-elim | 1.38x | 33 to 24 outer for 48 inner evaluations | inner counted | CPU dead; card open from 65 us a solve |
| r3-X11 | 1.00x | 2.00 iterations already | 1.3x | dead |
| ES-LADDER | - | 0 of 187 lanes need it | - | open: send failed lanes to the host |
| ES-UIC | - | a feature | - | not testable: no lane Newton on a card |
| r5t-R6 | - | scout 34 to 48 in series, cold start 7 | - | dead |
| D-ST8 | - | 1.04 to 1.14x more | more | dead |
| fid-seed, D-L8, V21, RQ-29 | - | 1.23x; mesh 140 to 39 | 1.0x | taken: one idea, four names |
| D-ST4 | 10 iterations | early sign loses; solved open-loop rail 13 against 11 to 99 | zero start | taken in that form |
| r5-run-R7 | - | 10% of blocks on one net | 80% | dead |
| D-K6c | - | ngspice uses its transient operating point | - | dead |
| Y3b | - | 11 to 32% off | 10% | dead |
| cF12-LIM | 1 step for 1 without wires, 100 for 1 with | - | 10x: not met | open: `cp-explicit` (batch `paths`) decides |
| WIN | - | - | - | settled by batch `card` |
| r5s-D7 | - | 2.0 to 2.7x fewer iterations, worse on 17 of 20; 15 and 13 at a half and a quarter of the tolerance | iterations: passed; class: failed | dead |
| D-SC4 | - | 0 iterations in 26 runs, equal bits | 1% | dead |
| D-P6c | 2x | 1.58x fewer GMRES iterations | 1.3x | taken |
| RQ-39 | - | names the wrong solver on 3 of 6; the drive's corners name the right one on all 6 | 1 wrong | dead as stated |
| Y3c | - | 0.94 to 1.10x | 1.15x | dead |
| SH-limit | - | 264 to 165 iterations with the clamp, 699 to 913 without | 20% | taken with the clamp |
| D-P4b | - | 1.31x fewer GMRES iterations a Newton step | 1.3x: passed by 0.01 | taken, marginal |

## Survivors together

One Newton: r5w-W, ce-early, ce-publish, one added at a time, busy group: 6.3x, 6.7x, 8.5x fewer rounds at W = 8 (11.3x and 13.8x at W = 16); only `latch_trip` is over, 1.059. Without a window: ce-early and ce-publish 1.40x fewer systems, 1.20x on 10,000 transistors; with cA11-MLN 1.76x and 1.42x. ce-publish must be named last. I recommend ce-early over my ci-rate: ci-rate fails `quiet_200` (1.21) at every setting.
The relaxation is another loop: of these it uses only the published last iterate and the replay budget.

## The relaxation

**Accuracy disputed on five cases** by batch `combined`; until it agrees, no choice may rest on these speeds. Its rows are reproduced: loose defaults, and a missing fix (caa4318). Corrected, by its rule: inside on 22 of its 23 circuits, logic_100 at 1.002 (`dispute.py`, `logs/dispute_1.txt`).

Seconds of the time loop, one core, interleaved with ngspice 45.2 KLU:

| Turn on logic_10k | ngspice | First program | Packed |
|---|---|---|---|
| 1, median of 3, **a compiler beside it** | 12.69 | 2.07 (6.1x) | - |
| 2, median of 5 | 11.99 | 1.12 (10.7x) | - |
| 3, median of 5 | 13.65 | 1.25 (10.9x) | 1.14 (12.0x) |
| 4, median of 9 | 14.41 | 1.27 (11.3x) | 1.20 (12.0x) |

Repeats lie up to 60% apart. Blocks in flight (4, 8, 16, 64) differ by less than that.

**logic_10k is not typical.** Packed against ngspice, median of three, others using 14% of a core: tran_chain_1k 9.4x, ring_1k 2.5x, ring_10k 2.4x, sram_1k 1.8x, mesh_600 1.8x, sampler_1k 1.7x, logic_1k 1.3x, logic_1k_rc 1.2x, **caravel_clocking 0.77x, digital_pll 0.27x**. ngspice spends 4.3 us a transistor and iteration on logic_10k, on KLU's factor, and 0.7 to 1.8 us elsewhere. The relaxation wins what the global factor costs.

**digital_pll** needs 86 sweeps a step: one slow direction, 0.94 left each sweep. A jump along it (`mode=1`, one kept vector) takes 84 to 31 sweeps at a window of eight, 41 to 17 at one step; caravel_clocking 21 to 14. Inside the added-error limit on all 27 cases tried, 0.25 of it at most. Not timed; at 2.7x fewer sweeps digital_pll would stand near 0.7x.

**Choice from the graph alone** (`choose.py`): relax where no channel hangs on a cut wire mesh and no block has over 64 unknowns. Right on all 8 cases of 1,000 transistors or more, wrong on 4 of 24 in all, so dead by its line. Better, untested: the flops of the global factor, known before the run.

**Way out:** a step that does not settle, or a block without an answer, goes to Newton on the whole circuit. Both forced on six circuits: equal bits, inside the class.

## What surprised

- ngspice 45.2 runs its transient operating point by default; our notes said on request. Four of six decks with a loose node have no other way.
- Newton converges in its minimum of two iterations on every circuit with 5% mismatch.
- Without wires, ngspice's own step is already as short as an explicit method's.
- Chord methods save 11 of 12 factors and still lose, on accuracy.

## New ideas

- Logic values first: 24 levels of switches, then every block from them at once. Bound: the operating point only.
- A sweep point past a fold gives up after ten iterations, not a hundred: 100 of 240 iterations there.

## What I distrust

- Times from a shared two-core host.
- The class of the packed program: a bug (the step after a source corner ten times too long) passed the large cases and showed on five small ones. Fixed: 0.25 of the added-error limit at most on the 20 small cases. logic_100 stays 0.3% over on total error, since its grid moves, as with every converged Newton there. run/it-13 judges all cases.
- Every price of the relaxation was too low, by up to 7 times on digital_pll.
- One circuit with a fold; operating points on chains of one inverter.
- Periodic ideas: toy transistors, four to six circuits.
