# Round 5: independent check

Host: the shared 2-vCPU machine; timed runs held the lock. **[M]** measured here, **[C]** counted here, **[A]** argued. No multi-core figure was measured here; those come from the Modal batch. Scripts and logs are in the folders named.

## 1. Corrections, by what they cost the plan

1. **S1 returns wrong voltages on some node numberings.** With the unknowns renumbered at random, 2 of 4 seeds of `tran_chain_100` and 3 of 5 of `tran_post_200` came out finite but wrong, by up to 2.3e5 tolerances [M]. A one-line level rule fixes it (section 2).
2. **The mesh's cost depends on the order in which nodes are declared, in KLU and in our core.** Shuffled, KLU's factor plus solve goes from 4.9 to 94-280 ms, and the core's run from 0.7 to 32-39 s [M]. Off-diagonal matching is the cause for KLU, and the likely one for the core. S6 inherits the same matching.
3. **S6 does not buy the gain it is credited with.** `op_chain_100` from 2.2 to 2.7 assumes the `symbolic` region falls to a tenth. Ordering is about 20 of 4,613 samples there (`small`), and 0.66 of 55 ms at 10k (`audit-linear`). The gain must come from root staging and `charge_flux_mna.unknowns`.
4. **K1 turns a NaN gate voltage into a finite drain current** (6.0e-13 A), where VerA returns NaN [M]. The core could accept a broken iterate.
5. **`tran_chain_100` does not need 2 to 8 workers.** `small` said so because VerA's evaluator gains nothing from lanes after replay. K1 has no branches: replay plus K1 takes 1.72 ms on one core [M], against 12.9 for replay with VerA's code and 5.6 for K1 without replay.
6. **R2's contraction rule fails on a rail with any resistive path to the other rail** [A, from its text]: the net then holds two source values and is not contracted.
7. **S4's kernel is not new speed.** `audit-linear` times the `factor` branch's tile replay on the same mesh at 1.3-1.4 ms; S4 takes 1.64-1.77.

## 2. Solver S1 and S6

**S1's speed: confirmed.** Eight matrices spread over each run, KLU's `refactor` plus `solve` interleaved with S1 in one process [M, `solver/thinbuf.log`]:

| us, best (mean) | KLU | S1 as reported | S1, buffer, U kept | S1, buffer, L only |
|---|---|---|---|---|
| `tran_chain_100` | 1.73 (1.87) | 0.55 (0.59) | 0.62 (0.66) | 0.60 (0.65) |
| `tran_post_200` | 30.1 (31.2) | 6.06 (6.41) | 6.17 (6.51) | 6.04 (6.28) |
| `dc_sweep_1024` | 1.90 (2.06) | 0.54 (0.62) | 0.62 (0.66) | 0.61 (0.64) |

- **The buffer rule is nearly free:** 0-2% at 1,094 unknowns, about 10% (0.06 us) at 54. Each group is zeroed, filled and eliminated in a buffer of at most 19 vectors, and only finished values are stored. U is not needed unless S7 re-solves on a held factor. Whether this satisfies the patent is not mine to say.
- **KLU's side is fair:** ngspice's own library (`-O2`, as stock), no full factor, same load. One small favour to S1: it is handed the source unknowns already solved.
- **Accuracy:** my own residuals (long double, all rows). S1 is within 1.6e-9 tolerances of ngspice. On `tran_post_200` its relative backward error is 6e-9 against KLU's 3e-16, but only in rows whose terms are about 1e-10 A. The largest residual seen is 2.6e-16 A, far under `abstol`.

**The wrong answers.** `lanes.h` takes levels from U alone. That is safe only if L and U have mirrored patterns. When the matching leaves the diagonal they do not, and the back sweep reads a row not yet solved. Raising the level of every row in L(j) above j fixed all 14 numberings tried, at the same speed (5.9-6.5 us) [M, `perm.log`, `perm_fixed.log`]. S1's oracle must include shuffled numberings.

**Admission.** The rule "at least 80% of rows in lanes" refuses `tran_chain_100` and both sweeps: they have 74%, and 54-80% when shuffled. The loss is about 0.3 us an iteration.

**S6: timing confirmed** (6.6 us at 54 unknowns; KLU 6.9), its effect corrected above. **Match on the diagonal first**, trading rows only for source branches. AMD then gives 6.8-8.7 M pairs on the mesh for every numbering, where KLU's matching gave 124-392 M [C, `diagmatch.c`]. Eliminating sources (S3) should remove the need to match at all.

## 3. Runtime R4: confirmed, and the rise explained

| | `main` | `cc-parity` |
|---|---|---|
| With capacitors | 695 ms, 50 iterations | 533 ms, 44 |
| Without | 216 ms, 60 | 215 ms, 60 |

