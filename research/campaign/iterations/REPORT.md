# Campaign, batch `iterations`: report

43 ideas on Newton, starts, relaxation and periodic analyses. Texts, numbers and what reopens each: `verdicts.json`, written into the knowledge base by `record.py`. Kill lines were committed before the runs: in each `research/testbed/ideas/*.cpp`, `op/KILL.md` and `analyses/KILL.md`. "No worse" is the campaign's class: added error within ngspice's own or 1% of its total error.

## Ideas

| Idea | Bound or question | Measured | Kill line | Verdict |
|---|---|---|---|---|
| r5w-order, cA11-WR, cF07 | sweeps in signal-flow order | **10.7x ngspice KLU on logic_10k, one core** (1.12 against 11.99 s); 0.03 of the limit | sweeps to 1 mV: passed. First program: 15x, **missed** | taken; the program is dead by its line |
| cA11-MLN | block solves before each global system | alone 1.20x; repaired and with ce-early, ce-publish 1.76x fewer systems, 1.42x on logic_10k; no worse on 22 cases | 1.2x: missed alone | taken, not yet run on ring_10k, sram_10k, sampler_1k, mesh_600, a layout |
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
PENDING

## Survivors together

One Newton: r5w-W, ce-early, ce-publish, one added at a time, busy group: 6.3x, 6.7x, 8.5x fewer rounds at W = 8 (11.3x and 13.8x at W = 16); only `latch_trip` is over, 1.059. Without a window: ce-early and ce-publish 1.40x fewer systems, 1.20x on 10,000 transistors; with cA11-MLN 1.76x and 1.42x. ce-publish must be named last. I recommend ce-early over my ci-rate: ci-rate fails `quiet_200` (1.21) at every setting.
The relaxation is another loop: of these it uses only the published last iterate and the replay budget.

## The relaxation

- One core, alternating with ngspice 45.2 KLU, same bits both times. First run: 12.69 against 2.07 s, 6.1x, **with a compiler beside it**. Repeat: 11.99 (11.02 to 12.84) against 1.12 s (0.98 to 1.67), 10.7x, medians of five.
- Time: block solves 35%, evaluation 25%, truncation bound 18%, gathering and replay test 18%.
- logic_10k is 3,000 blocks of one or two unknowns in 24 levels; 2.52x fewer evaluations.
- Layouts need the supply mesh cut from the blocks, or one block holds 95%. caravel_clocking then takes 15 to 21 sweeps a step, digital_pll 59 to 84: the open problem.

## What surprised

- ngspice 45.2 runs its transient operating point by default; our notes said on request. Four of six decks with a loose node have no other way.
- Newton converges in its minimum of two iterations on every circuit with 5% mismatch.
- Without wires, ngspice's own step is already as short as an explicit method's.
- Chord methods save 11 of 12 factors and still lose, on accuracy.

## New ideas

- Logic values first: 24 levels of switches, then every block from them at once. Bound: the operating point only.
- A sweep point past a fold gives up after ten iterations, not a hundred: 100 of 240 iterations there.

## What I distrust

- One timed circuit, on a shared two-core host; its extremes give 6.6x to 13.1x.
- Every prior price of the relaxation was 4 to 6 times too low.
- One circuit with a fold; operating points on chains of one inverter.
- The mesh code of the layouts has one accuracy run.
