# Final report

The state of the circuit core at the end of the review, for the owner:
what is real, what is stubbed, what could not be verified, what is left to
run on cards, the decisions that most need a look, the bench on this
machine, and how the core grows. The findings and their fixes are
docs/REVIEW.md; every choice is in docs/DECISIONS.md.

## 1. The done criteria of build brief section 7

Run from the repository root, and from a fresh clone (`git clone` of this
repository into an empty directory); every line exits 0 on both.

| Criterion | Command | Holds |
|---|---|---|
| `zig build` and `zig build test` pass on Zig 0.17.1 | `python3 -m ziglang build`; `python3 -m ziglang build test`, also with `-Doptimize=ReleaseFast` and with `-Dprobe` | yes |
| Contracts, registry, execution layer, scheduler and planner are real | `python3 -m ziglang build test` (the registry's compile-fail cases, `tests/registry/pickup.py`, `tests/kernels.zig`, `tests/schedule.zig`, `tests/placement/`) | yes |
| The nine registered items are registered | `python3 -m ziglang build test` (`tests/registered.zig` checks each file's `item` and `class` against `plan.Item`) | yes; seven bodies are known gaps (section 3) |
| The slice passes on the CPU, writes through the copied `src/output/`, its kernels build for the GPU | `python3 -m ziglang build test` (`tests/slice.zig`, `tests/spine.zig` reads the CSV and raw files back; the PTX check names every exported entry) | yes; no card has run them |
| `zig build bench` runs the known cases and names the weakest region of each; gap cases are listed, not skipped | `python3 -m ziglang build bench -Dprobe` (also without `-Dprobe`) | yes: seven runnable cases, four gap cases each naming what it waits for |
| docs/ holds ARCHITECTURE, DEVICE_INTERFACE, TESTING, BENCH, DECISIONS, PROVENANCE, RESEARCH | `ls docs` | yes, plus OUTPUT, REQUESTS, REVIEW and this report |
| The final report says what is real, stubbed, unverified, the GPU measurements left and the decisions to review | this file | yes |
| The style gate | `python3 tools/check_style.py src tests bench tools build build.zig` | yes |

## 2. What is real

- **Foundation**: typed `u32` handles with a sentinel, sized SoA tables, the
  CSC pattern and slot map, the lane family `Lanes(T, W)` with the one
  layout rule (`laneIndex`; every body indexes through it), the accuracy
  option set validated at the edge, precision roles, requirement codes,
  lever classes.
- **Execution layer** (`src/exec/`, the only code naming Gompute): a
  deterministic thread pool (fixed chunks, fixed-order joins), the CPU map
  at widths 1, 2, 4 and 8, typed GPU launches checked against each entry's
  signature at compile time.
- **Devices**: VerA's contract, validated at compile time; the five models
  of the collection; the scalar family (values plus derivative lanes, SIMD
  across points); pull-style assembly through the slot map; junction
  limiting (ngspice's `pnjlim`).
- **Technique**: charge/flux MNA, two value planes (linear elements stamped
  once per step size, devices per iteration).
- **Solvers**: Gilbert-Peierls sparse LU with frozen-pattern replay, the
  planner's default (MC21 transversal, the leading block, ported AMD, lane
  replay generic over the lane family, per-lane pivots with a trial replay
  for first factors); dense LU as a pin; Newton with ngspice's acceptance;
  the integrators' coefficient tables, companion, past, ngspice's step
  control, the lane clock, watched crossings, B5's step machine, dense
  output, defect ledger and trajectory store.
- **Scheduler and planner**: the request DAG, waves, lane batches, the six
  lane rules; the pure `place()` with its two halves (what, where), the
  machine-file schema, the host-ceiling gate, rent or buy, placement replay
  against ESpice's 13 decks.
- **The spine** (`src/run/`): an operating point of any circuit and any
  sweep through schedule, symbolic, plan, the analysis, and output, every
  stage one region; a plan that names a body the spine does not run is
  refused, never run without it.
- **The transient** (`src/analysis/tran.zig`): time-varying sources with
  breakpoints, charge-form companions, ngspice's step control (the same
  accepted points as ngspice 45.2 on three decks), lanes on their own
  grids, located events with no joint solve, and B5 (TR-BDF2 with its own
  estimate and the defect audit) against the incumbent at matched accuracy
  (DECISIONS T1 to T16).
- **The bench**: fourteen cases (four of them transients), the report,
  count determinism on every run.
- **Events and estimators**: committed device state (read-only view,
  commit, discard, snapshot), breakpoints, located crossings and decision
  6.12, B4's multilevel driver against plain Monte Carlo.
- **Build**: the module graph as data, instantiated per mode and probe
  setting; Gompute pinned by URL and content hash; kernel images (PTX,
  HSACO) built without a card; codegen pairs pinned on the hot bodies.

## 3. What is stubbed

Every body that is not built is a row of the known-gap table
(`tests/known_gaps.zig`, rendered into docs/TESTING.md); each row's check
runs and must fail as the row says, so a body that lands turns its check
green and the run red until the row goes.

| Marker | What is missing |
|---|---|
| `nested_dissection` | registered item 1 |
| `adjoint_sampled_noise` | registered item 3, A6 (also needs R5, a transposed solve) |
| `torn_krylov` | registered item 5, N2 |
| `bit_equal_bypass` | registered item 6, P1 and P2 |
| `wave_order_start` | registered item 7, P4 |
| `warped_envelope` | registered item 8, S4 |

Not rows of the table, because no body of this core is a stub for them:
no AC, noise or steady-state analysis exists (the bench's three gap cases
run the operating point they would start from); no digital device; no
production model (BSIM4, PSP103) on this branch; no stateful device, so the
transient drives no device state (DECISIONS T16); no calibration tool.

## 4. What could not be verified

- **Any GPU run.** No card is reachable here; the kernels are emitted as
  PTX and HSACO and the PTX is checked for every entry, but the bitwise
  oracle against the host (`tests/kernels.zig`, `tests/devices.zig`, "gpu
  oracle") runs only where a CUDA device opens, and no card file has
  `oracle_passed`. The HSACO is built and never inspected.
- **A fetch of Gompute by Zig itself.** The pin's hash was checked against a
  network fetch with the git command line; Zig's own git client fails
  through this workspace's proxy, so the build resolves the package from
  the global cache (DECISIONS V1).
- **Times on a known machine.** The bench ran on an unidentified shared
  cloud Xeon; its ceilings are the brief's laptop rate. No server and no
  laptop run exists.
- **The codegen verdicts on another toolchain**: pinned on Zig 0.17.1,
  x86-64-v3.
- **The four other models' and the limit kernels' residue**, the dense LU
  factor's and the slot reduce's (docs/REVIEW.md M14).
- **Kill experiments of docs/RESEARCH.md that need a production deck**
  (the torn-Krylov kill test on a flattened real deck above all).

## 5. GPU measurements that remain (brief 2.6)

1. The bitwise oracle of this core's emitted kernels on each card model,
   which sets `oracle_passed` (request 11).
2. A calibration run writing a machine file per host and card: the host's
   pair price, every model's evaluation rows at several instance counts,
   lane rows, the price of one pair-lane per kernel form (request 18).
3. ESpice's single-call time on a datacenter card, which the free-lane count
   needs (brief 2.5).
4. From brief 2.6, "not run": the PSP103 and `logic_bsim4_10k` decks,
   ESpice's own lane decks, kernel traces, two cards, an RTX 4060-class card
   (its FP64 ratio too), and HIP on any AMD card.
5. Round 3's hardware plan items 6 and 10 (the M0 tests, two cards) and the
   rest of ESpice's 20 recorded decks.
6. Stand-in properties that must be recalibrated per kernel: the lane knee,
   the cost of one level, the right-hand-side counts at which the solve
   form changes.

## 6. Decisions that most need the owner's review

| Decision | What was decided | The alternative |
|---|---|---|
| D1 | The device contract keeps VerA's shape and changes sixteen things, each written as a request in DEVICE_INTERFACE.md | adopt `lib/contract.zig` unchanged, with its `SimState` and retained state |
| D3 | A declared Jacobian pattern is exact; a device widens on purpose | VerA's over-approximation, where a set bit may be a zero |
| D8 | A device declaring `batch_lead` is refused at compile time; a stateful one reads its committed state (lifted by the production models) | evaluate them as stateless or at width 1, a silent wrong number |
| D22 | A staging cell is written and reduced by one worker each, not the same one | ESpice's N8 lane-affine staging, worth up to 18% of cycles at 8 lanes |
| K2 | Each lane chooses its pivot sequence on its own first factor; lanes that agree share the planes | a template value set per topology, as ESpice's sweeps replay |
| K10 | A lane's first factor replays on trial when the planes hold the order's own sequence | K2 unchanged: one fresh pivoted factor per lane |
| R2 | A6 and S4 are contracts beside their solvers, not files of `src/analysis/` | analysis files with stub `run`s and a requirement set that lies |
| V2 | The bench always builds ReleaseFast with the probe in, from its own instance of the graph | refuse a build without them, as before |
| V3 | A plan naming a body the spine does not run is refused; `continuation` runs the whole ladder (C1) | refuse `continuation` too, which refuses every operating point |
| V4 | Set-up and teardown are the regions of their data (`schedule`, `output`) | a region of their own, which the brief's closed list does not have |
| P3 | The planner's margin is 1.3 | ESpice's 3.3, safer while the fixture is hand-built |
| B4 | The weakest region scores share times the part above its ceiling, among regions holding a tenth of wall | the largest region |

## 7. The bench on this machine

`python3 -m ziglang build bench -Dprobe` at the review's last commit: two
workers, ReleaseFast, the machine file's one rate (0.4 ns per pair, the
laptop's host LU). Runnable cases (docs/BENCH.md section 9 has every case
before and after):

| Case | Wall | Largest regions | Unattributed | Weakest |
|---|---|---|---|---|
| `prelayout_single_small` (27 unknowns) | 0.036 ms | symbolic 33%, factor 27%, evaluate 8%, assemble 8% | 4.2% (the probe's clock reads) | `symbolic`: no ceiling, measure its rate (research: evaluate) |
| `prelayout_single_large` (10,003) | 11.5 ms | symbolic 31%, factor 25%, evaluate 16%, assemble 13% | 0.0% | `symbolic`: no ceiling, measure its rate (research: evaluate) |
| `prelayout_sweep` (27 x 64 lanes) | 0.71 ms | factor 42%, assemble 28%, solve 15% | 0.9% | `factor`, 23x the rate: fix the code (research: evaluate, argued) |
| `cold_op_deep_chain` (204) | 3.7 ms | assemble 24%, evaluate 24%, factor 21%, solve 14%, converge 12% | 2.3% | `assemble`: no ceiling, measure its rate (research: converge); 298 iterations, 100 plain and 198 on gmin stepping (docs/BENCH.md section 10) |
| `postlayout_thin_dc` (73,339) | 77 ms | factor 51%, symbolic 24%, solve 10% | 0.0% | `factor`, 50x the rate: the per-column walk, not arithmetic, at 3 pairs per unknown (research: stamp_linear, which the two value planes removed) |
| `postlayout_thick_dc` (73,731) | 1.38 s | factor 86%, symbolic 9% | 0.0% | `factor`, 2.7x the laptop's rate: matches the research |
| `ensemble_op` (27 x 1,024 lanes) | 14.5 ms | factor 45%, solve 21%, assemble 13%, evaluate 11% | 0.2% | `factor`, 31x the rate: fix the code (research: solve) |

Device evaluation is cheap here (the square-law model against BSIM4's
1,384 operations), so the research's 77-88% evaluate share does not show
until a production model is in a circuit.

## 8. How the core grows

**An analysis**: one file in `src/analysis/`; nothing else is edited. It
declares `name: []const u8`, `Params: type`, `schema(circuit: *const
core.circuit.Circuit) core.QuerySchema`, `requires:
core.requirements.Set`, `default_technique` (an enum literal naming a file
of `src/technique/`), `forms_lane_batches: bool`, `family` (a tag of
`plan.Family`), `iterations_estimate: u32`, `depends(params: Params)
registry.analysis.Prerequisites`, `evaluations(params: Params, circuit:
*const core.circuit.Circuit) u64`, and `run(comptime technique:
techniques.Tag, gpa: Allocator, context: Context(technique), lanes:
registry.analysis.Lanes, table: []const Params, outcome:
registry.analysis.Outcome) Allocator.Error!void`. A missing or mistyped
declaration fails the build naming the file (`src/registry/analysis.zig`);
an unmet requirement code is a compile error naming the codes.
`src/analysis/op.zig` is the example.

**A technique**: one file in `src/technique/`. It declares `name`,
`provides: core.requirements.Set`, `System: type`, `Planes: type`,
`unknowns(gpa: Allocator, circuit: *const core.circuit.Circuit, layout:
assembly.Layout) Allocator.Error!System`, `stampLinear(system: *const
System, circuit: *const core.circuit.Circuit, stage: assembly.Stage,
planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width,
site: assembly.Site) void` and `assemble(system: *const System, stage:
assembly.Stage, planes: *Planes, x: []const f64, pool: *exec.Pool, width:
exec.Width, site: assembly.Site) void` (`src/registry/technique.zig`).
`src/technique/charge_flux_mna.zig` is the example; `plan.Technique` gains
its tag when the planner should choose it.

**A device model**: one file in `src/device/models/` declaring `name`,
`Unknown = enum(u8)` (terminals first), `terminal_count`, `Model = extern
struct`, `Instance = extern struct` (every field `f64`), `jac_rows`,
`jac_pattern: [unknown_count]contract.Mask`, and `pub inline fn eval(comptime
S: type, x: [unknown_count]S.V, model: Model, instance:
contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`, plus any of the
optional declarations of DEVICE_INTERFACE.md section 2; `contract.validate`
refuses anything else at compile time. Then three one-line edits the
compiler lists: a tag of `device.Kind` and an arm of `device.Device`
(`src/device/models.zig`), and the model's two GPU entries in
`src/kernel/evaluate/entries.zig` (`<name>_linearize`, `<name>_residual`,
each its flattened parameter list and one call of `runElement`).
`src/device/models/sql.zig` is the example.

**A bench case**: one file in `bench/`, whose stem is its `name`. It
declares `name`, `row: []const u8` (the win-table row), `Size: type`,
`size: Size`, `build(gpa: Allocator, size: Size)
Allocator.Error!core.circuit.Circuit`, `analysis` (an enum literal naming
a file of `src/analysis/`), `points(arena: Allocator, size: Size)
Allocator.Error![]const <analysis>.Params`, `expected_binding:
probe.Region`, `evidence: []const u8` and `status: registry.case.Status`
(`.runnable` or `.{ .gap = "..." }`); `src/registry/case.zig` checks it.
`bench/postlayout_thick_dc.zig` is the example.

## 9. Requests left open

11, 13, 18, 19, 21, 22, 23, 25 and 26 of docs/REQUESTS.md: a card's
`oracle_passed`; the device codes R3 and R7 and the unit of an internal
unknown; a calibration run; B4 on a shared
factor; R5, a transposed solve; stateful devices and P4's per-device
inputs; a gap case naming its known-gap marker; SQL's two limit entries
in the PTX check; a lane-masked limit seed.
