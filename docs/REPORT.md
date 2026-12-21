# Final report

The circuit core as it stands after plan phases 1 to 7 and the second
review, for the owner: the done criteria with their commands, what is
real, what is stubbed, what could not be verified, what the GPU work
showed, the bench on this machine, the decisions that most need a look,
the requests left open, and how the core grows. The findings and fixes
are docs/REVIEW.md (both reviews); every choice is in docs/DECISIONS.md.

## 1. The done criteria (build brief section 7)

Every command runs from the repository root, in the working tree and in a
fresh clone, and gates on its exit code.

| Criterion | Command | Holds |
|---|---|---|
| The core builds and its tests pass on Zig 0.17.1 | `python3 -m ziglang build`; `python3 -m ziglang build test`, also with `-Dprobe=true` and with `-Doptimize=ReleaseFast` | yes: 561 tests, none skipped, nothing printed on a pass |
| The slow tier passes | `python3 -m ziglang build test-slow` | yes |
| Contracts, registry, execution layer, scheduler and planner are real | `python3 -m ziglang build test` (the compile-fail cases, `tests/registry/pickup.py`, `tests/kernels.zig`, `tests/schedule.zig`, `tests/placement/`) | yes |
| The nine registered items are registered, and every unbuilt body is a known gap | `python3 -m ziglang build test` (`tests/registered.zig`, `tests/known_gaps.zig`) | yes: eight items built, one gap (S4) |
| The production models give the library's bits in a release build | `python3 -m ziglang build test-release -Drelease` | yes |
| The bench runs every case and names its weakest region; a gap case is listed, never skipped | `python3 -m ziglang build bench -Dprobe` | yes: 25 cases, 24 runnable, one gap |
| The kernels build for a card and match the host there | the PTX check in `zig build test`; `zig build oracle` run on a card | yes on an L4, two A100s and an H100 (section 5) |
| The style gate | `python3 tools/check_style.py src tests bench tools build build.zig` | yes |
| docs/ holds the architecture, the device interface, testing, bench, decisions, provenance, research | `ls docs` | yes, with OUTPUT, REQUESTS, REVIEW and this report |

## 2. What is real

**By analysis** (`src/analysis/`, one file each): `op` (an operating
point of any circuit and sweep, the continuation ladder per lane, the
wave-order start where devices are dear), `dc` (a sweep's points as lanes
of one operating-point batch), `tran` (ngspice's step control and accepted
grid on three decks, lanes on their own grids, located crossings,
breakpoints, device state committed per accepted step; B5's step machine
under a pin or the planner), `ac`, `tf`, `pz` (dense shift-and-invert QR),
`sp` (S-parameters of named ports), `noise` (thermal and shot), `sens`
(the linear elements' values), `pss` (shooting, and harmonic balance on a
pin or a linear hint), `pac` and `pnoise` (the conversion matrix).

