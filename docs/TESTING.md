# Testing

The oracle map of this repository as it stands: what can go wrong, the
independent thing that says it went wrong, the file that checks it, and the
tier the check runs in. The main bug class is a wrong number with no crash,
so every row names an oracle that does not recompute the answer the way the
code does. A test that is new is seen red on a deliberate break before it is
trusted green (the break is described in the commit that adds it). A stubbed
body is never a skip: it is a row of the known-gap table at the end, whose
check runs and is expected to fail.

Sources: build brief 4.10 (the oracle table, the known-gap rule); ESpice
`AGENTS.md`, "Testing" (named markers, name lists not counts, tiers); the
owner's `test-plan` skill (oracles first, tiers, exit criteria).

## Tiers

| Tier | Budget | Command | Holds |
|---|---|---|---|
| pre-commit | under 10 s | `python3 tools/check_style.py src tests bench tools build build.zig`; `python3 -m ziglang build` | the style gate (0.1 s); every test root and research program type-checked |
| merge | under 15 min | `python3 -m ziglang build test` (also with `-Doptimize=ReleaseFast` and with `-Dprobe`), `bench`, `hotpath` | everything below: unit tests in every module, the suites under `tests/` (those marked `both` with the probe in and out in one run), the compile-fail cases, the assertion death cases, the codegen probe with pinned verdicts, the PTX check, the known-gap table, the bench's suite, and every bench case once; the registry pickup test, by the gate's `style` job |
| nightly | hours | `python3 -m ziglang build test` on a machine with a CUDA device | the GPU oracle (it compares only where a device opens); the kill experiments of docs/RESEARCH.md that need no GPU, run by hand |

Gate on the exit code, never on a piped tail.

## Bug classes, oracles, files