Today's gain is 3.2x and 2.5x (reported: 3.9x, 2.5x). Answers agree to 7.8e-14 V.

**The rise is rounding, not the capacitors.** On the unchanged circuit, scaling each resistor by at most 1e-12 gives 41, 44 and 47 iterations on `main`, and 42, 43 and 53 on `parity`. Shuffling nodes gives 44, 52 and 60. Without capacitors, the shuffled runs give 60, 53, 60 and 44 [M, `runtime/iters.log`]. All runs are plain Newton from a poor start, with no gmin or source stepping. The same 1e-12 nudge moves pairs a factor from 9.9 to 12.7 M, so pivots change too. **No plan item should depend on an iteration count from this start.**

## 4. Timeloop R2 and small S4

**The core computes the same start.** I sent the mesh with contracted rails through the `parity` branch's own driver, where its P4 pass is admitted, and copied its voltages to the members [M, `timeloop/torn.log`]. ngspice then takes **2 iterations** (26 from its own start) and lands within 1.7e-10 tolerances. At 0.55 V input: 2 against 35.

- Noise on the start: 0.1 mV keeps 2 iterations, 10 mV gives 3-4, 50 mV gives 4 (10 at mid input).
- Cost without the memo, VerA's code: about 24 ms in the core, mostly evaluation (16) and symbolic (9). So the stage memo and a cheaper symbolic step matter on the mesh too.

**Real rail drop** (a bleed resistor at every tap):

| Drop, mV | Input, V | ngspice's own start | Torn start |
|---|---|---|---|
| 7; 23; 64 | 0 | 29; 28; 26 | 2; 2; 2 |
| 117; 231; 341 | 0 | 162; 245; 1,495, all with gmin stepping | 2; 2; 2 |
| 19 (rails 1 kohm) | 0.55 | 756, gmin stepping | 3 |
| 64; 231 | 0.55 | 39; 45 | 2; 4 |

- All answers are within 0.52 tolerances of ngspice's.
- Copying *true* rail voltages without re-solving the stages is worse (3 to 11 iterations, once 296). Keep the start consistent.
- **Fix the rule:** where a resistive net holds several sources, give each node the source nearest by resistance. These bleed circuits need that rule; I contracted them by net name.
- Not tested: regulators and other non-ideal supplies.

**Small S4: confirmed.** 300 pass evaluations fall to 20 (0 V) and 32 (0.55 V), and Newton still takes 2 iterations.

## 5. Solver S4 and S5 on the mesh

**S4 confirmed:** 1.64-1.66 ms a factor against KLU's 4.5-4.6, three repeats. Its solve is slower (0.27 against 0.23 ms). Factoring in a front buffer and copying out costs 6-14% (1.76-1.88 ms).

**S5's failure leaves this** [A, from the reports' own regions]:

| Mesh plan | Ratio |
|---|---|
| Capacitors in, 44 iterations, S4 on one core | about 1.9 |
| the same with S5 at the batch's 2.5x | about 3.8 |
| Capacitors out (R4), 60 iterations, S4's rate, one core | about 3.6 |
| Capacitors out, 60 iterations, today's kernel | about 1.3 |
| **Torn start (R2), 3-4 iterations, today's kernel** | **4.8 or more** |

R2 makes S4, S5 and most of R4 unnecessary for this case. Keep R4 as cover for circuits that R2 refuses.

## 6. Evaluation K1

**Coverage: the original test had more than its report says.** It includes `vds = 0`, exchanged source and drain, 1.2 V forward body bias, and random points to +-4 V. It lacks anything beyond 4 V, dense samples near `vds = 0`, and NaN or infinite inputs. I ran 14 classes of 4,096 points against VerA [M, `evaluation/cover.log`]:

| Class | Worst relative difference: I; G | ns |
|---|---|---|
| normal, reverse, `vds = 0`, off, deep off, forward body to 4 V, all zero | 1.9e-13; 1.3e-13 | 75 |
| +-4 V | 5.5e-14; 2.9e-14 | 75 |
| +-40 V; +-1 kV | 6.5e-11; 4.4e-11 | 161; 250 |
| `vds` of 1e-15 to 1e-5 V | 3.7e-6; 3.0e-2 | 75 |

- No finite input gave a non-finite output.
- Capacitances differ by up to 2e-3 at +-4 V, as reported.
- **Near `vds = 0` the stated oracle (1e-9) would fail.** The current differs by 1.5e-20 A. The conductance is rounding noise in both codes below 1e-14 V: up to 22% off its value at zero. Give the oracle an absolute floor and skip conductance below 1e-13 V.
- Speed falls 2 to 3 times at tens of volts, probably denormals [A]. Only wild first iterates reach that.

