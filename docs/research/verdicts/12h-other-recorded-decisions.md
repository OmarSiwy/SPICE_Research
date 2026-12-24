# Verdicts: every other recorded decision, in one table

docs/DECISIONS.md holds about 270 entries. Those with a cost, an open end or a lesson have their own verdict in 12a to 12g, 12i, 13 and 14. The rest are here, each with its verdict and whether its reason still holds. "Holds" means that nothing in rounds 1 to 5 or on `main` at 12c8d9b contradicts it.

| Decisions | What was decided | Verdict | Reason, and does it hold |
|---|---|---|---|
| F1 | Gompute copied into the tree | DISCARDED | The network refused the pinned URL. V1 pinned it by hash once `zig fetch` worked from a local checkout |
| F3 | Math functions reach kernels as `exec.math` | TAKEN | One import, not a member on every lane type. The new kernels carry their own table-free `exp` and `log`, so the rule now covers only hand-written models |
| F9, O1, O3, O4, O5, O6, O8, O9 | ESpice's output layer copied with six boundary files | TAKEN | See D-O2. O4's lesson: without one line, 14 tests were compiled into nothing and nobody was told |
| F10, F16, F17, F19, L9, L10, D14, R3, R10, R11, R13, RM3, RM7, SS4, SS6 | Where files and modules sit; the build graph as data | TAKEN | No effect on speed. A sibling import that analyses may not make caused two moves (SS6, P2's separate flow) |
| F11, V5, D7, R29 (review) | Contracts checked by presence, later by exact signature | TAKEN | Six functions the analyses call on a technique are still unchecked; it matters the day a second technique exists |
| F12, V4, D15, B6, W5 | The probe's clock and what each region holds | TAKEN | Reason will fall away with threads that stay awake: see BN-Probe |
| F14, G1, G6 | Card oracle skipped without a card, later one bitwise test per entry on four cards | TAKEN | The Debug program still stops on the cloud's sandboxes, cause unknown; the ReleaseFast one is the gate |
| F15, L4 | Only SPICE's own accuracy options | TAKEN | Owner's rule. It decides P3, the values-only iteration, the bypass key and the held-factor confirm |
| F18 | No environment variables, every kernel has a card entry | TAKEN | The second half stopped being true with the production models (D-ML4) |
| O7 | Round trip through independent readers | TAKEN | Red on eight broken writers first |
| D1 | VerA's contract with sixteen changes | TAKEN | Its `SimState` and retained state would tie an evaluation to the iteration. PLAN now allows `seed` and the DC pattern and nothing else |
| D2, D20, D21 | Own small scalar family over the lanes | TAKEN | One body is oracle and vector code. Production models use VerA's own family; the straight-line kernels use neither |
| D4 | Every device field an f64 | TAKEN | One code path for cards and columns. It costs 18 models that remember wide integers or arrays (BENCH 11) |
| D5 | One staging column per output, fixed order | TAKEN | 142 columns for BSIM4 of which a kernel needs 24: the layout stays, the count falls (PLAN step 2) |
| D6 | Card entries written by hand | OPEN | See D-F4 |
| D9 | Residue of the family measured by hand | TAKEN | 80 against 80 instructions at width 4; repeat for the kernels that matter (T-Codegen) |
| D10, D12, D18 | Circuit without device types; exact batch sizes; hot planes apart from the cold description | TAKEN | Holds |
| D16, D19 | A produced NaN compares as a class; model values within 1e-12 | TAKEN | Holds |
| S1, S5, S6 | Scheduler on plain data; symbolic step once a pattern | TAKEN | Holds |
| P1, P2, P7, P11, P12, G3 | Machine file with evidence; example files that favour the host; a card without its oracle only by pin; purity by types | TAKEN | Holds. P2's files are superseded by calibrated ones |
| P8 | f32 preconditioner only under a scaled condition of 1/eps | TAKEN | A real grid was 1.2e9 raw and 1.8e6 scaled, so the scaling is what admits it |
| L1, L11, K7 | Dense LU first, then only as a pin | TAKEN | It is the sparse solver's judge. ESpice measured dense 2 to 4x slower at small sizes |
| L6, L12 | Requirement codes checked at compile time | TAKEN | Two device codes are still unchecked (request 13) |
| L7 | An internal unknown is tested as what its layout record says | TAKEN | See D-L7 and HF12; until then as a current, which was wrong for BSIM4 with resistance networks |
| L13, B9, T15, SS12, K20, TK9, ML6, P14, W1, W6 | File lists, style exemptions, shared helpers | TAKEN | No performance content |
| B1 | Rings in place of chains, and a failing case kept | TAKEN | The failing case found the ordering bug (D-K5). Keep one case that hurts |
| B2, B3, B7, B12, W4 | Shape of a case, a gap case and the report | TAKEN | Holds |
| B5 | Another machine's factor rate as the ceiling | DISCARDED | Calibrated files replaced it, and gave our own rate: see D-B4 |
| B10 | Case sizes chosen to suit dense LU | DISCARDED | Resized under sparse LU |
| B11 | An ensemble draws the supply, not the devices | OPEN | See D-B11 |
| R1 | One table of known gaps | TAKEN | See T-Gap |
| R2 | A6 and S4 outside `src/analysis/` | OPEN | They could not compile as analyses then. Transposed solves exist since SS2; A6 moved on 23 December 2026 (`src/analysis/tnoise.zig`), S4 is left |
| R4 | ngspice's truncated error constants | TAKEN | Exact 1/12 and 2/9 move the steps off its grid |
| R6, R12, P10 | Earliest crossing by bisection; crossings and breakpoints within the grid's resolution merged | TAKEN | Without P10 a clock ticked twice on a zero-length step |
| R7 | Defect at two Gauss points, charge carried between steps | TAKEN | Resetting the ledger made the audit 2.3 to 4.7x worse in round 3 |
| R9 | The estimator asks, the caller runs | TAKEN | The right shape for an optimiser too (ES15-Gen) |
| R14, R15, T16, M3 | Stubs and first forms | DISCARDED | Superseded by K14, T3, ML7, ML1 |
| K4 | A failed lane re-pivots alone | TAKEN | Refined by K22 and K23 |
| K6 | Seven ESpice levers left out | OPEN | Panels and tiles came back (K12, K24); tape, threads, rescue pivots: D-K6a, D-K6b, D-K6c |
| K8, K9 | Counts for the planner; plain `u32` tables shared with the card | TAKEN | Holds |
| K10, K13, K22, K23 | Trials that prove a lane would have chosen these pivots | TAKEN | See D-K2 |
| K21 | Sorting costs lanes that fall back 20 to 25% | DISCARDED | The fallbacks went away with K22 and K23 |
| V1 to V3, V6 to V8, M1 | Pins by hash, no silent fallback, one layout accessor, options checked at the edge, pinned machine code | TAKEN | V3 is why a missing body is noticed. V8's pairs leave out the dominant kernels |
| C1, C4, C7, C8 | The ladder per lane, published point always the unmodified circuit's | TAKEN | Missing rungs: D-C2, D-C3, D-C3o |
| C9 | Oracles for the ladder | TAKEN | Notes that no circuit of the five toy models needs source stepping: try with BSIM4 |
| T1, T4 to T7, T9 | Waveforms, one restamp a step size, a clock per lane | TAKEN | T4: linearising twice counted a current twice, seen as 4.15 V |
| T8 | An event checked by one evaluation | TAKEN | Rule O-TI |
| T11 | B5 measured by counts | OPEN | See D-T10 |
| T13, ML8 | ngspice's transients as fixtures, tolerance ten times what was measured | TAKEN | All quiet decks; the busy set is outside `zig build test` |
| T14 | Transients start from a kicked ring | TAKEN | No case then depends on noise to leave a balance point |
| SS1, SS2, SS7 | Complex as two real planes; transposed solve on the same factor; ports as sources | TAKEN | Holds |
| M2, M12, ML5 | Four default models, tested on every build | TAKEN | Holds |
| M4, M8, M9, M10, M11 | Prepared cards, collapsed unknowns, multiplicity, white noise, two ngspice oracles | TAKEN | M8 was the largest early gain: 18 unknowns a BSIM4 to 4, the factor from 31 to 46% of the run to about 1% |
| M7, ML2 | One point a call; later one call a chunk, width 1 | DISCARDED | Refused width 4 because unsorted batches were slower. The straight-line kernel runs 8 wide with no sorting (PLAN 1A) |
| ML3 | Library and inline builds bitwise equal | TAKEN | Notes a run that proved nothing (a float mode set in the wrong scope), so that nobody cites it |
| ML7, ML9, ML10 | Device state committed on accepted steps; production models in bench and small signal | TAKEN | Costs the extra evaluation of D-ML7a |
| TK2, TK3, TK4, TK5 | Cells first, mesh in the plan's float, a residual test from SPICE's options, at most half of F/nnz less 4 steps | TAKEN | TK5's limit is 1 on thin circuits, so N2 falls back there by design |
| TK6, TK7 | N2 counted as proven; solve forms wired under a pin | TAKEN | Proven on two DC meshes only |
| P1, P7, P11 (steady), P12 | One periodic analysis with two solvers; a case may pin what the planner cannot know | TAKEN | RQ-39 |
| P2, P8 (steady) | Fixed trapezoid grid; one transposed solve for noise | TAKEN | D-P2f, D-P8o |
| G2, G5, G7, G8 | One launch path, code sent as patches, bench priced on any file, no production model on a card | TAKEN | G8's reason (that phase's build budget) has fallen away: D-ML4 |
| W2, W3 | One dense solve, one acceptance test | TAKEN | W3 is right for fresh factors only: R1-A4r |
| BA2, BA3, BA4 | Cancelled and refused rows | TAKEN | Before it, undefined memory was published as a result |
| BA5 | Peel the pencil before pole-zero | TAKEN | A cut that hides scattered infinite roots also dropped 20 real zeros |
| BA6 | AC sensitivity evaluates only declared parameters | TAKEN | 1,367 to 88.5 ms; 18 times too many lanes had been run for NaN columns |
| SC2 | Which charges bound the step, a rule per model | TAKEN | Read from ngspice's source; a new model needs its row, judged by pairs: for bipolars, JFETs and the power MOS the sum at a node was better (NG-StepRows) |
| ST2, ST3 | Ten iterations for a guessed start; the mesh exclusion removed | TAKEN | D-ST4 |

**Reasons that have fallen away** (the builder was right on the day): F5 and A2 (sibling threads), F6 (4,096 of a cheap item), M7 and ML2 (unsorted vector batches), SS5 (cold lanes without vectors), C3 (no model read `gmin`), G8 (a build budget), D22 (one core has no lines to move), K15 (one block a session), RM6 (64 outputs as a stand-in for "dear"), A1's refusal to fold the product (several workers on small circuits), B4's ceiling (our own rate). Each has its verdict: search the id in [the ledger](../ideas.tsv).