| What can go wrong | Oracle | Where | Tier |
|---|---|---|---|
| A replayed transistor read off a wrong line, one that sleeps outside its budget, a step or an answer that replay or the worker count moves | plain sums over a stage that evaluates everything; the remainder of a quadratic device in closed form; the loop publishing the same point; the grid solved again to convergence | `tests/replay.zig`, `src/solver/nonlinear/budget.zig` | merge |
| A session's kept memory that changes an answer, is shared wrongly by two sessions, or keeps what a failed run asked for | the same run on the test allocator, bytes compared; a system allocator that counts; every request of a run refused in turn | `tests/kept_memory.zig`, `src/run/memory.zig` | merge |
| A hot path that allocates a step, hands its memory back between runs, runs scalar, or answers by worker count; an analysis that no longer completes on a kind of circuit | counts, never a clock: allocator calls at one and two lengths, page faults and system calls of every run after the first, the disassembly's loops by source function, the answer's bytes at 1 and 2 workers, over 6 circuits and 14 analyses; today's fails listed by name, the list compared with branch `main`'s | `tools/hotpath/` (`zig build hotpath`) | merge |
| A wrong number on the shared circuit: a device | fixtures generated from the collection's `scripts/` (`tests/fixtures/generate.py`), never retyped | `tests/devices.zig`, `tests/assembly.zig` | merge |
| A wrong operating point | `tests/fixtures/operating_points.zon`, within the acceptance test's own bound | `tests/slice.zig` | merge |
| A production model mapped wrong (the card, the rows, the partials' order, `$mfactor`, the collapse) | ngspice 47 loading the same `.va` through OSDI, and ngspice's own C BSIM4 on the deck's card, per circuit: inverters at seven inputs, one with the resistance modes on, five-stage chains, mirrors (one with m = 2), differential pairs, BSIM4 and PSP103 (`tests/fixtures/models/generate.py`, never retyped); also the ladder's rung against ngspice's log and, under OSDI, ngspice's unknown count | `tests/models.zig`, `tests/fixtures/models/circuits.zig` | merge |
| A production model's partials disagreeing with its values; its values moving with the lanes carried or with where a batch is cut; its state protocol | central differences of the library's values-only entry; the full evaluation bitwise; a chunk of points against each point alone, bitwise, in every entry; a model of commit, discard, snapshot and restore; at a step's end a rejected lane's state bit for bit as before and an accepted lane's as `accept` alone gives (two lanes) | `tests/models.zig` | merge |
| A card the model refuses accepted, or the reverse | the model's own declarations (`bsim4va.va`: names, integer parameters, `from` ranges, its instance fields), through the library's status | `tests/models.zig` | merge |
| A mislinked model library (another ABI version or model) | the ABI's own description: versioned symbols (a mismatch does not link) and the start check of the layout record, eight mutations each refused | `tests/models.zig` | merge |
| A wrong operating point reached through the continuation ladder | closed forms of the bench's chain, each stage solved to the last bit and checked against ngspice 47 (MOS level 1) when generated (`tests/fixtures/ladder.py`); the collection's operating point | `tests/continuation.zig` | merge |
| A point called an operating point where the currents do not balance | the one operating point of a bipolar trigger, from random starts, by Newton, shooting, harmonic balance and a transient's first step; ngspice 47 at six inputs of the deck that came back at -330 kV (with `gummel_poon`); Ohm's law for the row and the current named; each lane alone, bitwise; the ladder's own bound where nothing balances | `tests/balance.zig`, `tests/slow/balance_starts.zig` | merge |
| A sweep joined from two branches of a circuit with hysteresis | every point solved from the one before, one after the other; ngspice 47's sweeps up and down (with `gummel_poon`) | `tests/balance.zig` | merge |
| A ladder that starts where plain Newton converged, or moves its point | the spine as it stood before the ladder, written out stage by stage, bitwise | `tests/continuation.zig` | merge |
| A rung schedule that is not ngspice's | `cktop.c`'s `dynamic_gmin` and `gillespie_src` transcribed by hand and run on scripted outcomes; `niiter.c`'s nodeset release | `src/solver/nonlinear/continuation.zig` | merge |
| Nodesets held loosely, moving the point, selecting the wrong state, or costing with the circuit's size | the hold's bound (its current over 1e10 S); the closed form with and without them; a latch's three states in closed form (ngspice reaches the same from the same nodesets); the entries that changed, counted from the planes | `tests/continuation.zig` | merge |
| Limiting refuses an iterate no limiter moved, or accepts one it did | ngspice's limiters return the new voltage where it equals the old; `DEVpnjlim` by hand; ngspice's steps on a supply mesh no source holds | `tests/limits.zig` | merge |
| Wrong MOS limiting | ngspice's `DEVfetlim`, `DEVlimvds` and their order in `mos1load.c`, transcribed as scalar branchy code | `src/kernel/limit.zig` | merge |
| A late rung that reports a point which is none, or that a neighbour lane moves | the point every other rung reaches; each lane bitwise its run alone; nodes that only capacitors reach at the capacitors' ratio by hand, and failing without them; the schedule of `new_gmin` step by step | `tests/late_rungs.zig`, `src/solver/nonlinear/continuation.zig` | merge |
| The ladder's counts move with workers, or miss a rung | the records summed by hand against the `converge` items; one worker against three | `tests/continuation.zig` | merge |
| A wrong Newton point with no crash | an independent KCL residual written from section 3's equations | `tests/slice.zig` | merge |
| A wrong linear solve | the scaled residual recomputed from `A`, Higham's backward-error bound (threshold pivoting's multipliers for sparse LU); dense LU's solution within the condition number times both backward errors; the default against dense LU on the shared example | `tests/slice.zig`, `src/solver/linear/dense_lu.zig`, `src/solver/linear/sparse_lu/root.zig` | merge |
| A wrong sparse structure or count | closed forms on a grid and an arrow (natural order against minimum degree); a dense boolean elimination of `P A Q` | `src/solver/linear/sparse_lu/symbolic.zig`, `minimum_degree.zig`, `transversal.zig` | merge |
| A replay that is not the factor it replays; a pivot check that does not fire | the fresh pivoted factor's own elimination, bitwise where the pivots agree; a hand-worked matrix that needs a pivot change, the fallback counted; a supply chain whose rail must not take the pivots | `src/solver/linear/sparse_lu/root.zig`, `pivot.zig` | merge |
| A wrong device derivative | a central finite difference at random voltages | `tests/devices.zig` | merge |
| The residual-only mode disagrees with the full evaluation | the full evaluation, bitwise | `tests/devices.zig` | merge |
| A wide kernel differs from scalar | the width-1 instantiation, bitwise, NaN and infinities included | `tests/kernels.zig`, `tests/devices.zig`, `src/solver/linear/dense_lu.zig`, `src/solver/linear/sparse_lu/root.zig`, `src/solver/integrate/coefficients.zig`, `src/solver/integrate/dense_output.zig` | merge |
| The wide body is not SIMD | a packed 256-bit divide in the emitted assembly | `tests/codegen.zig` through `build.zig` | merge |
| An abstraction on a hot path leaves residue, or a body is not vector code | the same arithmetic by hand, explicit `@Vector(4, f64)` at width 4, each pair's verdict pinned: the scalar family (RT) at widths 1 and 4, the sample and sum bodies through `exec.mapRange`, `y = A x`, the dense LU's and the replay's lane solves | `tests/codegen.zig` through `build.zig` | merge |
| A plan's choice runs without the body it names | the rule that nothing is a silent fallback: each pinned item refuses its batch and its rows publish NaN | `tests/spine.zig` | merge |
| A user's accuracy option out of range reaches a solver | `core.accuracy.invalidOption` | `tests/spine.zig` | merge |
| A lane's first factor on trial is not its own | the lane factored alone, bitwise; a hand-worked lane whose trial fails; lanes that all re-pivot onto one sequence (one fresh factor, pairs counted) and random lanes re-pivoting onto two, trials held and refused, each against its run alone at every width and worker count | `src/solver/linear/sparse_lu/root.zig` | merge |
| The Newton matrix or residual pulled at the touched slots differs from the plane-by-plane sums | plain scalar sums over every slot and row from the full pull maps, bitwise, DC and transient, zeros of both signs and a NaN cell, every width and worker count; `core.pattern.subset` against `build` on the subset's contributions | `tests/assemble.zig`, `src/core/pattern.zig` | merge |
| A node taken out of the matrix that changes an answer, a source current, a count or a lane | the same run with the whole matrix pinned: iterations, ladder and step record equal, values within a thousandth of Newton's `reltol`, for every kind of source, each sweep, method, grid, rung, nodeset, a window, a digital boundary; each lane alone, bitwise; the reason and the whole run's bits where the matrix is kept; dense elimination for the step itself; the whole assembly's bits for the entries, over several chunks; the plan's rule by hand. Seen red with a moving source's column left out, with only lane 0 asked whether it moves, and with every analysis admitted | `tests/reduced.zig`, `tests/assemble.zig`, `src/solver/linear/reduction.zig`, `tests/placement/cases.zig` | merge |
| A wrong ordering, or wrong counts under it | a dense bitset elimination of the ordered matrix (nnz(L+U), F, depth, widest front, supernodes) under both orderings on the bench's SRAM arrays, its ring and one real sky130 block's pattern; the elimination game (`tests/fixtures/fill_pairs.py`) on a 16 by 16 grid; nested dissection's growth from 64 to 128 against minimum degree's and the grid's `k^3`, its depth under half minimum degree's | `tests/orderings.zig`, `src/solver/linear/sparse_lu/nested_dissection/root.zig`, `symbolic.zig` | merge |
| A cost or an answer that depends on the order nodes were declared in | a metamorphic relation: 100 random numberings of a supply mesh with cells and of an RC chain in a transient step cost within 1.3x of each other, satisfy their own rows (the residual recomputed from the slots) and give the first one's solution; a grounded source moves exactly two pivots off the diagonal | `tests/numberings.zig`, `src/solver/linear/sparse_lu/transversal.zig`, `numbering.zig` | merge |
| A lane whose pivots, form or order follow the lanes beside it | each lane alone through the same history, bitwise: one worked by hand (a re-pivot in a slot of its own or on the planes, a singular matrix, a regular one), 10 rounds of random regular, re-pivoting, singular and NaN matrices, real and complex, at every width, at most one slot a lane; the solve forms beside a lane that re-pivots; one row against 20,000 on a grid where their sum would buy nested dissection; shooting lanes at twelve supplies | `src/solver/linear/sparse_lu/root.zig`, `src/solver/linear/direct.zig`, `src/run/admission.zig`, `tests/steady.zig` | merge |
| A lane of a batch on the thin factor's order that is not its run alone | each lane alone through the same calls, bitwise: random chains with NaN lanes at 1 to 75 lanes; the RC-wire matrix, 1,094 unknowns, with a lane the order refuses, over two rounds; a transient at four supplies through the spine; every width, one worker and three | `src/solver/linear/sparse_lu/lanes.zig`, `src/solver/linear/thin.zig`, `tests/numberings.zig` | merge |
| A thin factor shared by workers that is not one worker's | the plan of one worker, bitwise, verdict and growth too: random chains with wires and planted NaNs, cut for 1, 2, 4 and 16, on pools of 1 to 7 whose size changes between a factor and its solve; a transient through the spine on 1 to 4 workers | `src/solver/linear/sparse_lu/lanes.zig`, `tests/thin_crew.zig` | merge |
| A row read before it is solved, or rows run together that are not alike, in the thin factor's lanes | the general factor's answer and the residual on 100 random numberings of an RC chain and of a bare chain, at an operating point and in a step; groups of eight bitwise a row at a time; the same transient and warm sweep through the spine with minimum degree pinned: the same iterations and steps, answers within ngspice's bound, two workers' bytes one's | `tests/numberings.zig`, `src/solver/linear/sparse_lu/lanes.zig`, `independent_sets.zig`, `tests/placement/cases.zig` | merge |
| A pruned search that misses a row; a resumed fallback that is not the fresh factor | the search with nothing cut, row set for row set and structure for structure; the fresh factor from its first step, bitwise, real and complex, from the order's own sequence and from one that had left it | `src/solver/linear/sparse_lu/symbolic.zig`, `root.zig` | merge |
| A supernodal factor or solve that is not the column walk | the column walk (`refactorLanes`, `solveLanes`), bitwise, real and complex, on random MNA systems and grids, at widths 1, 2, 4 and 8 | `src/solver/linear/sparse_lu/root.zig` | merge |
| A solve form off replay, a wide form off its narrow one, a shared factor off its copies | replay within 2^-30 relative (diagonally dominant matrices, real and complex, both orderings); the width-1 instantiation, bitwise; the factor copied into every lane, bitwise; each partitioned-inverse factor adds no entry (a boolean closure) and one step more would; every block gathers only from lower levels | `src/solver/linear/sparse_lu/solve_forms.zig` | merge |
| A single-precision factor wrong, or a preconditioner admitted past its format | the double factor through the same path within 2^-12; the width-1 single factor, bitwise; the condition test at both sides of `1 / epsilon` | `src/solver/linear/sparse_lu/solve_forms.zig`, `src/solver/linear/cache.zig` | merge |
| A factor refreshed when its key stands, or kept when it moved | keys counted by hand per lane (one ulp and the sign of zero included); a device-free transient whose factors equal its restamps and stay under half its iterations, and one with a device that factors every iteration | `src/solver/linear/cache.zig`, `tests/transient.zig` | merge |
| The planner's ordering or solve form against its rule | tables by hand: the ordering by the counts on the objective that binds (pairs on the host, depth on a card); the solve form by thickness and the right-hand sides one factor serves, against host rows | `tests/placement/cases.zig` | merge |
| A lane leaks into its neighbour | each lane bitwise equal to its run alone | `tests/kernels.zig`, `tests/assembly.zig`, `tests/spine.zig`, `tests/continuation.zig` (lanes on different rungs), `tests/transient.zig` (lanes on their own grids), `src/solver/integrate/companion.zig`, `src/solver/integrate/clock.zig`, `src/solver/linear/sparse_lu/root.zig`, `src/kernel/limit.zig` | merge |
| Thread nondeterminism | one worker and N workers give the same bytes | `tests/kernels.zig`, `tests/assembly.zig`, `tests/schedule.zig`, `tests/spine.zig`, `tests/continuation.zig`, `tests/transient.zig`, `tests/probe_counts.zig`, `tests/window.zig` (every width, several runs a worker count), `src/exec/pool.zig` | merge |
| A window of steps that is not the loop's Newton, or publishes a step ngspice would not | at one lane the loop itself, bitwise, with crossings, by both rules; a certificate per accepted step, from the published points alone (`niconv.c`'s test, the truncation bound, the clock's own proposal); round 5's counts as bounds; the loop bitwise where a device reads its state | `tests/window.zig`, `src/window/grid.zig`, `src/window/sweep.zig` | merge |
| A hand-off between threads missed, early or never woken | a counter passed between threads without an atomic, polling and sleeping; a run whose helpers never come | `src/exec/flag.zig`, `src/exec/pool.zig` | merge |
| The bench's counts move with workers or repeats | the first run on one worker; with the probe out, every count zero (a transient sweep among the cases, so `step_control` and `commit_snapshot` are counted) | `tests/bench.zig`, run with the probe in and out by one `zig build test`; every bench run | merge |
| A bench case file not picked up, or a case with no file | the directory listed at run time against the generated registry | `tests/bench.zig` | merge |
| Dependence on names, order or scale | metamorphic: rename, reorder, scale every current | `tests/slice.zig`, `tests/schedule.zig` | merge |
| Pull assembly wrong | a naive scatter in contribution order; a hand-worked pattern | `tests/assembly.zig`, `src/core/pattern.zig` | merge |
| Junction limiting not ngspice's | `DEVpnjlim` transcribed with its branches | `src/kernel/limit.zig` | merge |
| Wrong integrator order | observed order on an RC decay (even and uneven grids) and a ringing RLC, against their closed forms | `src/solver/integrate/coefficients.zig` | merge |
| A transient off its closed form | an RC driven by a ramp and a ringing RLC in closed form, the worst error between bounds in `reltol^(2/3)` (ngspice's control makes `h^3` proportional to reltol) and falling with reltol | `tests/transient.zig` | merge |
| The loop's integrator not the one its order claims | observed order on fixed grids inside the loop: 1 for backward Euler, 2 for the trapezoid and Gear-2 | `tests/transient.zig` | merge |
| A wrong transient on the shared circuit | the collection's hand-worked runs (`scripts/models.py` `tran`, backward Euler, trapezoid, Gear-2, 10 steps) through `tests/fixtures/transient.py` | `tests/transient.zig` | merge |
| Charge created or lost by the companion | a floating capacitor island: every node's charge as it started, within Newton's acceptance | `tests/transient.zig` | merge |
| A source edge stepped over | every pulse corner an accepted time, bit for bit | `tests/transient.zig` | merge |
| A published point that is not its step's solution | ngspice's own steps with Newton 1e4 times tighter, and the truth (two refined runs extrapolated to a step of zero) | `tests/ngspice_transient.zig` | merge |
| An operating point or a sweep further from the truth than ngspice's (SC8) | a BSIM4 chain's sweep solved fully by two routes of ngspice's 3.6e-11 V apart, and ngspice's own default distance from it as the bound; AC, noise and sensitivities against those on a point solved 1e6 times tighter; Newton on `x^2 = 2` by hand | `tests/ngspice_static.zig` through `tests/fixtures/ngspice_static.py`, `src/solver/nonlinear/newton.zig` | merge |
| A periodic solve that drops its last updates (SC10) | harmonic balance with more harmonics solved fully, sure by fewer harmonics and by the settled transient extrapolated to a step of zero; the same grid solved fully; what the code did before, recorded | `tests/periodic_truth.zig` | merge |
| Noise that is not ngspice's (NO2), or silently too low (NO1) | ngspice's densities and integral on a BSIM4 amplifier, a diode and a mirror, 1 Hz to 1 GHz, to 1e-3; what an analysis leaves out named in the report and in `advise` | `tests/device_noise.zig` through `tests/fixtures/ngspice_noise.py`, `tests/advise.zig`, `src/small_signal/flicker.zig` | merge |
| A device parameter's derivative wrong, or given where there is none (SN1) | the circuit built again with the parameter at four values, each solved, and their five-point difference, to 1e-6 at DC and 1e-5 over AC; the model files' own aliases, defaults and collapses for the refusals | `tests/device_sensitivity.zig` | merge |
| The time loop not ngspice's | ngspice 47 on four decks a committed generator writes (an RC pulse train, a rectifier with EM1, an inverter chain with SQL, a CMOS chain of the production BSIM4 against ngspice's own C BSIM4): the same accepted points, rejections and iterations at the default control, values within each fixture's tolerance capped and not (decision 6.12; the reasons in the fixture) | `tests/ngspice_transient.zig` through `tests/fixtures/ngspice_transient.py` | merge |
| The first iterate not ngspice's | the line through two points worked by hand; the inverter chain's agreement with ngspice, which moved from 5.4 mV to 7.6 uV with it | `src/solver/integrate/past.zig`, `tests/ngspice_transient.zig` | merge |
| ngspice's step rules transcribed wrongly | `cktterr.c`'s bound on charges with known divided differences; `dctran.c`'s accept, order, landing and failure rules case by case | `src/solver/integrate/policy.zig`, `src/solver/integrate/clock.zig` | merge |
| A wrong error constant | the one-step charge error on `q = t^(p+1)`, exactly `C h^(p+1) (p+1)!` | `src/solver/integrate/coefficients.zig` | merge |
| A wrong dense output | a cubic trajectory reproduced; the midpoint error `h^4 x'''' / 384` on `exp(-t)` | `src/solver/integrate/dense_output.zig` | merge |
| An event located late, early or not at all | cubics built from their roots, the earliest of three; a crossing on a dense output at a known time | `src/events/locate.zig`, `src/solver/integrate/dense_output.zig` | merge |
| A breakpoint passed, or a sliver step left | hand arithmetic on edges, bounds and the resolution | `src/events/breakpoints.zig` | merge |
| Decision 6.12 applied wrongly | the decision as the brief states it, case by case | `src/events/locate.zig` | merge |
| A stage point commits device state | the types: a stage holds a read-only view; writing through it must not compile | `tests/compile_fail/stage_commits.zig`, the comptime checks of `src/events/state.zig` and `src/solver/integrate/root.zig` | merge |
| A rejected step leaves state behind | a model of the protocol: the committed plane before the step, bitwise; a production model's state on a rejected lane at the step's end (`assembly.acceptStep`) | `src/events/state.zig`, `tests/models.zig` | merge |
| A point set that is not what it claims | the standard normal's moments within five standard errors (fixed seeds); one seed, the same bytes; a replicate independent of the replicate count | `src/estimate/points.zig` | merge |
| A wrong level allocation or telescope | hand arithmetic that meets the target variance exactly; a geometric series in closed form | `src/estimate/levels.zig`, `src/estimate/combine.zig` | merge |
| A wrong importance weight | a normal tail `erfc(3 / sqrt 2) / 2`, estimated within five standard errors; the weight at the shift by hand | `src/estimate/combine.zig` | merge |
| A registered candidate drifting: B4 | plain Monte Carlo on independent points, which B4 must match without bias, and the biased coarse level it must not: on a toy whose levels are Newton budgets, and on a chain whose cheap level is one chord iteration on the shared nominal factor (16,000 points); each lane on the shared factor within the acceptance bound of its own Newton, a lane that leaves it bitwise the incumbent's; the shared solve bitwise each right-hand side's single-lane solve at every width and worker count, a singular factor refused | `src/estimate/multilevel.zig`, `tests/shared_factor.zig`, `src/solver/linear/sparse_lu/root.zig` | merge |
| A registered candidate drifting: P1 and P2 | every instance evaluated (bypass off, one worker, width 1), bitwise: the staged cells and limited points of one batch of every model of the build through iterates that move every node, one node or nothing, a lane's field set and state committed between, at 1 and 3 lanes, widths 1 and 4, 1 and 2 workers; op, dc and tran through the spine on an SRAM and a BSIM4 chain, every value, iteration and step count; the evaluations counted by hand on nine instances in three states; the selection's word compare at every length through three vector widths, its first-occurrence table against a quadratic scan, the widest gaps against a sort | `tests/bypass/stage.zig`, `tests/bypass/spine.zig`, `src/solver/nonlinear/bypass.zig`, `src/device/assembly/bypass.zig` | merge |
| A registered candidate drifting: P4 | the unchanged acceptance test: the collection's operating point of the shared example; Newton's point from zero on a BSIM4 chain and the square-law chain, within the acceptance bound, in fewer Newton iterations; the waves of a chain by hand; the graph's matching and levels by hand (a torn rail, a cycle, parallel components, a cut edge, no zero-free diagonal); supply meshes that drop, and rails no ideal source holds, against the ladder and the rail by hand; the memo's copies counted by hand; a sweep on an allocator that hands out NaN; each lane of a batch bitwise its own run, at every width, 1 and 3 workers (`tests/wave_lanes.zig`) | `tests/wave_order.zig`, `src/solver/nonlinear/wave_order.zig` | merge |
| A registered candidate drifting: S4 | brief 4.10's oracle: a closed-form envelope | known gaps, `tests/known_gaps/` | merge (expected failures) |
| A registered item's declarations drift from the planner's | `plan.Item` and `Item.class`; every item but the host-ceiling gate has one file | `tests/registered.zig` | merge |
| Wrong placement | table-driven cases including ESpice's `placement.tsv`; purity by types and compile-time evaluation | `tests/placement/` | merge |
| A backend trusted before it is proven | the `oracle_passed` flag; the planner never auto-places without it | `tests/placement/cases.zig`, `tests/placement/machines.zig` | merge |
| A non-conforming analysis, technique or device file | it fails to compile with the intended message; a new file is picked up | `build/modules.zon` (`compile_fail`), `tests/registry/pickup.py`, `tests/registry/lists.zig` | merge |
| An unmet requirement code | a compile error naming the codes; the README matrix reproduced | `tests/compile_fail/requirement_unmet.zig`, `tests/spine.zig` | merge |
| A missing assertion | death cases: the process aborts on the assertion | `tests/asserts.zig` | merge |
| The probe costs something when off | zero-sized types and a FOLDED codegen pair | `tests/probe_off.zig`, `tests/codegen.zig` | merge |
| A result garbled by the output layer | readers written from RFC 4180 and the ngspice manual | `tests/output_round_trip.zig`, `tests/spine.zig` | merge |
| A kernel missing from the GPU image | the PTX holds every entry the slice launches | the PTX check in `build.zig` | merge |
| A GPU kernel differs from the host | the width-1 host run, bitwise (a produced NaN equal as a class), on the card, one test per exported entry and a coverage test both ways | `tests/gpu_oracle.zig` (`zig build oracle` installs it as `gpu-oracle`; DECISIONS G1) | in `zig build test` (the card half skipped without a CUDA device); on a card host by `gpu-oracle`, passed on an L4, an A100 and an H100 (research/gpu/REPORT.md) |
| A known gap closes without anyone noticing, or a document lists stale ones | the gap runner; the table rendered into this file | `tests/known_gaps.zig` | merge |
| A wrong complex factor or solve | dense Gaussian elimination with partial pivoting in complex arithmetic; the scaled residual against Higham's bound; `std.math.Complex` for each element operation | `src/solver/linear/sparse_lu/root.zig`, `element.zig` | merge |
| A wrong transposed solve | the scaled residual of `A^T x = b` recomputed from `A`, real and complex | `src/solver/linear/sparse_lu/root.zig` | merge |
| Complex lanes leak or differ from width 1 | each lane of a complex batch, one of them fallen back, bitwise against its factor alone | `src/solver/linear/sparse_lu/root.zig`, `tests/small_signal.zig` (a frequency against its one-point sweep, 1 and 3 workers) | merge |
| A wrong eigenvalue or a spurious zero | eigenvalues hidden by a similarity, a singular `B`, an RC's `-1/RC`, a bordered pencil with no finite zero; the size limit an error | `src/solver/linear/dense_eigen.zig`, `tests/small_signal.zig` | merge |
| A wrong AC response, two-port, pole or transfer function on the shared circuit | the collection's `scripts/s04_ac.py` and `s01_dc.py` through `tests/fixtures/small_signal.py`: phasors at 7 frequencies, the closed form over a decade, the gain peak, `ypar`, the Thevenin pole pair, the gain and output resistance | `tests/small_signal.zig` | merge |
| Poles or zeros lost or invented on a cascade | the core's AC sweep, one complex factor a frequency: `H(jw)` is `K prod(jw - z) / prod(jw - p)` with one `K` (1e-6) on a five-stage amplifier, bridged and not; the stages' own zeros `g / C` at 1 to 50 stages; a ladder has none | `tests/small_signal.zig`, `src/solver/linear/dense_eigen.zig` | merge |
| A pole or zero of a large circuit missed, invented, or found once where it stands many times | closed forms: an RC line of 3,000 sections, an LC line of 1,500 (pairs), 250 equal cells; below 200 unknowns the dense path, about zero and about another point | `tests/pole_zero.zig`, `src/solver/linear/sparse_eigen.zig` | merge |
| Transient noise that follows the run's steps, forgets too slowly, or answers where there is no answer | `kT/C (1 - exp(-2t / RC))` with steps 100 times the RC; the integral of `noise` on a BSIM4 amplifier at rest; the forward covariance recursion across a junction driven shut; an output without charge and a digital circuit refused | `tests/tran_noise.zig` | merge |
| A row that ran after its prerequisite failed, or was published without running | the scheduler's `cancelled`: the probe counts no evaluation; every refused analysis writes its columns and no point | `tests/spine.zig` | merge |
| A start planned for, or refused by, an analysis that takes none | the same session under the continuation start: `tf`, `sens` and `tran` run, their plans name no start | `tests/wave_order.zig`, `tests/placement/cases.zig` | merge |
| A DC sweep off its operating points | `models.dcop` stepped from u = 1; each point bitwise against its operating point alone | `tests/small_signal.zig` | merge |
| A singular matrix solved by rounding, or a floating transistor body refused (K26) | the null vector of an island, a chain, a tree and a mesh of 1,024 nodes at conductances from 1e-15 to 1e6 S; circuits that have no operating point; the same system with its tiny rows multiplied back up; ngspice on a BSIM3SOI-DD device (`tests/fixtures/soi_body.py`), and Kirchhoff's law by row | `tests/small_pivots.zig`, `tests/soi_body.zig`, `src/solver/linear/held/tests.zig` | merge |
| Wrong noise | the collection's adjoint noise table source by source; `4kTR` at low frequency; an RC's integral tending to `kT/C`; the total the sum of the sources | `tests/small_signal.zig` | merge |
| Wrong sensitivities | the collection's adjoint `d v_o / dp`; central differences of the operating point (DC) and of the operating point plus AC (AC); device fields NaN, none declared | `tests/small_signal.zig` | merge |
| A dense pin under an analysis that needs R5 or R6 | the rule that nothing is a silent fallback: refused as an unbuilt linear body | `tests/small_signal.zig` | merge |
| An iterative solve accepted wrongly | Gaussian elimination on the same system; the residual recomputed from the exact Jacobian against the stop test, row by row; a solution within the reach of those tolerances through `A^-1`; systems built to defeat the preconditioner (a dropped block that dominates, a mesh the single-precision guard refuses) must fall back and be counted; each lane bitwise against its run alone, 1 worker against N; through the spine, N2 within Newton's test of the direct path | `src/solver/linear/torn_krylov/tests.zig`, `tests/torn.zig` | merge |
| A held factor that changes an answer, or a lane that learns from its neighbours | the exact factor's run: equal steps and iterations, each column within 1e-5 of its greatest; each lane against its run alone and 1 worker against 3, bitwise; the sliced loops against plain ones, bitwise; every way out (leaning, a factor of the solve's own matrix, exact by price, f64, singular) taken once; the choice against its prices by hand, its pin and its replay | `src/solver/linear/held/tests.zig`, `branches.zig`, `src/plan/holding.zig`, `tests/held.zig` | merge |
| Wrong mesh blocks or strongly connected components | hand-counted components of generated circuits (two grids, a wire, a tied pair, a bridging device; the bench's SRAM); Warshall's transitive closure for the components and their order | `src/core/classes.zig`, `tests/torn.zig` | merge |
| A rounding-class solve form run wrongly in the spine | replay's converged point, within Newton's test | `tests/torn.zig` | merge |
| The event path end to end | a ripple counter of toggle flip-flops and a NAND gate against their event-driven model (each output edge `tau ln 2` after the input's located crossing, within 0.01 tau; the count the clock's rising edges modulo 16); located events against a tight reference's crossings; a crossing at a step's start, an ulp short of its cut, passed over | `tests/digital.zig`, `src/device/models/toggle.zig`, `nand.zig`, `src/solver/integrate/watch.zig`, `tests/transient.zig` | merge |
| Periodic noise | the collection's conversion-matrix PNOISE (`s08_sup.py`) on the pumped shared circuit, 20.9988 nV per root hertz within 1e-8 relative; the pump at 1 uV against `s08_sup.py`'s stationary limit (1e-8) and against `noise` (1e-6) | `tests/steady.zig` | merge |
| A wrong periodic orbit by shooting | `s06_pss.py`'s converged orbit point by point (1e-9 relative), its update by hand at iteration 0; the core's own transient settled over 20 periods (their distance falling as h^3); a linear circuit's phasors at 100, 101, 200 and 400 steps with a capacitor across the source (second order at even and odd counts); the oscillator's period and amplitude against the collection's RK4, the error ratio of 500 against 1,000 steps 4 within 5% | `tests/steady.zig`, `src/solver/steady/shooting.zig` | merge |
| A wrong harmonic balance | `s05_hb.py`'s diode bench at K = 3 and 10 (samples and harmonics, 1e-9); `s05b.py`'s shared circuit at K = 8 (1e-9) and its 1,000-step transient's harmonics (1e-6); shooting on the same circuit, driven (1e-5) and autonomous at K = 12 (the period 5e-6, against the collection 1e-8); `D` exact on every resolved harmonic | `tests/steady.zig`, `src/solver/steady/spectral.zig` | merge |
| Periodic lanes leak | each lane of a periodic batch (a supply moved) bitwise against its run alone, 1 worker against 3, both solvers | `tests/steady.zig` | merge |
| Wrong periodic AC | `s05b.py`'s conversion-matrix sidebands `k = -2 .. 2` (1e-9 relative, times 4.05 for the gain), its two-tone transient (1e-4 absolute, the transient's own error) | `tests/steady.zig` | merge |
| A production model in a circuit | ngspice 47 through OSDI and its own BSIM4 at operating points (`tests/models.zig`); its own BSIM4 in time on a five-stage CMOS chain (`tests/ngspice_transient.zig`), each with its tolerance; round 4's three decks of `fixtures.json` and an AC fixture are not run | `tests/models.zig`, `tests/ngspice_transient.zig` | merge |