**If-conversion.** The select drops a dead arm's NaN, and neighbouring lanes did not change in any of 9 bad-input tests [M]. A *live* NaN is the problem. A comparison with NaN is false, and the kernel's `exp` clamps its argument with min and max, which turns NaN into a number. A NaN or minus-infinite gate voltage gives a finite drain current (VerA is also finite for minus infinity). **Add one finiteness test on the gathered voltages.**

**Double counting: none inside the table.** Its evaluations drop only the accept pass, not replayed devices. But it cannot be multiplied with `timeloop`'s or `small`'s tables: all three spend the same evaluate region.

## 7. Interactions

| Pair | Finding |
|---|---|
| Replay and K1's full vectors | They combine. Pending lists fill 90% (`tran_chain_100`) and 78% (`tran_post_200`) of eight lanes: 95 and 112 ns an evaluation with gather and scatter, against 740 for VerA at width 1 [M] |
| Replay and VerA's lanes | They cancel (`small`'s D2). K1 reopens the question |
| Replay given K1 | Worth 3.9 ms on `tran_chain_100`. At 10,000 devices its test costs 10 ns a device (60 ms a run) and must be split over workers |
| Ownership and shrinking lists | They cancel on small cases. With 29 devices awake, one core needs 1.7 ms; 16 owners need 1.4 with two 0.9 us barriers [C]. A front is contiguous, so it falls to one owner. Run small cases on one worker; keep SPMD from about 1,000 devices |
| R4 pipelining, S6 lockstep, given replay and K1 | Not worth building for these cases. An iteration is about 3-4 us; a hand-off across L3s ran at 0.67x in the batch |
| S1 and partial refactor (R5) | They compete. S1 puts rows from all over the circuit in one group, so one changed row redoes eight [A]. The most R5 can save is 2.8 ms on `tran_post_200` and 41 on `tran_post_2k` |
| Root staging (45) and K1 (24) | K1 replaces S2's library entry: 24 columns plus 5 site charges. Build only S2's pattern half and S3 |
| R2 and S4, S5, R4 | R2 takes most of their gain (section 5) |

## 8. Combined estimate, 16 cores against stock ngspice at 16 threads

`combined/combined.py`: run-2's one-worker regions, each survivor applied once. **Low** uses the plan's factors, 1.5x my device-stage times, no stage memo, the failing sweep point left in, S1 at 1.3x its time, no S2 or S5, and ngspice's *fastest* run. **High** uses prototype rates and ngspice's median. Both assume K1, R2 and the assertion fix work in the core. Neither is a bound.

| Case | Low | Low without replay | High |
|---|---|---|---|
| `op_chain_100` | **2.8** | same | 6.5 |
| `op_chain_1k` | 5.1 | same | 16 |
| `op_chain_10k` | 16 | same | 52 |
| `tran_chain_100` | 3.6 | **2.6** | 8.8 |
| `tran_chain_1k` | 5.4 | 5.0 | 20 |
| `tran_chain_10k` | 6.3 | 5.8 | 40 |
| `tran_post_200` | 4.1 | **2.9** | 12 |
| `tran_post_2k` | 6.0 | 5.7 | 22 |
| `dc_sweep_64` | 3.1 | same | 7.1 |
| `dc_sweep_1024` | 3.1 | same | 5.9 |
| `ac_cs_1001` | 3.8 | same | 8.4 |
| `ac_amp_100` | 3.6 | same | 8.2 |
| `op_mesh_1k` | 4.8 | same | 18 |

- **Under 3x at the low value: `op_chain_100` alone.** The stage memo by itself would lift it to about 4.0. The two sweeps pass by 3%, which is no margin.
- **Without replay** (if its patent flag, US 10,002,217, stops it), `tran_chain_100` and `tran_post_200` also fall short at the low value.
- **Without K1**, replay on VerA's code leaves `tran_chain_100` near 1.5 on one worker.
- On the transients, what dominates at the low value is no longer the model or the solver. It is time no region claims, step passes and convergence tests.
- ngspice's 16-thread times spread: `tran_chain_10k` 3.0 to 4.0 s between its fastest and median run.

## 9. What the plan should not rely on

1. Any S1 result obtained on natural node order only.
2. Any mesh time or iteration count from the ordinary start.
3. S6 to fix `op_chain_100`.
4. S2, S5, R4 pipelining or lockstep for any of the 13 cases.
5. More workers for the 100- and 200-transistor transients.
6. The phased loop's speedups (K2) until they are rerun in one container and with K1's cost; the emulator's devices cost about nine times more.

## 10. Not settled

- Nothing here ran K1, replay or S1 inside the core. The device-stage timing uses measured pending counts, but the moved devices are neighbours at random positions, not real waveforms.
- Why the core loses to a shuffled mesh is inferred from KLU's behaviour, not traced in our code.
- S1 on Zen 4, whose gathers are slower; 1.3x is a guess.
- Assembly at a quarter of today's cost, for 24 columns, remains argued.
