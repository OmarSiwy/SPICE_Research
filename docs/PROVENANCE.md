# Provenance

Every borrow from ESpice, VerA, Gompute, the research rounds or the owner's
standards, as file, branch and commit. "Ported" means the idea and the
surface were carried into this repository's structure; "copied" means the
bytes are unchanged.

Sources:

- ESpice, branch `main`, commit 9578555 (https://github.com/Scouren/ESpice)
- Gompute, commit abd75e41e9027b37b271348ae23e4e80ff002ddc, v1.4.0 (https://github.com/OmarSiwy/Gompute)
- Round-3 research, lane `toolchain` (`round3/toolchain/spike/`, `round3/toolchain/registry/`): working files of the research, in no repository
- The owner's standards, `skills/` at commit 5c64ed7 (https://github.com/OmarSiwy/NixOSConfig)
- circuit-sim-by-hand (the owner's research collection; no commit id available here)

| Here | From | How |
|---|---|---|
| `build.zig.zon`, dependency `gompute` | Gompute abd75e4 | pinned by URL and content hash (`gompute-1.4.0-YJVc1u9XCABbNS2dh8sfuPWORX_ZA35Qhvv0OfKSBIil`); the vendored copy the foundation made is gone (DECISIONS V1) |
| `LICENSE` | ESpice `main` 9578555, `LICENSE` | copied (the Apache-2.0 text) |
| `AGENTS.md`, "The method" | ESpice `main` 9578555, `AGENTS.md`, "The method" | restated for this repository |
| `src/base/core/lanes.zig` | ESpice `main` 9578555, `src/solver/lane/lanes.zig` | ported: the surface and its test; the scalar type became a parameter; `load`, `store`, `laneIndex` are new |
| `src/base/core/accuracy.zig` | ESpice `main` 9578555, `src/core/numerics.zig` (`Tolerances`); standards 5c64ed7, `skills/hardware/spice-engine/SKILL.md` (the defaults table) | ported: field docs and defaults; ESpice's own numbers left out |
| `src/base/core/pattern.zig` | ESpice `main` 9578555, `src/device/kernels.zig` (`ReduceKernel`, `segmentSum`); standards 5c64ed7, `skills/hardware/spice-engine/LINEAR.md` (slot tapes, the trash cell) | the idea only: contiguous segments summed in tape order, ground past the end; the builder is new |
| `src/base/core/requirements.zig` | circuit-sim-by-hand, `00-shared-example.md` section 6 | the eleven codes and their meanings |
| `src/base/core/handles.zig` | standards 5c64ed7, `skills/dod/zig/zero-cost.md` ("Layout") | the sentinel-enum idiom |
| `src/base/exec/device.zig` | Gompute abd75e4, `src/root.zig` and `src/device.zig` | the six polarity switches, under this module's names |
| `src/base/exec/run.zig` | round-3 `toolchain/spike/src/main.zig` (`mosLoop`, the vector loop with a scalar tail) | ported onto the pool with fixed chunks |
| `tests/fixtures/exponential.zig` | round-3 `toolchain/spike/src/kernels.zig` (`diodeI`, `rawDiode`) | ported as the sample kernel |
| `build/registry.zig` | round-3 `toolchain/registry/build.zig` | ported: the glob, `dependOnDirectoryContents`, the generated module; made a function over a directory and a contract |
| `src/analysis/registry/conform.zig` | round-3 `toolchain/registry/src/contract.zig` | ported: the message format; the shape checks are new |
| `build.zig` (module DAG) | standards 5c64ed7, `skills/engineering/code-style/zig.md` ("Modules") | the leaves-first spec list |
| `build.zig` (codegen probe), `tests/codegen.zig` | standards 5c64ed7, `skills/dod/zig/zero-cost.md` and `scripts/probe_template.zig` | the wiring and the pair protocol |
| `tools/asm_probe.py` | standards 5c64ed7, `skills/dod/zig/scripts/asm_probe.py` | copied |
| `tools/check_style.py` | standards 5c64ed7, `skills/engineering/code-style/check_style.py` | copied, then patched in this repository: the `COPIED` list (request 5) and the `GLOBBED` exemption (DECISIONS L13); `diff` against the skill's copy shows those two and nothing else |
| `tests/kernels.zig` (the differential test's shape) | standards 5c64ed7, `skills/dod/zig/simd-first.md` | lengths, offsets and specials as that file prescribes |

Nothing was taken from VerA by the foundation.

## The output layer and the result boundary

Added by the `output` builder. Every row comes from ESpice, branch `main`,
commit 9578555f68b1af9cdc252113beffdc5f3ae55d4e. `$ESPICE` below is a
checkout of that commit (the one used was `/home/claude/scouren/espice`).
Run the proofs from the root of this repository.

| Here | From (ESpice `main` 9578555) | How | Proof |
|---|---|---|---|
| `src/text/output/` | `src/output/` | ESpice's copy at 9578555, cut to what a deck can reach (docs/DECISIONS.md G9, 24 December 2026, and O10, 26 December) | The copy itself is `main`'s until 946c11a3, whose `git rev-parse 946c11a3:src/output` prints `93e2e5bb865ff3c5a56a069f62cd90872fb31fe1`, the id `git -C $ESPICE rev-parse 9578555:src/output` prints; what went since is `git diff 946c11a3:src/output HEAD:src/text/output` |
| `src/base/core/result.zig` | `src/core/result.zig` | copied, byte-identical until 3dbc33f5 (blob `9ec7d0ac0bdc5e5b176d9dcd1bc2444f8b29f430`), then cut to `Result`'s five fields | `git diff 3dbc33f5:src/core/result.zig HEAD:src/base/core/result.zig` |
| `src/base/core/measure_card.zig` | `src/core/measure_card.zig` | copied, byte-identical until 3dbc33f5 (blob `ca0895b1bb342f858631b1cc6ce1ceda05680eb7`), then cut to what the reader fills; `MeasureAnalysis` is what is left of `query.zig`'s `Kind` | `git diff 3dbc33f5:src/core/measure_card.zig HEAD:src/base/core/measure_card.zig` |
| `build/modules.zon`, entries `measure` and `output` | `build.zig` lines 398, 466, 472 and 566 | the same three modules with the same imports; libc for the tests | |
| `tests/output_round_trip.zig`, `docs/OUTPUT.md` | nothing | new | |

`query.zig`, `sss.zig`, `normal.zig` and `variants.zig` of `src/base/core/`, ESpice's
as well, went on 26 December 2026 (O10); their patches and proofs are this
section's at 3dbc33f5.

**Zig 0.17.1.** ESpice targets Zig 0.18.0-dev. No file above needed a change
for 0.17.1: `src/text/output/` and the six core files compile and pass their own
tests (50 in `output`, 25 in `measure`, 14 in the core files) in Debug,
ReleaseSafe and ReleaseFast, and every public declaration of the three
modules that is not generic passes semantic analysis. The one thing the build must provide is
libc for the `measure` tests, as ESpice's own build does (`build.zig` line
566): `sci.zig` checks its digits against C's `snprintf`.

## Devices and the circuit

Sources beyond those listed above:

- VerA 0.23.0, commit d26fe7f (https://github.com/Scouren/VerA)
- ESpice, branch `development`, commit a5364cd

| Here | From | How |
|---|---|---|
| `src/device/model/contract.zig` | VerA d26fe7f, `lib/contract.zig`; `lib/contract/rows.zig` (`QStamp`, `Rows`, `Sites`, `probes`, `rows`, `sites`), `masks.zig` (`jac_rows`, `jac_pattern`, `ddx_reads`, `limit_reads`, `limit_writes`), `noise.zig` (`NoiseGen`), `sim_state.zig` (`Constant`); `docs/host/device.md`, `state.md`, `families.md`, `batching.md` | ported: the shape of a device (an unknown enum with terminals first, masks, charge sites with stamps, `constant`, noise generators, limiting masks, `batch_lead`). Every difference is a request in docs/DEVICE_INTERFACE.md section 7 |
| `src/device/model/family.zig` | VerA d26fe7f, `lib/contract/family.zig` (`RefFamily`, `family_fns`, `family_primitives`, the numerics comment above `family_fns`) | ported: values typed by their dependency set, `con`, `probe`, `sel`, `val`, `ddxAt`, `to` and the arithmetic, lanes holding exactly the carried unknowns of the set. Rewritten over `core.lanes` so a value holds one point per SIMD lane; the primitives cut to what the five models use |
| `src/device/model/validate.zig` | VerA d26fe7f, `lib/contract/validate.zig` (`AllowedPubDecl`, the test "every contract member at once (allowlist cannot drift)") | ported: required declarations, refusal of an unknown public name, the every-declaration mock and its drift check. The messages and the table checks are new |
| `src/device/model/models/` | circuit-sim-by-hand, `00-shared-example.md` section 2 (equations, the Verilog-A sketches); `scripts/models.py` (`mos`, `bjt`, `qC`, `cC`) | the equations; the bodies are new |
| `src/device/model/physics.zig` | the 2019 SI definitions; circuit-sim-by-hand `scripts/models.py` line 2 (`kB`, `qe`) | the same digits |
| `src/device/model/staging.zig`, `src/device/kernel/reduce.zig` | ESpice `main` 9578555, `src/device/kernels.zig` (`ReduceKernel`, `segmentSum`); ESpice `development` a5364cd, `docs/perf_research/09-after-the-levers.md` (N8, lane-affine staging) | the idea: each slot sums its own contiguous segment in tape order, a staging cell written and reduced by one worker. Signed terms, the lane loop and the GPU entry are new |
| `src/device/kernel/gather.zig`, the ground entry of `src/device/assembly/root.zig` | standards 5c64ed7, `skills/hardware/spice-engine/SKILL.md` step 1 (the `gath` tape, a trash row for ground) | the idea |
| `src/kernel/evaluate/` | VerA d26fe7f, `docs/host/batching.md` (a family whose `V` is a vector evaluates W points per call) | the idea, under the foundation's kernel contract |
| `src/base/core/circuit.zig` | ESpice `development` a5364cd, `src/core/design.zig` (`Design`, `Batch`: one batch per device type, instances as columns, ids and no pointers) and `src/core/plan.zig` (written once, then only read) | the idea; the builder, the unknown numbering, the linear tables and the classes are new |
| `tests/fixtures/generate.py`, `tests/fixtures/devices.zon` | circuit-sim-by-hand `scripts/models.py` (sha256 3c79cd5b5d1472fc042778ea59117e6b15c81563669ffd5718ebd097fd176f60, recorded in the fixture), `scripts/s04_ac.py` lines 38 to 40 (the noise densities) | every number computed by the collection's script; the generator arranges them in kernel column order. Rerunning it reproduces the committed file byte for byte |
| `tests/shared_example.zig` | circuit-sim-by-hand `00-shared-example.md` sections 1 and 5 | the netlist and the variants |
| `docs/DEVICE_INTERFACE.md` section 7 | ESpice `development` a5364cd, `docs/perf_research/12-math-and-contract.md` (M7, the request table) | the requests ESpice made, mapped onto this contract |
## The scheduler and the planner

Sources besides those above:

- ESpice, branch `development`, commit a5364cd76333275ca9ea3107b5c7b115d636734c
- Round-3 research, lane `hardware` (`round3/hardware/REPORT.md`), and round 4 as the build brief quotes it (sections 2.2, 2.5, 2.6)

| Here | From | How |
|---|---|---|
| `src/session/sched/requests.zig`, `schedule.zig` | ESpice `main` 9578555, `src/analysis/session_sched.zig` (`gather`, `peerOf`, `nextReady`) | the idea: ready rows of one analysis on one circuit gathered into one lane batch. The interning of equal requests, the waves, the cut at `lanes_max` and the population are new |
| `src/session/sched/run.zig` | ESpice `main` 9578555, `src/analysis/session_sched.zig` (`settle`, `settlePeers`, `follow`) | the idea: outcomes per lane, a dependent cancelled when its prerequisite failed. Running waves on the pool is new |
| `src/session/sched/schedule.zig` (the six rules), `tests/schedule.zig` | ESpice `development` a5364cd, `docs/perf_research/15-design-sweeps.md` section 7 | the six rules that keep lanes independent, restated for this scheduler |
| `src/session/plan/machine.zig` | ESpice `development` a5364cd, `src/analysis/machine.zig` (`Constants`, `Model`, `Family`) | ported: the kinds of row (constants, model times at several sizes). ZON, the evidence labels and the round-4 fields are new |
| `src/session/plan/cost.zig` | ESpice `development` a5364cd, `src/analysis/price.zig` (the prices of the host; those of a card went with DECISIONS G9); `docs/perf_research/08-placement.md` section 2 | ported: the shape of each price; interpolation only inside the rows, and the lane price max(single call, W x F x price) from build brief 2.5, are new |
| `src/session/plan/place.zig` | ESpice `development` a5364cd, `docs/perf_research/08-placement.md` (Rule 1) | the rules; the two decisions as separate functions are new |
| `src/session/plan/registered.zig` | build brief 2.5 ("Register these"); ESpice `development` a5364cd, `TODO.md` Part B (the 2g + 4 rule) | the nine items, their classes and admission rules |
| `src/session/plan/features.zig` | circuit-sim-by-hand, `complexity/01-cpu-and-gpu-complexity.md` (the symbols N, m, z, z_LU, I, T_s, S, N_f, P, M, p) | the names |
| `tests/placement/machines/laptop_rtx4060.zon` | build brief 2.2 (the laptop's host), each number with the brief's label | typed from the brief; each field's comment quotes its line |

## The slice

| Here | From | How |
|---|---|---|
| `src/solver/nonlinear/newton.zig` | ESpice `main` 9578555, `src/solver/converger.zig` (`updateAndNorm`, `finalizeStep`, `newtonLanes`) | ported: the delta row test per lane with NaN failing, a limited load and the first iteration vetoing acceptance, the linearisation point published, converged lanes frozen by masks. Left behind, as numbers of ESpice's own (brief 6.1): the row-scaled residual gate, the runaway bound `x_plausible`, the 100-iteration floor, INITFIX and the device convergence tests |
| `src/device/model/models/em1.zig` (`limit`) | standards 5c64ed7, `skills/hardware/spice-engine/numerics.zig` (`pnjlim`, `critVoltage`) and `NUMERICS.md` (ngspice `devsup.c` `DEVpnjlim` at 940bb50) | ported per lane without branches; the scalar transcription is the oracle in `src/device/kernel/limit.zig` |
| `src/device/kernel/limit.zig` (`Shift`) | standards 5c64ed7, `skills/hardware/spice-engine/NUMERICS.md` ("stamps the linearization at the limited voltage"), ngspice `niiter.c` through it | the companion `I(v') + g (v - v')` written in delta form |
| `src/solver/nonlinear/continuation.zig` | ngspice 45.2 `src/spicelib/analysis/cktop.c` (`CKTop`, `dynamic_gmin`, `spice3_gmin`, `gillespie_src`, `spice3_src`), `src/maths/ni/niiter.c` (INITJCT, INITFIX, `ipass`), `cktntask.c` (the defaults of `gminsteps`, `srcsteps`, `gminfactor`); ESpice `main` 9578555, `src/analysis/dc/op_ladder.zig` and `src/solver/converger.zig` | ported per lane: the rules and constants of `cktop.c` as a phase per lane; ESpice's shape (a held solve, the last converged rung as both rungs' restart point). Left behind, as numbers of ESpice's own: its stall exit, its 1,000-solve cap, its halving source step, NIiter's floor of 100 (DECISIONS C1, C2) |
| `src/device/model/models/line.zig`, `src/device/assembly/lines.zig` | ngspice 47 `src/spicelib/devices/tra/traload.c` (both ends' equations, in time and at rest, with its `gmin`) | the equations; written here. The step by the known wave, the reading of a wave and a line's loss as sums over the cut of the telegraph equation are ours (T17, T18, `research/lines`). ngspice's test of a slope (`tratrunc.c`, `traacct.c`, `cktsetbk.c`) was here first and is gone |
| `src/analysis/operating_point/root.zig` (`Anchor`) | ngspice 47 `cktload.c` (MODETRANOP: `1.0e10` from a node to its `.ic`, on every rung, scaled with `CKTsrcFact`) | written here (DECISIONS C16) |
| `src/device/assembly/seed_inner.zig` | ngspice 47 `mos1ic.c`, `bjtgetic.c`, `diogetic.c`, `b4getic.c`, `b3soiddgetic.c` (a device's volts under `uic` are its outer nodes') | written here, from the conductances at zero volts (DECISIONS DN5) |
| `src/solver/nonlinear/homotopy.zig` | ngspice 45.2 `spsmp.c` (`LoadGmin`), `cktload.c` (the nodeset hold, `1.0e10`; which rows a branch current enters), `cktic.c` (a nodeset in the first iterate, ngspice 47), `cktop.c` (`CKTsrcFact`); ESpice `main` 9578555, `src/solver/converger.zig` (`Force`, `GminStamp`, both on the residual) | ported: a diagonal gmin and the hold as conductances on the residual; the source share on the branch row; nodesets at O(nodesets) (DECISIONS C4, C5) |
| `src/device/model/models/sql.zig` (`limit`) | ngspice 45.2 `src/spicelib/devices/devsup.c` (`DEVfetlim`, `DEVlimvds`) and `src/spicelib/devices/mos1/mos1load.c` (their order, forward and reverse) | ported per lane without branches, `MAX` and `MIN` as selects; the scalar transcription is the oracle in `src/device/kernel/limit.zig` (DECISIONS C6) |
| `tests/fixtures/ladder.py` | ngspice 45.2 at `round4/oracle/ng/bin/ngspice` (the check of its closed forms, MOS level 1) | a generator of this repository; ngspice runs only when it is rerun |
| `src/solver/linear/matrix/dense_lu.zig` | Golub and Van Loan, Matrix Computations, algorithm 3.4.1 (outer-product elimination with partial pivoting) | the algorithm; lane batching, the estimates and the GPU entries are new. The residual test's bound is Higham, Accuracy and Stability of Numerical Algorithms, theorem 9.4 |
| `src/device/technique/charge_flux_mna.zig` | circuit-sim-by-hand `formulations/03-charge-flux-mna-hub.md` (the f/q split, the models' contributions), `README.md` (the matrix `provides` reproduces); standards 5c64ed7, `skills/hardware/spice-engine/SKILL.md` step 1 (Nagel's MNA block system, the voltage source's incidences) | the formulation; the pull maps per value plane are new |
| `src/analysis/op.zig` | circuit-sim-by-hand `analyses/01-dc-operating-point.md` (R2 and R3, Newton from zero with junction limiting, "11 with junction limiting" as the iteration estimate) | the requirement box and the estimate |
| `tests/fixtures/operating_points.zon` | circuit-sim-by-hand `scripts/models.py` (`dcop`), `scripts/s04_ac.py` (`xf`), `scripts/s05_hb.py` (`vdc`) | generated by `tests/fixtures/generate.py operating_points`, never typed |
| `tests/spine.zig` (the matrix test) | circuit-sim-by-hand `README.md` (column f/q MNA) and each `analyses/*.md` requirement box | typed as data, the codes a formulation answers for |

Nothing was taken from VerA or Gompute for the slice.

## The bench

Nothing was borrowed for the bench: its code is new, every case's
`evidence` cites the build brief or a research report, and
`bench/bottleneck/machine.zon` holds one number of brief 2.2 (ESpice's host LU on
the reference laptop, 0.4 ns per multiply-add).

## The registered items and the time loop

| Here | From | How |
|---|---|---|
| `src/solver/integrate/coefficients.zig` | ESpice `development` a5364cd, `src/analysis/tran/integrator.zig` (`coeffs`: the variable-step Gear-2 closed form; `lteCoeff`: ngspice's truncated constants); standards 5c64ed7, `skills/hardware/spice-engine/NUMERICS.md` ("Companion coefficients", from ngspice `nicomcof.c`) | ported: the formulas, rewritten as four weights over a charge history; the order and error-constant tests are new |
| `src/solver/integrate/policy.zig` | ESpice `development` a5364cd, `src/analysis/tran/integrator.zig` (`stepBound`, the step control around it); standards 5c64ed7, `NUMERICS.md` ("Local truncation error", ngspice `cktterr.c`, `ckttrunc.c`, `dctran.c`) | ported: the bound per charge row and dctran's accept, order, landing, failure, floor and first-step rules, rewritten per lane over the batched layout (DECISIONS T3); the tests are new |
| `src/solver/integrate/clock.zig` | ESpice `development` a5364cd, `src/analysis/tran/Sim.zig` (`end`: the verdict, landing and failure), `host_ops.zig` (`attempt`: the first iterate's factor), `trbdf2.zig` (`step`); ngspice `dctran.c` through `NUMERICS.md` | the rules; the per-lane clock and its columns are new |
| `src/solver/integrate/past.zig` (`predict`) | ESpice `development` a5364cd, `src/analysis/tran/Sim.zig` (`predict`), `host_ops.zig`, `trbdf2.zig` (MODEINITPRED: the first iterate extrapolated and limited against the last point) | ported: the line through the last two points, per lane (DECISIONS T12); the rest of `Past` is new |
| `src/solver/integrate/companion.zig`, `watch.zig`, `src/analysis/tran.zig` | ngspice `niinteg.c`, `dctran.c` through `NUMERICS.md`; build brief 4.7, decision 6.12 | new: the charge-form companion per lane, the watched crossings and their one-evaluation check (DECISIONS T4, T8) |
| `src/base/core/waveform.zig` | ngspice's PULSE, SIN, PWL source shapes (the manual's definitions, from memory) | new: the values, the breakpoints, a step with no rise jumping after its delay (DECISIONS T1) |
| `tests/fixtures/transient.py` | circuit-sim-by-hand `scripts/models.py` (`tran`, sha256 recorded in the fixture) | run, not copied: the collection's module computes every number |
| `tests/fixtures/ngspice_transient.py` | ngspice 45.2 (the round-4 oracle's build, copied outside the repository) on decks the script writes | run: ngspice computes the fixture; the decks and the RC's closed form are new (DECISIONS T13) |
| `tests/transient.zig` (events) | round 2 `x5_step_machine.py` (the pulse-train deck, the level midway between the operating point's outputs) | the deck and the level, retyped; the assertions are new |
| `src/solver/linear/torn_krylov/` (`root.zig`, `tear.zig`, `mesh.zig`) | round 4 `bigdesigns/lib.py` (`suite`, N2: `A_LL` with every coupling capacitor lumped, `P_GG` on the mesh, the bridge `A_GL`, FGMRES on the exact `A`; `Ckt.assemble`'s mesh rule) and round 3 `netlists/REPORT.md`, N2 | the method, rewritten for lanes and the frozen pattern; no code copied (the research is Python) |
| `src/solver/linear/matrix/gmres.zig` | ESpice `main` 9578555, `src/solver/gmres.zig` (the Givens rotation by `hypot` with its two zero cases, the singular triangle's floor at epsilon times the largest diagonal, one workspace allocation) and `src/solver/kernels/gmres.zig` (per-point state, fixed-order partial sums); Saad 1993 (FGMRES) | ideas ported into a lane-batched, caller-driven step; no file copied |
| `src/base/core/classes.zig` | round 4 `bigdesigns/lib.py` `Ckt.assemble` (the mesh: what a supply pin reaches through resistors without crossing a device); Tarjan 1972 (SCC) | the rules; the code is new |
| `src/solver/nonlinear/wave_order.zig` | round 3 `prelayout/REPORT.md`, P4; `prelayout/p3_op.py` | the methods; the scripts named |
| `src/analysis/operating_point/waves.zig`, `src/solver/nonlinear/wave_order.zig` (bodies) | round 3 `prelayout/bench.py` (`wave_init`: levels of the SCC DAG, Newton per level with everything upstream final, 30 iterations at most, a 0.3 V clamp) and `p3_op.py` | the method, rewritten over the core's planes and pulls with a matching to tear the rails and probe points for the DC graph; no code copied |
| `src/analysis/operating_point/supplies.zig`, `research/starts/drops.py` | round 5 `timeloop/REPORT.md` R2, `check/REPORT.md` section 4 and `check/timeloop/torn.py` | the idea and the table of circuits; the nearest source by Dijkstra and the release rule are new |
| `src/analysis/operating_point/waves.zig` (`recall`), `wave_graph.zig` (`classify`) | round 5 `small/REPORT.md` S4, `small/op.c` | the idea (copy within `vntol`, else start from the nearest); classes by hashed wiring are new |
| `technique.staticUnknowns` | round 5 `runtime/REPORT.md` R4 | the idea; chosen by the session's analyses, not by counts |
| `src/base/events/locate.zig` | round 2 B5 ("Events on the dense output"); build brief decision 6.12 | the decision; the root finder (turning points, then bisection to an ulp) is new |
| `src/base/events/state.zig` | VerA 0.23.0 `lib/contract.zig` (`updateState`, `stateCtl`) through build brief 4.4; docs/DEVICE_INTERFACE.md section 6 and V10 | the protocol as plain planes |
| `tests/known_gaps.zig` | ESpice `main` 9578555, `AGENTS.md`, "Testing" (`KNOWN GAP` markers, XFAIL and XPASS, name lists) | the rule, as one table of checks |
| `tests/fixtures/fill_pairs.py` (was `tests/known_gaps/fill_pairs.py`) | written here | the elimination-game oracle of the fill counter |

Nothing was copied byte for byte in this part.

## The sparse LU

Every ESpice row is branch `main`, commit 9578555
(`/home/claude/scouren/espice`). Nothing was copied: each idea was
rewritten into this repository's structure (one symbolic type shared by
the frozen structure and every lane's own, lane-generic kernels, the
batched layout).

| Here | From | How |
|---|---|---|
| `src/solver/linear/sparse_lu/minimum_degree.zig` | `src/solver/amd.zig`, with the slab of `order_ws.zig` | ported: the quotient graph, approximate degrees, aggressive absorption, hashed supervariables, mass elimination, the dense-row rule and `compact`; one slab from the caller's allocator, regrown on overflow, in place of the fixed slab and `OutOfWorkspace` |
| `src/solver/linear/sparse_lu/transversal.zig` | Duff, ACM TOMS 7(3), 1981 (MC21); not in ESpice `main`, whose pattern merge guarantees a structural diagonal | new: diagonals first, then shortest augmenting paths, breadth first (SO1) |
| `src/solver/linear/sparse_lu/symbolic.zig` (`Walk.reach`, the U and L order) | `src/solver/lu_factor.zig` (`factorPass`, the plain walk: reach in finish order, U in reverse finish order, L in finish order) | ported, shared by the frozen structure and the fresh factor; the leading block (`orderLeadingThenMinimumDegree`) is the idea of `src/solver/order.zig`'s blocks, cut to singleton columns |
| `src/solver/linear/sparse_lu/symbolic.zig` (`Counts`, levels) | `src/solver/lu_census.zig` (`census`: F as the sum over U entries of their L columns, levels, the widest U column) | ported as counts the planner reads; the front, the wide-front share and the level sets are new |
| `src/solver/linear/sparse_lu/pivot.zig` | `src/solver/lu_factor.zig` (`factorPass`: threshold test with diagonal preference, the hand-off of a wanted row, the not-finite flag from `x - x`) | ported; the thresholds are the accuracy set's `pivrel` and `pivtol` |
| `src/solver/linear/sparse_lu/replay.zig` | `src/solver/lu_replay.zig` (`Replay.column`, the bit-pattern max of the growth monitor), `src/solver/lane/lu.zig` (`LaneLu`: lanes replaying one pivot tape, failed lanes masked), `src/solver/sparse_lu.zig` (`solve`) | ported as two bodies generic over the lane family with width-1 GPU entries; the check is ngspice's `pivrel` test, not ESpice's 1e-12 limit |
| `src/solver/linear/sparse_lu/root.zig` | `src/solver/direct.zig` (`factorInner`: refactor, and on failure a full factor) | the fallback, per lane and kept as the lane's sequence |

## The small-signal analyses

| Here | From | How |
|---|---|---|
| `src/solver/linear/sparse_lu/element.zig` | ngspice Sparse 1.3 `spdefs.h` (`ELEMENT_MAG`, the absolute real part plus the absolute imaginary part) and `spfactor.c` (complex pivots compared by it) | the magnitude, ported; split planes and the generic element are new |
| `src/solver/linear/sparse_lu/solve_forms.zig` (`solveTransposedReplay`), `root.zig` (`solveTransposed`) | circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md` section 1 (the adjoint is a solve with `A^T` on the same factors) | the identity; the dot-product form on the replay's columns is new |
| `src/solver/linear/eigen/dense_eigen.zig` | Press et al., Numerical Recipes in C, 2nd ed., 11.5 (`balanc`, `elmhes`) and 11.6 (`hqr`, EISPACK's double-shift QR); LINPACK `dgefa` and `dgesl` (the interchange applied column by column in the solve); circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md` section 2 (shift and invert, the infinite eigenvalues dropped) | ported to zero-based indices; the shifts, the infinite cut and the size limit are new (DECISIONS SS8) |
| `src/analysis/small_signal/`, `src/analysis/ac.zig`, `pz.zig`, `sp.zig` | circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md` sections 1 to 3 and 6; ngspice 44 manual 11.3.1 (`.ac`'s three scales), 15.3.6 (`.pz`) | the equations; the lanes and the order of SS3 are new |
| `src/analysis/dc.zig` (`oneSolution`, the seams) | ESpice `development` a5364cd, `src/analysis/dc/segments.zig` (`agree`; Apache 2.0) | the idea and the test, Newton's at twice its tolerance; one point more a segment in place of two, and only what lies behind a parting seam solved again, not the whole sweep (ST12) |
| `src/analysis/dc.zig`, `tf.zig`, `src/operating_point.zig` | circuit-sim-by-hand `analyses/02-dc-sweep-and-transfer-function.md` sections 1, 2 and 5; ngspice 44 manual 11.3.2 (`.dc`) and 15.3.10 (`.tf`) | the equations; the batch is `op.zig`'s, moved (SS6) |
| `src/analysis/noise.zig`, `sens.zig`, `src/analysis/small_signal/noise_sources.zig`, `parameters.zig` | circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md` sections 1 to 3; ngspice 44 manual 15.3.4 (`.noise`, `onoise_spectrum`, `inoise_spectrum`); Nagel 1975 eq. 3.28 (the stamps differentiated) | the equations and the column names |
| `tests/fixtures/small_signal.py`, `small_signal.zon` | circuit-sim-by-hand `scripts/models.py`, `scripts/s04_ac.py`, `scripts/s01_dc.py` | a generator of this repository that imports and runs them; every number generated |

## The review

Nothing new was borrowed. `tests/codegen.zig`'s new pairs follow the
protocol of the standards' `skills/dod/zig/zero-cost.md` (5c64ed7), as the
foundation's do. The trial replay of first factors (DECISIONS K10) is new;
its argument rests on the fresh factor ported from ESpice `lu_factor.zig`
(row above) and on ngspice Sparse 1.3's relative pivot test (K3).

## The production models

| Here | From | How |
|---|---|---|
| `models/` (every `.va`, licence, notice and release-notes file, `LICENSES.md`) | ESpice `main` 9578555, `models/` | copied byte for byte (`cmp` against the source tree, file by file, at the copy); `ltra_ac.zig` left out (an ESpice host file, not a model). Licences per model in `models/LICENSES.md`; **`bsim4va.va` is CC-BY-NC 4.0, no commercial use** |
| `models/mos1.va`, `mos2.va`, `mos3.va`, `mos6.va`, `mos9.va` (gate charge; level 2's cut-off and channel length) | ngspice 47 `src/spicelib/devices/devsup.c` (`DEVqmeyer`), `mos1/mos1load.c`, `mos2/mos2load.c` (Berkeley, modified BSD) | changed here on 2026-12-24, no longer ESpice's bytes: the charge summed along the path, one split of `cgd` for both sides of threshold, `vbin` as cut-off (DECISIONS M6); since 31 December 2026 levels 6 and 9 keep the overlaps' charge in the three sums too, as `mos6load.c` and `mos9load.c` do |
| `models/gummel_poon.va`, `mos1.va`, `mos2.va`, `mos3.va`, `mos6.va`, `mos9.va`, `vbic13_4t.va`, `bsim4va.va` | ngspice 47 `src/spicelib/devices/{bjt/bjtsetup.c, bjt/bjttemp.c, bjt/bjtload.c, mos2/mos2set.c, mos6/mos6set.c, mos*/mos*temp.c, vbic/vbicsetup.c, vbic/vbicmpar.c, bsim4/b4par.c}`, and its head 5314f238 for `bjttemp.c` | defaults and ranges as the C has them, 24 December 2026; the rules, no code; each file says at its head what changed (docs/DECISIONS.md M13) |
| `models/gummel_poon.va`, the epitaxial layer, IBE and IBC, the multiples of IS | ngspice's head 5314f238 `src/spicelib/devices/bjt/{bjtload.c, bjttemp.c, bjtsetup.c, bjtnoise.c}` | the equations, 25 December 2026, no code (docs/DECISIONS.md M13) |
| `models/bsim3.va`, `models/b3soifd.va`, `models/b3soidd.va`: A1 and A2 under `paramchk` | ngspice 47 `b3check.c`, `b3soifdcheck.c`, `b3soiddcheck.c` | the rule, 25 December 2026, no code (docs/DECISIONS.md M13) |
| `models/bsim3.va`, its charges, its length, width and product versions, its releases 3.1 and 3.2 | ngspice 47 `src/spicelib/devices/{bsim3, bsim3v32, bsim3v1}/`, `b3ld.c`, `b3temp.c`, `b3set.c`, `b3check.c` and their namesakes: BSIM3 by the BSIM Research Group, Department of Electrical Engineering and Computer Sciences, University of California, Berkeley | the equations written anew in Verilog-A, values alone, 25 December 2026; `B3TERMS_OF_USE` allows use, change and passing on with the notice kept and the group named (docs/DECISIONS.md M18) |
| `models/cards/sky130_memory_tt.sp` | open_pdks 8afc8346, `sky130_fd_pr__special_{nfet_latch,nfet_pass,nfet_pass_flash,pfet_latch}.pm3.spice` | Apache 2.0; the expressions evaluated at the typical corner, one bin of each kept, checked against `showmod` of ngspice 47 |
| `models/bsim4va.va`, its ranges, its fatal tests, and the equations and defaults its head names | ngspice 47 `src/spicelib/devices/bsim4/{b4check.c, b4set.c, b4ld.c, b4temp.c, bsim4def.h}`, and its source of 23 December 2026 (5314f238) for `mulu0` | what the C refuses and stamps, 24 December 2026; the rules, no code; the head of the file names each (docs/DECISIONS.md M14); on 31 December 2026 a card that fails a test calls `$fatal` |
| `models/bsim4va.va`, its ends at `rdsmod = 0` | ESpice 0830f89f (`models/bsim4va.va`, 15 lines) | copied, 24 December 2026; the condition moved into two integers of the set-up, so that the kernels have it; found against ngspice 47's `b4set.c` and `b4ld.c` (`gspr`, `gdpr`) |
| `models/gummel_poon.va`, `jfet2.va`, the nodes of their filters | ours, 25 December 2026; where they start: ngspice 47 `bjt/bjtload.c` (`cexbc` at MODEINITTRAN), `jfet2/psmodel.c` (`h = 0`) | each holds its distance from rest instead of its value, the same equations, so that zero is rest (docs/DECISIONS.md DN5) |
| `models/gummel_poon.va` | ours, 24 December 2026 | the two nodes of the excess-phase filter are measured against the substrate instead of ground, and `xtf` is asked before the base-emitter voltage; the same equations, so that a kernel can be cut (docs/DECISIONS.md VK12) |
| `src/text/netlist/models.zig`, `of_release`, what a silent card of `level=68` is worth | ngspice 47 `src/spicelib/devices/hisim2/hsm2set.c` | seven numbers, no code, 26 December 2026 |
| `src/text/reader/polynomial.zig`, the order of a POLY's coefficients | ngspice 47 `src/xspice/icm/spice2poly/icm_spice2poly/cfunc.mod` (`nxtpwr`, SPICE 2G6's) | the rule, no code, 26 December 2026; its test writes the products out |
| `src/text/netlist/behaviour.zig`, the corners of a TABLE | ngspice 47 `src/frontend/inpcom.c` (`inp_compat`: `input_domain` 0.1 and 0.001) | two numbers |
| `src/text/netlist/passive.zig`, `tce` | ngspice 47 `src/spicelib/devices/res/restemp.c` | one power |
| `src/solver/integrate/coefficients.zig` (`weights`, its `damping`), `src/text/control/options.zig` (`maxord`, `xmu`) | ngspice 47 `src/maths/ni/nicomcof.c`, `src/spicelib/analysis/dctran.c` | the trapezoid's two weights with `xmu`, and that no order goes over 2: a formula and a rule, no code, 1 January 2027 |
| `src/text/netlist/passive.zig`, `ac` | ngspice 47 `src/spicelib/devices/res/{ressetup.c, restemp.c, resload.c}` | which analyses have a resistor's second value, and what counts for both: the rule, no code, 1 January 2027 |
| `models/bsource.va`, what `exp`, `cosh` and `sinh` are past the largest double | ours, 26 December 2026 | infinite without a slope; ngspice 47's `PTexp` holds 1e99 and was not taken (docs/DECISIONS.md NL39) |
| `models/bsource.va`, operations 38 to 40 | ngspice 47 `src/spicelib/parser/ptfuncs.c` (`PTpwr`) | cosh, sinh and the signed power as one operation each, 24 December 2026; the rule, no code |
| `models/diode.va` | ngspice 47 `src/spicelib/devices/dio/{dioload.c, diotemp.c, diosetup.c}`, its head 5314f238 for the recombination current in reverse (a69b65c), `m` at level 3 (8533ad9) and the breakdown current with an area (e828574) | `ikf` and `ikr` limit the bottom's current and `ikp` (new) the sidewall's, where one knee limited the sum; recombination in reverse; no breakdown of a sidewall without `ns`; no plate without its oxide; a resistance under a nano-ohm counts; GMIN once whatever M; the rules, no code, 24 and 25 December 2026 (docs/DECISIONS.md M13) |
| `models/mos1.va`, `mos2.va`, `mos3.va`, `mos6.va`, `mos9.va`, `jfet2.va`, their currents and what a card leaves out | ngspice 47 `src/spicelib/devices/{mos1/mos1temp.c, mos2/mos2load.c, mos3/mos3load.c, mos6/mos6load.c, mos9/mos9load.c, mos9/mos9temp.c, jfet2/psmodel.c, jfet2/jfet2temp.c}` | level 2's saturation voltage under VMAX by its closed form, its angle by Newton on a cubic and without a body effect the quartic's own limit (25 December 2026), and what the table of DECISIONS M13 names; the rules, no code, 24 December 2026; each file says at its head what changed |
| `models/bsim1.va`, `bsim2.va`, `bsim3.va`, the slope with drain and source level | ngspice 47 `src/spicelib/devices/{bsim1/b1eval.c, bsim2/b2ld.c, bsim3/b3ld.c}` | what the slope is there, no code, 26 December 2026; each file says at its head what changed (docs/DECISIONS.md M13) |
| `models/vdmos.va`, `hfet1.va`, `hfet2.va`, `bsim2.va`, `vbic13_4t.va`, defaults by polarity | ngspice 47 `src/spicelib/devices/{vdmos/vdmosset.c, hfet1/hfetsetup.c, hfet2/hfet2setup.c, bsim2/b2set.c, bsim2/b2temp.c, vbic/vbicsetup.c}` | the numbers, no code, 24 December 2026; each file says at its head what changed (docs/DECISIONS.md M13) |
| `tests/fixtures/frontend/asap7_rvt.pm` | ASAP7 r1p7 (`The-OpenROAD-Project/asap7_pdk_r1p7`, `models/hspice/7nm_TT_160803.pm`, sha256 684708eec0f7...), copyright 2020 Lawrence T. Clark, Vinay Vashishtha, or Arizona State University, BSD 3-clause | two of its eight cards, `nmos_rvt` and `pmos_rvt`, unchanged, 24 December 2026; the licence stands at the head of the file |
| `models/`: `bsim1`, `capacitor`, `diode`, `gummel_poon`, `hfet1`, `hfet2`, `hicumL2_v320`, `hisim2_va`, `inductor`, `isource`, `jfet`, `jfet2`, `kinduc`, `mes`, `mesa`, `mos1`, `mos2`, `mos3`, `mos6`, `mos9`, `resistor`, `vbic13_4t`, `vdmos`, `vsource` | ESpice `dev/performance` 1e55e062, `models/` | merged with `git merge-file` against the copy of 9578555, 24 December 2026; our own changes kept; `gummel_poon` and `vdmos` taken whole, for they hold what ours did; of `mos2` and `mos3` the second name `vt0` alone, their weak inversion comes with branch `meyer-charge` |
| `models/vsource.va`, `isource.va`, their shapes in time | ours, 1 January 2027 | the six waveforms of ESpice's files (ngspice 47 `vsrcload.c`, `isrcload.c`), behind `analysis("static")`, and the 68 empty timers for their corners are out with the parameters that only they read, for the core works a source out itself and no evaluation ever reached them (docs/DECISIONS.md ML24) |
| `models/mes.va`, the gate's charge | ngspice 47 `src/spicelib/devices/mes/mesload.c` 345 to 366 and its `qggnew` | the formula and the difference it takes from point to point, written anew, 25 December 2026 (docs/DECISIONS.md M20) |
| `models/psp103_nqs.va`, `psp104_nqs.va`, the points of the channel that SWNQS leaves out | ours, 1 January 2027 | each at its value at rest, where the release integrates zero; no other equation (docs/DECISIONS.md M25) |
| `models/vbic13_4t.va`, where the noise of RBP stands | ours, 1 January 2027 | a departure from ngspice 47's `vbicnoise.c:122` on purpose: across RBP, not across RE (docs/DECISIONS.md M24) |
| `models/vbic13_4t.va`, a junction with AJE or AJS over 0 | ngspice 47 `src/spicelib/devices/vbic/vbicload.c` 2288 to 2347 | a factor of release 1.3 left out, 25 December 2026; the file's own AJC never had it (docs/DECISIONS.md M20) |
| `models/gummel_poon.va`, `vbic13_4t.va`, where a cold start puts their junctions | ngspice 47 `src/spicelib/devices/{bjt/bjtload.c, vbic/vbicload.c}`, at MODEINITJCT | the values, no code, 1 January 2027 (docs/DECISIONS.md C26) |
| `models/mesa.va`, `models/hfet1.va`, `models/hfet2.va`, the slope of their capacitances | ours, 25 December 2026 | the mark that kept it out of the Jacobian, ngspice's way, is gone; currents and charges as they were (docs/DECISIONS.md M19) |
| `models/mesa.va`, `models/hfet1.va`, their series resistances | ngspice 47 `src/spicelib/devices/{mesa/mesasetup.c, hfet1/hfetsetup.c}` | when a resistance has a node of its own, 24 December 2026; the rule, no code (docs/DECISIONS.md M17) |
| `models/vdmos.va` (TCVTH, THETA), `jfet2.va`, `mes.va`, `mos9.va`, `bsim2.va` (areas not given), `bsim1.va` (slope at Vbs of 0) | ngspice 47 `src/spicelib/devices/{vdmos/vdmostemp.c, vdmos/vdmosload.c, jfet2/jfet2noi.c, mes/mesnoise.c, mos9/mos9noi.c, bsim2/b2set.c, bsim1/b1eval.c}` | the rules, no code, 31 December 2026; each file says at its head what changed (docs/DECISIONS.md M22) |
| `models/bsim3.va`, its noise before 3.2.4 and at CAPMOD 0 | ngspice 47 `src/spicelib/devices/{bsim3v1/b3v1noi.c, bsim3v1/b3v1ld.c, bsim3v32/b3v32noi.c, bsim3/b3ld.c}`, by the BSIM Research Group as above | the equations written anew, values alone, 31 December 2026; `B3TERMS_OF_USE` as above (docs/DECISIONS.md M22) |
| `models/b3soidd.va`, `b3soifd.va`, the channel's noise by its charge | ngspice 47 `src/spicelib/devices/{bsim3soi_dd/b3soiddld.c, bsim3soi_fd/b3soifdld.c}` | which overdrive it reads, 1 January 2027; the rule, no code (docs/DECISIONS.md M22) |
| `models/gummel_poon.va`, `diode.va`, `jfet.va`, `mes.va`, `mos1.va`, `mos3.va`, `mos6.va`, `mos9.va`, `bsim3.va`, `hfet1.va`, `hfet2.va`, how far a junction's exponential goes | ours, 1 January 2027; that C has no bound: ngspice 47 `include/ngspice/defines.h` (`MAX_EXP_ARG`), `src/spicelib/devices/*/*load.c` | the bound by the current, no code (docs/DECISIONS.md M26) |
| `models/hicumL2_v320.va`, which constants a card has | ngspice 47 `src/spicelib/devices/hicum2/hicumL2temp.cpp`, `include/ngspice/const.h` | one condition, for cards that count ngspice's releases, 1 January 2027 (docs/DECISIONS.md M27) |
| the ranges of `models/diode.va`, `gummel_poon.va`, `jfet.va`, `jfet2.va`, `mes.va`, `mos1.va`, `mos2.va`, `mos3.va`, `mos6.va`, `mos9.va`, `vdmos.va`, `vbic13_4t.va`, and `corrected` in `src/text/netlist/models.zig` | ngspice 47 `src/spicelib/devices/{dio/diosetup.c, bjt/bjtsetup.c, bjt/bjttemp.c, jfet/jfettemp.c, jfet2/jfet2temp.c, vdmos/vdmosset.c, vdmos/vdmostemp.c, vbic/vbicsetup.c}` | which values are taken and what is put in their place, no code, 1 January 2027 (docs/DECISIONS.md M28) |
| `models/vbic13_4t.va`, the bounds of its temperature | ngspice 47 `src/spicelib/devices/vbic/vbictemp.c` | that it has none; two defaults of the release widened, 1 January 2027 (docs/DECISIONS.md M30) |
| `models/bsim4va.va`, a junction without a size | ngspice 47 `src/spicelib/devices/{bsim4v5/b4v5ld.c, bsim4v5/b4v5temp.c, bsim4v6/b4v6ld.c}` | the number and the version from which it goes, no code, 1 January 2027; CC-BY-NC 4.0 as it was (docs/DECISIONS.md M29) |
| `models/mos6.va`, `bsim1.va`, `b3soidd.va`, `b3soifd.va`, the noise of M devices | ours, 31 December 2026 | that of as many side by side; ngspice has none at level 6, another oxide at level 4, and AF of the sum in both BSIM3SOI (docs/DECISIONS.md M22) |
| `models/bsim1.va`, its weak inversion at rest | ours, 31 December 2026 | a departure from ngspice 47's `b1eval.c` on purpose, with the owner's yes: its current comes within 1e-7 V of drain voltage instead of 1e-16 (docs/DECISIONS.md M23) |
| `models/ideal_switch.va` | ngspice 47 `src/spicelib/devices/{sw/swload.c, csw/cswload.c}` | the four states and when each follows the other, and where the flag counts; written new, for the position is the last accepted point's and not the iterate's (docs/DECISIONS.md NL12) |
| `build.zig.zon` `vera` until round 5 | ESpice `main` 9578555, `build.zig.zon` | the same URL, commit 0bc0092b345e7b87977e7240660ce6767ea78367 and hash `vera-0.23.0-fzAu7BznSAHTovhsbqKB1WQBFu66b65RDnBfVhQi4EF9`; Zig's fetch fails through this workspace's proxy, so the package was put in the global cache with `zig fetch` of a `git archive` of that commit from a `git clone` of `https://github.com/scouren/vera`, which printed the same hash (DECISIONS M1) |
| `build/models.zig` | ESpice `main` 9578555, `build.zig` (`discoverModels`, the VerA run per model with `--expect-module`, `--allow=W0650`, `W0651`, `W0850`, `--check`, `--display=drop`, `escape_models`, `model_variants`, `upstream_models`, the `begin_keywords` wrapper, `contractFiles`) | ported: the same tables and arguments; one object per model archived into one static library (or compiled inline), each exporting a per-chunk C ABI, instead of ESpice's per-model object with a vtable |
| `src/device/vera/` (`tables.zig`, `card.zig`, `evaluate.zig`, `root.zig`), gone since ML19 but for the testbed's two in `research/testbed/model/vera/` | VerA 0.23.0 `lib/contract.zig`, `docs/host/device.md`, `state.md` (the call order), `lib/osdi_dyn.zig` (`$mfactor` left to the host, the collapse applied by the host under `collapse_applied`), `src/ir/names.zig` (`sanitize`: the trailing `Z` of a keyword or primitive) | written here against those contracts; nothing copied. Moved from `src/device/model/vera_map.zig` with the per-chunk ABI (docs/DECISIONS.md ML1) |
| `src/device/model/abi.zig`, `src/device/model/library.zig` | none | written here: the ABI and the core's binding of it |
| VerA (`build.zig.zon` `.vera`) since round 5 | `https://github.com/Scouren/VerA`, branch `claude/straight-line-kernels`, commit f2fa82606516c99ffda39bbe423ac0ed36e14f45, hash `vera-0.23.0-fzAu7J-GTAEHlh_HkElUqhoSl8-9JU-vh0yHiuaNX8-i` | 36 commits written for this core over 0bc0092b: `seed` with its mask, the DC pattern, `ddx` per point, straight-line kernels, charges without memory, noise under a condition and read back, a model's own default for `$simparam("shrink")`, kernels over a table by lane (DECISIONS M1, VK6, VK9, VK10, NO3, NO5, UC2) |
| `tests/fixtures/shared_noise.zon` | openvaf-r, from VACASK's package (GPL), and ngspice 45 with OSDI | run as judges on our own model text, by `tests/fixtures/shared_noise.py`; numbers only, nothing of either was read or copied (docs/DECISIONS.md NO5) |
| openvaf-r as a judge of our model text, wherever a fixture or a script names it | as in the row above | An oracle whose agreement counts and whose disagreement is worked out by hand before it accuses anyone: it loses `c*(k*x + y)` where `c*k` is 1 and `y` may be 0 (`research/rivals/openvaf_zero_term.txt`; docs/research/16-log.md) |
| `src/device/vera/kernel.zig`, `shape.zig` (gone since ML19), `build/shapes.zig`, and `src/codegen/device/kernel/` of the core's branch of VerA | round 5 `evaluation` (`/home/claude/work/r5/evaluation/REPORT.md` section 3, its Python prototype `dag.py`, `model.py`, `emitzig.py`) | the ideas and the operation counts; every line written anew from the device's SSA form, where the prototype reads generated text. In VerA: fdlibm `e_log.c` (the reduction and coefficients of `Straight.log`), Griewank and Walther chapter 10 (vertex elimination, Markowitz order) |
| `models/cards/asap7_*_rvt.zon` | ASAP7 r1p7, by way of `tests/fixtures/frontend/asap7_rvt.pm`, which has the notice; BSD 3-clause, Arizona State University | written by `tools/cards.py`; `level`, `version` and the four names BSIM-CMG 112.1 no longer has are left out |
| `models/cards/ptm45hp_*.zon` | ngspice 45.2 `examples/klu/Circuits/technology/45nm_HP.pm` (Predictive Technology Model, 45 nm HP) | written by `tools/cards.py`; each file names its deck and the deck's sha256 |
| `models/cards/sky130_01v8_tt.sp`, `sky130_nfet_01v8.zon`, `sky130_pfet_01v8.zon` | SKY130 process design kit (`sky130_fd_pr`), open_pdks 8afc8346a57fe1ab7934ba5a6056ea8b43078e71, `sky130_fd_pr__{nfet,pfet}_01v8__tt.pm3.spice`, Copyright 2020 The SkyWater PDK Authors, Apache License 2.0 | one bin of each file with its expressions evaluated, checked against what ngspice 47 resolves of the kit; the notice stands in the `.sp`; the `.zon` files written by `tools/cards.py`. `ngate` keeps the kit's spelling, `1.0e+23`: ngspice 47 reads `1e+23` as a hair more and makes it 1e17 |
| `models/cards/sky130_rf_01v8_tt.sp` | SKY130 process design kit (`sky130_fd_pr`), open_pdks 8afc8346, `sky130_fd_pr__rf_nfet_01v8_b.pm3.spice`, `sky130_fd_pr__rf_pfet_01v8_b.pm3.spice`, Apache-2.0 | one bin of each at the typical corner, expressions evaluated, the notice in the file; for `tests/fixtures/ngspice_defaults.py` |
| `models/cards/sky130_g5v0d10v5_tt.sp` | SKY130 process design kit (`sky130_fd_pr`), open_pdks 8afc8346, `sky130_fd_pr__{nfet,pfet}_g5v0d10v5__tt.pm3.spice`, Apache-2.0 | one bin of each at the typical corner, expressions evaluated, the notice in the file; its currents in ngspice 47 are the kit's own transistors' to 1e-9 |
| `models/cards/gf180_03v3_typical.sp`, `gf180_06v0_typical.sp` | GlobalFoundries' 180 nm process design kit (gf180mcuD), open_pdks c6d73a35, `libs.tech/ngspice/sm141064.ngspice`, Copyright 2022 GlobalFoundries PDK Authors, Apache-2.0 | the same, to 1e-8 |
| `src/text/control/search.zig`, `src/text/control/climb.zig` | ESpice `main` 9578555, `docs/using/reference.md` (the cards, the grid) and `src/core/{lm,bisect}.zig` | what the cards mean, that a point brings its slopes along, that two limits are asked first; the method and the code are our own |
| `src/text/reader/number.zig` | ngspice 47 `src/spicelib/parser/inpeval.c`, `INPevaluate` | the arithmetic, written anew; the test transcribes the function as its oracle |
| `src/text/reader/walk.zig` (`cut`) | ngspice 47 `src/frontend/inpcom.c` (`inp_split_multi_param_lines`) | where a value ends on a `.param` card of several, written anew |
| `src/text/netlist/line.zig` | ngspice 47 `spicelib/parser/inp2t.c`, `devices/tra/{tra,traparam,tratemp}.c` | what a card may say and its defaults, written anew |
| `src/text/netlist/ladder.zig` | ngspice 47 `spicelib/devices/urc/urcsetup.c` | the number of steps and the size of each element, written anew |
| `src/text/netlist/coupling.zig` | ngspice 47 `spicelib/parser/inp2k.c`, `devices/ind/muttemp.c` | what a card means, `M` from the coils at their temperature, that a group is tested as a whole; written anew, the form in the circuit is our own |
| `src/text/control/spectra.zig` | ngspice 47 `src/frontend/fourier.c` (`fourier`, `CKTfour`) | the samples and the sums of a `.four`, written anew |
| `src/text/netlist/ports.zig` | ngspice 47 `src/spicelib/analysis/cktspdum.c`, `devices/vsrc/vsrcload.c` | the columns of a `.sp`, their order and names, and where a port's impedance stands; no code |
| `src/text/netlist/elaborate.zig` (`callAt`) | ngspice 47 `src/frontend/numparam/xpressn.c` (`nupa_subcktcall`, `sort_idlist`) | the order a call's values are worked out in, written anew |
| `src/text/netlist/passive.zig` | ngspice 47 `src/spicelib/devices/{res/res.c, res/resparam.c, res/restemp.c, cap/cap.c, cap/capparam.c, cap/captemp.c, ind/ind.c}` | which names a resistor's, a capacitor's and a coil's model has, and that the scale is for an element's own size; the rules, no code |
| `research/frontend/schematic.py` | xschem 3.4 `src/xschem.h` (`ROTATION`) | that a part is flipped before it is turned; the rule, no code |
| `src/text/reader/expression.zig` | ngspice 47 `src/frontend/numparam/xpressn.c` (`formula`, `operate`, `mathfunction`) | the bindings and what each function gives, written anew |
| `src/text/reader/{index,cursor,walk}.zig`, `src/text/netlist/{cards,passive,source,models}.zig`, `src/text/control/{session,measure}.zig` | ngspice 47, the files each header names; ESpice `main` 9578555, `docs/using/{reference,dialects,devices}.md` and `src/frontend/net_devices.zig` | the rules of the language, no code; `models.zig` holds ngspice's second spellings of parameters, read out of its device tables |
| `tools/cards.py` | ngspice 45.2 `src/spicelib/devices/bsim4/b4temp.c` (`BSIM4u0 > 1.0` divided by 1e4), `models/bsim4va.va` (the same rule, line 4578, and its `u0` range) | the conversion rule, cited in the script |
| `tests/cards/bsim4_*.zon`, `bench/cards/bsim4_*.zon` | round 4, `/home/claude/work/r4/oracle/decks/pre_chain_bsim4_1k.sp` and `pre_chain_bsim4_10k.sp` (`.model nch`, `.model pch`) | written by `tools/cards.py`; each file names its deck and the deck's sha256 |
| `tests/cards/psp103*.{sp,zon}` | PSP 103.8.2's own defaults (`models/psp103.va`) | no PSP103 deck of a real process is in the workspace |
| `tests/fixtures/models.zon`, `tests/fixtures/models/*.sp` | ngspice 45.2 (the round-4 source tree, rebuilt here with `--enable-osdi`, otherwise the round-4 configure line) loading `vera --emit-osdi` libraries of `models/bsim4va.va` and `models/psp103.va`, and ngspice's own BSIM4 | written by `tests/fixtures/models/generate.py`, which records ngspice's and VerA's versions and the sources' sha256 |


The depth builder (plan phase 4a): ordering, supernodes, solve forms and the factor cache.

| Here | From | How |
|---|---|---|
| `src/solver/linear/sparse_lu/nested_dissection/root.zig`, `bisect.zig` | ESpice `development` a5364cd, `src/solver/nd.zig` (the recursion over components, the dense rows last, leaves by minimum degree, the separator ordered last); Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998 (multilevel bisection: heavy-edge matching, greedy graph growing, Fiduccia-Mattheyses refinement); Pothen and Fan 1990 (a vertex separator from the lighter side of an edge cut) | ported: `nd.zig`'s level-structure bisection was replaced by the multilevel scheme after it measured 5.7x minimum degree's pairs on the thick array (DECISIONS K14) |
| `src/solver/linear/sparse_lu/crew.zig` | ESpice `main` 9578555, `src/solver/kernels/lu_host.zig` (`HostRefactor`: columns by ticket, a done stamp a column) and `src/solver/subtree.zig` (an accumulator a lane, the pipelined tail) | the idea; written here on tiles, in chunks of a microsecond, which stand for subtrees and tail alike |
| `src/solver/linear/sparse_lu/root.zig` (`solveWith`, the copied slices) | ESpice `main` 9578555, `src/solver/lu_replay.zig` (`Replay`: a factor's slices by value, so that a store cannot force their reload) | the lesson, on our bodies |
| `src/solver/linear/sparse_lu/front.zig`, `replay.zig` (`refactorSupernodes`) | ESpice `main` 9578555, `src/solver/lu_panel.zig` (`panelRun`, `panelRows`: a run subtracts per row in step order, bitwise the column loop) | ported: the run and its row order; the chunks of 16 steps and the four-row vector of one lane are new |
| `tests/fixtures/gpio_control_block.pattern` | round 4 `bigdesigns`, `/home/claude/work/r4/bigdesigns/ckt_gpio_control_block.pkl`: the element list of caravel's `gpio_control_block` (efabless caravel and the SkyWater sky130 PDK, both Apache-2.0) | the matrix pattern only (no values, no names), written by `tests/fixtures/real_pattern.py` |

The steady builder (plan phase 5): the periodic steady state, PAC and PNOISE, digital primitives.

| Here | From | How |
|---|---|---|
| `tests/fixtures/steady.py`, `steady.zon` | circuit-sim-by-hand `scripts/models.py`, `s06_pss.py`, `s05_hb.py`, `s05b.py`, `s08_sup.py` | the generator imports the scripts and writes their own results (each source's sha256 in the file's `.source`); no number retyped |
| `src/solver/steady/spectral.zig` | circuit-sim-by-hand `analyses/07-harmonic-balance.md` section 1 and `scripts/s05_hb.py` (`Dmat`, the cosecant form for odd `S`); Trefethen, Spectral Methods in MATLAB, SIAM 2000, chapter 3 (the cotangent form for even `S`) | written from the formulas |
| `src/solver/steady/shooting.zig`, `src/analysis/periodic/flow.zig` | circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md` sections 1 and 3, `scripts/s06_pss.py` (the bordered Newton, the phase row), `scripts/models.py` `tran` (the start's rate); Aprille and Trick, Proc. IEEE 60(1), 1972 | written here: the sensitivity recursion on the step's own factor is derived from the trapezoid companion, not copied |
| `src/analysis/periodic/balance.zig` | circuit-sim-by-hand `analyses/07-harmonic-balance.md` sections 1 and 7, `scripts/s05_hb.py` (`hb_full`); round 3 `timescales/REPORT.md` 3.1 and 3.3 | written here; GMRES is `matrix.gmres` (the torn builder's) |
| `src/analysis/periodic/conversion.zig`, `src/analysis/pac.zig`, `pnoise.zig` | circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md` sections 1 to 3, `scripts/s05b.py` (`pac`), `scripts/s08_sup.py` (`pnoise`, the folding sum); Telichevesky, Kundert and White, DAC 1996 | written here; the folding sum is reduced by Parseval to one sum over samples (DECISIONS P8); the names of the plots and columns of `.ptdnoise`, `.pxf` and `.hbxf` are ESpice's, `main` 9578555, `src/analysis/pss/{pnoise,pxf}.zig` and `docs/using/analyses.md` |
| `src/device/model/models/cubic.zig` | circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md` section 3 | written from the formula |
| `src/device/model/models/toggle.zig`, `nand.zig`, `bridge.zig`, `bench/circuits/digital.zig` | build brief 4.4, 4.7 and 4.11; docs/DEVICE_INTERFACE.md section 6; ESpice `development` a5364cd `TODO.md` Part B 5.2 (why a periodic analysis must carry device state, the known gap's source) | written here; nothing of ESpice's digital engine copied |
| `bench/circuits/driven.zig` | round 3 `timescales/REPORT.md` 3.1 (a driven diode-RC ladder) | written here |

The linear solver's step (plan step 4).

| Here | From | How |
|---|---|---|
| `src/solver/linear/sparse_lu/lanes.zig`, `lane_kernel.zig`, `lane_batch.zig`, `independent_sets.zig` | research round 5 `solver/lanes.h` and `thin.c` (S1, S6) as corrected by its `check/lanes_fixed.h` (levels from L and U both) and `thinbuf.c` (the work buffer, rule O-NV); Liu, ACM TOMS 11(2), 1985 (multiple elimination); Chen, Wang and Yang, arXiv 2411.14082 (row-major, up-looking) | rewritten in Zig on the core's own symbolic step: the shapes, the tapes, the pivot test and the admission are new |
| `src/solver/linear/sparse_lu/lane_order.zig` (`setsOf`), `lane_crew.zig` | this repository, `research/testbed/engine/thin.hpp` and `parts.hpp` (branch `combined`, 9d4e5af0): an exact thin factor on a tree of parts, one worker a part | written here: the order of SO5 kept in place of the dissection, the parts stretches of the matrix, the crew that of `held/` |
| `src/solver/linear/sparse_lu/symbolic.zig` (`Walk.prune`), `pivot.zig`, `resume.zig` | Eisenstat and Liu, SIAM J. Matrix Anal. Appl. 13(1), 1992, and 14(1), 1993 (symmetric pruning); Davis and Natarajan, ACM TOMS 37(3), 2010 (KLU, which prunes so) | written from the papers |
| `src/solver/linear/sparse_lu/numbering.zig` | Cuthill and McKee, ACM National Conference 1969 (the breadth-first numbering, its degree sort left out) | written here |

The awake team and the window (plan item 1B, `r5w-W`).

| Here | From | How |
|---|---|---|
| `src/base/exec/flag.zig`, `src/base/exec/pool.zig` | research round 5 `runtime/runtime_bench.c` (R1, R9: pause, yield, sleep; the two-level barrier); ESpice `main` 9578555 `src/core/par_eval.zig` lines 491 to 560 and 604 to 680, `par_lanes.zig` lines 45 to 100 (wait only for helpers that entered, an epoch checked on entry, sleepers counted before parking) | rewritten; ESpice's 4,096-pause spin left out |
| `src/analysis/window/` | research round 5 `window/win.cpp` and its report (the window, the sliding front, the guessed grid, the counts); Saleh, White, Newton and Sangiovanni-Vincentelli, 1988 (the split of the work, by the report) | rewritten in Zig on the core's own clock, companion, assembly and factor; the walking sweep over flags, the rounds' ring, the state probe and TW5 (1) are new |
| `src/analysis/window/card/`, `src/base/exec/group.zig`, `src/base/exec/queue.zig` | this repository's own prototypes: `research/campaign/card/kernel/loop.cu` and `research/campaign/card/core/` (counts, structure, the outside program of da6aabc7); Saad and Schultz 1986 (GMRES); Gompute abd75e4 (streams, captures, graphs) | written for the core |

The matrix without the fixed nodes (plan step 2, `r5s-S3`).

| Here | From | How |
|---|---|---|
| `src/solver/linear/matrix/reduction.zig`, `src/device/technique/mna/reduced.zig` | round 5 `small/REPORT.md` S3 (the idea, and that the source's current must stay in the convergence test); ngspice 45.2 `vsrcload.c` (the branch rows) | written here |
| `src/device/technique/mna/wires.zig`, `links.zig`, `rested.zig`, `src/analysis/operating_point/wires.zig` | Vavasis, SIAM J. Matrix Anal. Appl. 15(4), 1994, 1108 (networks whose conductances lie decades apart); Kruskal 1956 (the order of the links); Gomory and Hu 1961 (a graph's cuts are a tree's) | written here (DECISIONS C27) |
| `research/assembly/` | branch `c-machine`, `research/campaign/machine/assemble_loop.cpp` (what to time apart) | written here on the core's own assembly |

A module of Verilog-A that a deck brings (branch `own-verilog`).

| Here | From | How |
|---|---|---|
| `.hdl`, and an `.include` of a `.va`, a `.vams` or a `.veriloga`, as the same card; a port left out floats; an unknown parameter of an element is an error | ESpice's main of 1 January 2027, `docs/using/devices.md`, `docs/using/reference.md` | the language |
| `src/text/reader/brought.zig` | the same, `src/device/loader.zig` (that a build hangs on every file the source includes; `ZIG` for the compiler) | the idea; written here: VerA's text and a library of it, where ESpice has Zig compile VerA's Zig |
| `.variation`, `.dcmatch`, `.dcsens`, `.acmatch`, `.meas dcmatch`, `.meas acmatch`: what each card means, the plots `DC Mismatch`, `DC Sensitivity`, `AC Mismatch` and their columns `<element>@<parameter>` | ESpice's main of 1 January 2027, `docs/using/analyses.md`, `docs/using/reference.md`; `src/frontend/reader_sweeps.zig` and `variant_mismatch.zig` (whom a row is drawn for, what a sigma may name) | the language; written here, by another method (`src/text/control/spread.zig`) |
| `.hb tones=`, `nharms=`, `intmodmax=`, `subharms=`, `ss_tone=`, `.qpss`, and `.hbac`, `.hbxf`, `.hbnoise` behind them: what each card means, the plot `Quasi-Periodic Steady State` and the columns `v(out)_h[1,-1]` | ESpice's main of 1 January 2027, `docs/using/reference.md`, `docs/using/analyses.md` | the language; the method is written here (DECISIONS P37, P38) |

A smaller circuit out of a circuit (branch `build-reduced`).

| Here | From | How |
|---|---|---|
| `src/base/core/quotient.zig` | Golub and Van Loan 2013 section 2.1 (`P^T A P`) | written here |
| `src/session/run/symmetry.zig` | this repository's `research/repeats/refine.c` and `quotient.py`; Paige and Tarjan, SIAM J. Comput. 16(6), 1987 (the work list); Tognazzi, Tribastone, Tschaikowski and Vandin 2018 (differential equivalence) | rewritten on the circuit's own columns; the rounds before it and the rule for loops are new |
| `src/session/run/folded.zig` | this repository's `research/repeats/folded.py` | written here |
| `src/analysis/operating_point/unwired.zig` | this repository's `research/near/contract.py` and `start.patch` | written here on `core.quotient` |
| `src/solver/linear/eigen/sparse_eigen.zig`, `sparse_eigen/` | this repository's `research/poles/windows.py` | rewritten |