## Tests whose oracle is closeness to ngspice

ngspice is a competitor, not the truth (docs/research/CAMPAIGN.md): it
publishes the point its last iteration was linearised at, which is not yet
the solution of its own step. Where the core publishes the updated point
(DECISIONS SC7), a test that asks for ngspice's point fails the better
answer. How far ngspice's published point is from its own solved step was
measured on each deck: ngspice again with `reltol`, `abstol` and `vntol` 1e4
times smaller and `trtol` as much larger, so that the truncation test keeps
its product.

| Test | Tolerance | ngspice from its own solved step | With the updated point |
|---|---|---|---|
| `ngspice_transient`: RC pulse train | 1e-12 V | 0 | holds: a linear step is solved by one iteration |
| `ngspice_transient`: rectifier | 2e-6 V | 1.4e-4 V default, 9.3e-6 V capped | **fails for being right** |
| `ngspice_transient`: MOS1 chain | 1e-4 V capped, 4e-4 V default | 6.6e-5 V capped | capped at two thirds of its tolerance; at the default control not known, the steps move |
| `ngspice_transient`: BSIM4 chain | 3e-8 V | 6.7e-4 V default, 7.0e-5 V capped | **fails for being right** |
| `limits`: the supply mesh's steps and iterations | equal counts | not a value | holds in ngspice mode; the charges move with the point, so the steps may |
| `models`: operating points, AC | from 1e-10 relative tolerances | solved | holds: nothing is left to update |
| `continuation`, `kernel/limit`, `policy`, `clock`, `waveform`, `sweep`, `measure` | ngspice's rules, transcribed | not a value | holds |