**By solver**: sparse LU with frozen-pattern replay, the default (real
and complex values, solve and transposed solve, per-lane pivots with a
trial replay, supernodes, minimum degree or nested dissection, three solve
forms, the factor cache); N2, torn Krylov on supply meshes (FGMRES on the
exact Jacobian, a block preconditioner in `f64` or `f32`); dense LU as a
pin; Newton with ngspice's acceptance (one row test for every path); the
continuation ladder (gmin and source stepping, `cktop.c`'s rules); P4's
wave-order pass; P1 and P2, bit-equal bypass; B4 on a shared factor (a
chord iteration on the nominal point's factor); the integrators' tables,
companion, past, clock and watches; A6's backward sweep under backward
Euler; shooting's dense update and harmonic balance's spectral pieces.

**By device class**: eight hand-written models (the shared example's five,
the cubic conductance, a toggle flip-flop and a NAND gate with their
analog bridge), each a body generic over the lane family and checked
against a finite difference; the production models compiled from
Verilog-A by VerA 0.23.0 into one static library, `bsim4va`, `diode`,
`mos1` and `psp103` by default and 48 with `-Dmodels=all`, reached through
a per-chunk C ABI (`src/vera/abi.zig`) and the temporary mapping
`src/device/vera_map.zig`; BSIM4's and PSP103's operating points against
ngspice through OSDI on the decks of `tests/fixtures/models/`.

**By hardware path**: the host CPU, every kernel body at widths 1, 2, 4
and 8 on a deterministic pool (1 and N workers give the same bytes), the
width-1 instantiation the oracle of every wider one; 31 CUDA entries,
each matching the host bit for bit on four cards; PTX and HSACO images
built without a card.

**Around them**: the request DAG and lane batching; the pure planner
`place()` with its two halves (what is computed, where it runs), the
machine file with evidence per number, calibrated files of three cards and
this host; the probe (15 regions, compiled out to nothing); the bench and
its report; the module graph as data, Gompute and VerA pinned by URL and
content hash.

## 3. What is stubbed

Every body that is not built is a row of the known-gap table
(`tests/known_gaps.zig`, rendered into docs/TESTING.md). Each row's check
runs and must fail as its row says, so a body that lands turns the run red
until its row goes.

| Marker | What is missing |
|---|---|
| `bsim4_resistance_modes` | a BSIM4 inverter with `rdsmod` and `rbodymod` on reaches no rung of the ladder, though the residual at ngspice's solution is below 1e-19 A (request 29) |
| `exact_product_front` | B3's exact-product kernel for cards poor in f64 |
| `periodic_digital_state` | a periodic steady state of a circuit whose digital bits a period moves |
| `warped_envelope` | registered item 8, S4 |

Not a row, and listed here so nothing is hidden: the bench case
`noise_one_instant` runs plain noise at the operating point in place of A6
on a transient, which needs the transient to record its trajectory
(requests 23 and 32); A6 refuses the trapezoid and Gear-2
(`MethodNotBuilt`, DECISIONS SS11); the device stage has no card path, so
the spine refuses a plan with work on a card (request 45).

## 4. What could not be verified

- **A card path end to end.** The entries match the host on four cards,
  but no analysis has run on a card: the device stage has none, and the
  production models have no CUDA entry (requests 45 and 46). The HSACO
  images were never run; no AMD card was reachable.
- **Times on a quiet, known machine.** The bench and the calibration ran
  on a 2-vCPU cloud Xeon whose two vCPUs appear to share one core, with
  spreads of 2% to 15%; no laptop or server run exists.
- **The codegen verdicts off this toolchain and target** (Zig 0.17.1,
  x86-64), and the lane bodies added since the first review, which have no
  pinned pair (docs/REVIEW.md R16).
- **Kill experiments that need a production deck**: the N2 kill test on a
  flattened real deck; the brief's PSP103 and `logic_bsim4_10k` decks.

## 5. What the GPU work showed, and what a card path needs

Every exported CUDA entry (31) matched the host's width-1 run bit for bit
on an L4, an A100 PCIe, an A100 SXM4 and an H100, in two sessions per card
type, a produced NaN equal as a class (DECISIONS G1, G6;
research/gpu/REPORT.md). The calibration tool measured each card's driver
start, launch, bus, stream, cache, chain step, pair price per lane and
model rows, and this host's rows (G3, G4). On those files the planner
keeps all 25 bench cases on the host: the hand-written models need 617 to
746 instances per launch to repay a card, and BSIM4, which would repay
one, has no CUDA entry.

What remains for a card path: the device stage's card path (request 45);
production models emitted for a card (request 46, VerA and the build);
a calibration of the production models' rows on a card; HIP on an AMD
card; an RTX 4060-class card and its FP64 ratio; the brief's PSP103 and
10k-transistor decks on a card (brief 2.6).

## 6. The bench on this machine

`python3 -m ziglang build bench -Dprobe` at the second review's code: two
workers, ReleaseFast, this host's calibrated machine file. A wall is the
median of seven runs' medians (each run five timed repeats), with the
range of the seven: the host's two vCPUs share one core, and a small case
can double in one run. The regions and the weakest are one quiet run's;
the weakest is the region the report names, a large share far from its
ceiling or one with no ceiling to measure against.

| Case | Unknowns | Wall: median (range) of seven runs | Largest regions | Unattributed | Weakest, in the report's words |
|---|---|---|---|---|---|
| `ac_sweep` | 1113 | 9.420 ms (7.627 to 11.052) | factor 62%, solve 21%, assemble 6% | 1.0% | `factor`: 49.42x the machine file's rate: far from its ceiling, fix the code |
| `cold_op_deep_chain` | 204 | 3.203 ms (3.024 to 3.438) | factor 25%, assemble 25%, solve 17% | 2.1% | `factor`: no ceiling to compare against: measure its rate |
| `dc_sweep` | 27 | 0.242 ms (0.230 to 0.250) | factor 28%, evaluate 23%, converge 14% | 2.9% | `factor`: 8.65x the machine file's rate: far from its ceiling, fix the code |
| `ensemble_op` | 27 | 6.821 ms (5.725 to 7.372) | evaluate 26%, factor 22%, assemble 20% | -0.1% | `evaluate`: no ceiling to compare against: measure its rate |
| `harmonic_balance` | 26 | 3.343 ms (3.119 to 3.376) | solve 90%, evaluate 3%, assemble 3% | 1.8% | `solve`: 77.43x the plan's estimate: far from its ceiling, fix the code |
| `mixed_signal_counter` | 18 | 14.3 ms (14.0 to 14.4) | assemble 17%, commit_snapshot 14%, factor 13% | 18.5% | `assemble`: no ceiling to compare against: measure its rate |
| `noise_one_instant` | 13 | 0.074 ms (0.072 to 0.078) | factor 45%, symbolic 13%, output 11% | 7.4% | not named: a gap case (request 32) |
| `periodic_steady_state` | 13 | 13.7 ms (13.6 to 15.7) | solve 20%, assemble 19%, factor 17% | 14.3% | `solve`: 95.98x the plan's estimate: far from its ceiling, fix the code |
| `postlayout_bsim4_dc` | 5494 | 21.9 ms (20.8 to 22.8) | evaluate 58%, symbolic 25%, solve 6% | 3.9% | `symbolic`: no ceiling to compare against: measure its rate |
| `postlayout_bsim4_mesh_dc` | 3940 | 633.8 ms (613.3 to 648.3) | factor 82%, evaluate 9%, solve 3% | -0.0% | `factor`: 1.45x the machine file's rate: at its ceiling, change the algorithm |
| `postlayout_thick_dc` | 73731 | 701.9 ms (627.3 to 732.6) | factor 64%, symbolic 27%, solve 6% | -0.2% | `symbolic`: no ceiling to compare against: measure its rate |
| `postlayout_thin_dc` | 73339 | 53.3 ms (46.0 to 54.7) | symbolic 47%, factor 26%, assemble 7% | 0.9% | `symbolic`: no ceiling to compare against: measure its rate |
| `prelayout_bsim4_large` | 5004 | 191.0 ms (183.0 to 198.0) | evaluate 66%, symbolic 25%, assemble 3% | 2.9% | `evaluate`: no ceiling to compare against: measure its rate |
| `prelayout_bsim4_small` | 54 | 1.682 ms (1.625 to 1.775) | evaluate 78%, symbolic 15%, solve 2% | 1.7% | `evaluate`: 1.40x the machine file's rate: at its ceiling, change the algorithm |
| `prelayout_bsim4_sweep` | 54 | 68.2 ms (65.9 to 74.7) | evaluate 89%, assemble 4%, solve 3% | 1.0% | `evaluate`: 0.92x the machine file's rate: at its ceiling, change the algorithm |
| `prelayout_single_large` | 10003 | 11.1 ms (10.8 to 15.6) | symbolic 43%, factor 23%, evaluate 11% | 1.0% | `symbolic`: no ceiling to compare against: measure its rate |
| `prelayout_single_small` | 27 | 0.036 ms (0.034 to 0.047) | symbolic 42%, factor 20%, assemble 7% | 3.4% | `symbolic`: no ceiling to compare against: measure its rate |
| `prelayout_sweep` | 27 | 0.264 ms (0.262 to 0.389) | factor 26%, evaluate 19%, converge 11% | 3.5% | `factor`: 13.31x the machine file's rate: far from its ceiling, fix the code |
| `tran_postlayout_bsim4` | 1094 | 154.3 ms (144.0 to 168.2) | evaluate 67%, assemble 12%, factor 6% | 1.9% | `assemble`: no ceiling to compare against: measure its rate |
| `tran_postlayout_thin` | 73339 | 1102.0 ms (1042.5 to 1213.6) | factor 26%, assemble 16%, step_control 14% | -0.2% | `factor`: 18.75x the machine file's rate: far from its ceiling, fix the code |
| `tran_prelayout_bsim4_single` | 504 | 722.2 ms (699.3 to 796.6) | evaluate 71%, assemble 17%, converge 6% | 1.9% | `assemble`: no ceiling to compare against: measure its rate |
| `tran_prelayout_bsim4_sweep` | 29 | 469.4 ms (446.6 to 478.5) | evaluate 78%, assemble 12%, converge 4% | 1.5% | `assemble`: no ceiling to compare against: measure its rate |
| `tran_prelayout_single` | 335 | 105.2 ms (102.7 to 111.2) | assemble 27%, factor 22%, solve 10% | 1.6% | `assemble`: no ceiling to compare against: measure its rate |
| `tran_prelayout_sweep` | 27 | 312.1 ms (307.5 to 319.1) | factor 21%, evaluate 19%, assemble 16% | 1.1% | `evaluate`: no ceiling to compare against: measure its rate |
| `two_time_scales` | 104 | 37.6 ms (37.1 to 38.2) | factor 23%, assemble 23%, solve 10% | 3.9% | `assemble`: no ceiling to compare against: measure its rate |

By kind: the BSIM4 cases bind on `evaluate`, at the machine file's rate
where it has one (the next step is VerA's per-point family, request 44);
the BSIM4 mesh binds on `factor` at its ceiling; the large single circuits
on `symbolic`, which has no measured rate; the small sweeps and AC on
`factor`, far from the host's rate; harmonic balance and shooting on
`solve`, far from the plan's estimate.

The unattributed share above 5% on the small transient and periodic cases
is the probe's own clock reads, about 33 ns per region call
(docs/REVIEW.md R21). Docs/BENCH.md holds every case's regions before and
after each phase.

## 7. Decisions that most need the owner's review

| Decision | What was decided | The alternative |
|---|---|---|
| D1 | The device contract keeps VerA's shape with sixteen changes, each a request in DEVICE_INTERFACE.md | `lib/contract.zig` unchanged, with its retained state |
| ML1 | A development build links the production models from a ReleaseFast library; a release build compiles them inline | compile every model in every build (minutes per core edit) |
| K2 | Each lane chooses its own pivot sequence on its first factor | one template sequence per topology, as ESpice's sweeps |
| K16 | The solve forms are built and measured, and the planner picks one only from host rows | replay everywhere, or the forms by default |
| K14 | Nested dissection is chosen only where a thick block refactors many times | minimum degree always |
| C1 | The continuation ladder runs per lane by `cktop.c`'s rules and SPICE's options alone | one ladder per batch, or the research's own rungs |
| T8 | A located crossing is checked by one device evaluation, with no joint solve | a joint solve at the crossing |
| P9 | A periodic steady state uses shooting unless pinned or hinted linear | the planner choosing from a feature (request 39) |
| SS11 | A6 runs under backward Euler on a recorded store and refuses other methods | approximate the trapezoid with backward Euler's sweep |
| D22 | A staging cell is written and reduced by one worker each, not the same one | ESpice's lane-affine staging (N8) |
| G7, G8 | No card path in the device stage, no production model on a card in this plan | build them in phase 6 |
| A2 | The pool parks on a futex with no spin | spin about one wake first (measured as no gain here) |
| P3 | The planner's margin is 1.3 | ESpice's 3.3 |
| W3 | Every solver path takes ngspice's row test, `|new - old|` | each periodic solver keeping its own `|change|` form |

## 8. Requests left open

By who could close them (docs/REQUESTS.md):

- **This core**: 8 (the condition estimate and Krylov count before
  planning), 22b and 26 (a DC pattern, a lane-masked limit seed), 23 (the
  noise case naming a marker), 29 (BSIM4 with its resistance modes), 30
  (the contract helpers' quadratic compile for the NQS PSPs), 31 (a
  warm-started DC sweep), 32 (the transient recording A6's trajectory), 36
  (the solve forms outside the operating point and the transient), 38 and
  41 (the transient on stiff supply meshes, device crossings), 39 (the
  planner choosing the steady solver), 45 (the device stage's card path).
- **VerA**: 27, 28, 44 (`ddx` per point so BSIM4 and PSP103 declare
  `batch_ok`; one divide per `div` in the derivative lanes), 46
  (production models on cards).
- **The owner**, because each changes the device interface: 13
  (device-scope requirement codes, an internal unknown's unit), 33
  (parameter derivatives), 40 (the accepted time in `accept`).

## 9. How the core grows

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
The transient and the periodic analyses also call `stampCompanion`,
`assembleTransient`, `stampSources`, `capacitance`, `deviceCharges` and
`charges`, with the signatures of `src/technique/charge_flux_mna.zig`,
the example; the registry does not check those yet (docs/REVIEW.md R29).

**A device model**: one file in `src/device/models/` declaring `name`,
`Unknown = enum(u8)` (terminals first), `terminal_count`, `Model = extern
struct`, `Instance = extern struct` (every field `f64`), `jac_rows`,
`jac_pattern: [unknown_count]contract.Mask`, and `pub inline fn eval(comptime
S: type, x: [unknown_count]S.V, model: Model, instance:
contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`, plus any of the
optional declarations of DEVICE_INTERFACE.md section 2; `contract.validate`
refuses anything else at compile time. Then one entry in `hand_written`
(`src/device/models.zig`) and the model's two GPU entries in
`src/kernel/evaluate/entries.zig` (`<name>_linearize`, `<name>_residual`).
`src/device/models/sql.zig` is the example. A production model is one
`.va` file in `models/`, named in `-Dmodels`; nothing in the core changes.

**A bench case**: one file in `bench/`, whose stem is its `name`. It
declares `name`, `row: []const u8` (the win-table row), `Size: type`,
`size: Size`, `build(gpa: Allocator, size: Size)
Allocator.Error!core.circuit.Circuit`, `analysis` (an enum literal naming
a file of `src/analysis/`), `points(arena: Allocator, size: Size)
Allocator.Error![]const <analysis>.Params`, `expected_binding:
probe.Region`, `evidence: []const u8` and `status: registry.case.Status`
(`.runnable` or `.{ .gap = "..." }`); `src/registry/case.zig` checks it.
`bench/postlayout_thick_dc.zig` is the example.