What replaces each (`tests/ngspice_transient.zig`):

1. *ngspice mode* (`published = .linearised`): the four decks and the mesh,
   at today's tolerances. The bug detector, as `ngspice_mode` in
   `research/vs-ngspice/accuracy.py` is for every comparison case.
2. *The updated point* (`.updated`): the rectifier and the BSIM4 chain against
   ngspice's own steps solved fully. It is 4.2e-6 V and 2.6e-8 V from them,
   ngspice's points 1.4e-4 V and 6.7e-4 V. The tolerances are 1e-5 V and
   1e-7 V. The rectifier's 4.2e-6 V was taken apart by replaying its steps:
   4.0e-6 V is the core's steps, 1.5 fs from ngspice's solved ones; on the
   same steps it is 1.9e-7 V from the solution, within what second order
   leaves of the largest last update (1.8e-4 V, so 6.2e-7 V).
   Not against the truth at the truth's own uncertainty: the steps' lengths
   alone cost millivolts at the default control, so nobody would pass.
3. *Against the truth*: no further from it than ngspice is, but for 1%: on one
   deck the steps' part and Newton's part can cancel by chance (ngspice's
   solved steps are 0.25% and 0.6% further than its points here, 8.8% on a
   latch in the campaign), so check 2 carries the weight.

## Known gaps

A known gap is a body that is not built. Each is one row of the table in
`tests/known_gaps.zig`: its marker, the registered item it belongs to, the
file that will hold the body, what to adapt, the error its check fails with
while the gap is open, and the check, which is the test that holds once the
body lands. One test runs every check: the names of the checks that failed
with their row's error must equal the table's names. A check that passes is
an unexpected pass, and one that fails with another error is a broken
check; both fail the run with the marker named. When a body lands: see its
check pass, delete its row here and in the table, and turn the check into a
plain test beside the body. The block below is generated from the table; a
test fails when it differs, and prints the block to paste.

<!-- known gaps: generated from the table in tests/known_gaps.zig; edit it there -->
| Marker | Registered item (brief 2.5) | Body | To adapt | Fails with |
|---|---|---|---|---|
| `exact_product_front` | none: B3, a hook for FP64-poor cards | `src/solver/linear/sparse_lu/front.zig` (`exactProduct`) | Ozaki, Ogita, Oishi and Rump, Numer. Algorithms 59, 2012 (error-free splitting); round 4 brief 2.5, "Narrow precision" | `NotBuilt` |
| `periodic_digital_state` | none: a digital primitive's bits in a periodic steady state | `src/analysis/pss.zig` (`shoot`) and `src/periodic/flow.zig` | ESpice `development` `src/analysis/pss/Shoot.zig` and `TODO.md` Part B 5.2 (a5364cd) | `LaneFailed` |
| `settled_device_currents` | none: ngspice 47's test of each device's own current | `src/solver/nonlinear/newton.zig` (`accept`) | ngspice 47 `niconv.c`, `mos1conv.c`, `b4cvtest.c` (0638aaa16) | `TestUnexpectedResult` |
| `warped_envelope` | 7, `warped_envelope` | `src/solver/integrate/warped_envelope.zig` | round 3 `timescales/s2_envelope.py` | `NotBuilt` |
<!-- end of known gaps -->

Before this table was committed, six checks were run against stand-in
bodies written for the purpose and then removed: ngspice's grid policy from
its formula, the torn-Krylov solve by dense elimination, bypass by brute
force (its body has since landed and its tests are `tests/bypass/`), P4 as a start from zero, and A6 as a dense backward sweep each made
their check pass (A6's backward sweep equals the forward covariance
recursion to 1e-12 with a `G` that is not symmetric; A6's body has since
landed and its check moved beside it), and nested dissection
replaced by the natural order was refused by its fill test. The check of
S4 has not been run against any body.

Registered items without a row: nested dissection (item 1) is built, its
check closed and moved beside the body
(`src/solver/linear/sparse_lu/nested_dissection/root.zig`: at most half the
natural order's pairs on a 32 by 32 grid, growth against minimum degree's
and the grid's asymptotic); `exact_product_front` was seen failing with its
stub's error only, no body was run against it. B4 (item 4) is built, its
estimator tested against plain Monte Carlo, its shared nominal factor too
(`tests/shared_factor.zig`; docs/REQUESTS.md, request 19). P1 and P2 (item 6)
and P4 (item 7) are built, their checks closed and turned into suites
(`tests/bypass/`, `tests/wave_order.zig`). The host-ceiling gate (item 9) is a rule of `plan.place`,
tested in `tests/placement/`.

Conditions that are not gaps of a body: the GPU oracle compares only where
a CUDA device opens (DECISIONS F14), and no card has `oracle_passed`.

## Exit criteria a script can check

- `python3 -m ziglang build test` exits 0 on Zig 0.17.1.
- The style gate exits 0.
- The known-gap runner's open names equal the table's, and this file's
  block equals the table rendered.
- Every backend a release claims has `oracle_passed` set from a run of the
  GPU oracle on that card model.

## Holding a device model against ngspice

A model that is wrong but agrees with itself passes every test of its own slopes, so its values are held against a second program.
Reading the C beside the file finds what one looks for; random cards find the rest. In this order:

1. **Build with every model**, `-Dmodels=all`. A suite skips a model that is not in the build, and the default build holds few.
2. **Defaults**: `research/models/defaults.py <ngspice's src/spicelib/devices> <model>` lists what a card leaves out and the two sides fill in otherwise.
3. **Random cards**: `research/models/transistor_cards.py` (`diode_cards.py` for a diode), 400 first. Each is one device at some 30 biases,
   both directions and the bulk a little forward, at rest and at 1 MHz.
4. **`smallest=<n>`** strikes each wrong card down to what it is wrong by, and counts the cards that end alike. It took minutes from "207 of
   400 bipolars off" to "`area` alone". Take a cause out with `without=`, or mend it, and run again: the next one was hidden behind it.
5. **`from=<file>`** starts from a kit's own cards and moves a third of their values, each with its length and width versions: a kit's all but cancel, and a base moved alone is another transistor. A free draw seldom gives together what every kit card gives:
   BSIM4's ionised current left the wrong end in reverse on nearly every card of two kits, and showed on 2 of 1,908 free ones.
6. **Before you call it a fault**, take the card's series resistances out, and solve the one device alone, tighter. ngspice stops short on its own
   tolerance where hundreds of devices stand in one deck; at 1 MHz it uses partials of its own, which a series resistance mixes into the rest.
   One device's answer can hang on its neighbours: two equal SOI transistors differ in ngspice. Where its small signal is not the slope of its charges, `charges` asks a ramp in time too.
   Never hold two programs against each other at exactly 0 V between two terminals that may change places or sides: BSIM4's capacitances jump there, and rounding decides the side.
   Stay 1 to 2 mV off. Three differences of 9 to 17% stood on such points and none was a fault.
7. **Which ngspice**: release 47, and its head where upstream has mended a fault of its own (docs/DECISIONS.md M13). A find that is gone against the head is 47's.
8. **Pin it**: a card in `tests/fixtures/ngspice_defaults.py`, red with the old file, green with the new. Say how many cards were compared, not only how many were off.

Before a survey is believed, ask three things of it.

- *Did it look both ways?* A quarter of the biases reversed, and only the driven terminals compared, called BSIM4's ionised current right while it left the wrong end.
- *Would it see a model that is wrong and agrees with itself?* Slopes against differences do not; only another program's values do.
- *How small a current can it see?* Take the floor from the same bias, never from the whole card: one gate a volt forward hid the leakage of every other bias, and a floor of ten times gmin hid a diode's gmin counted M times.
  State the floor in amperes beside the number of cards.

And one of the program: is it the one you mean? A model mended yesterday shows as a fault in a program of the day before.

